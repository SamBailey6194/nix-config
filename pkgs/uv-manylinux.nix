# uv, wrapped so the Python processes it launches can load manylinux wheels and
# find the nixpkgs Playwright browsers.
#
# ── The bug this exists for ──────────────────────────────────────────────────
#
# A PyPI manylinux wheel ships a prebuilt .so. auditwheel gives it a DT_RUNPATH
# for the libraries it vendors, but deliberately none for the external ones the
# manylinux policy lets it assume — those are expected at /usr/lib. CPython
# dlopen()s that .so at import time and on NixOS the loader has nowhere to look:
# no /etc/ld.so.cache, no /usr/lib. Verified end to end on this host:
#
#     $ uvx --from 'scrapling[fetchers]' python -c "import greenlet"
#     ImportError: libstdc++.so.6: cannot open shared object file
#
# greenlet is a C++ extension and playwright imports greenlet, so that one missing
# soname takes out both consumers at once: the Scrapling MCP server, and every
# pytest-playwright suite. Wheels needing nothing beyond libc (curl_cffi, lxml,
# orjson, msgspec) import fine unaided.
#
# ── Why programs.nix-ld does not already cover it ────────────────────────────
#
# nix-ld looks like the answer and is not. It IS the loader installed at
# /lib64/ld-linux-x86-64.so.2, so it is only ever entered by an ELF whose PT_INTERP
# already points there. uv runs the *store* CPython, whose PT_INTERP is the real
# ld.so — the shim is never entered, NIX_LD_LIBRARY_PATH is never read, and the
# import fails even though libstdc++.so.6 is sitting in nix-ld's directory.
#
# ── Why this list is one package, and must stay short ────────────────────────
#
# The loader's search order is: DT_RPATH of the loading object (only when it has
# no DT_RUNPATH) -> LD_LIBRARY_PATH -> DT_RUNPATH -> ld.so.cache -> /lib:/usr/lib.
# nixpkgs emits DT_RUNPATH, never DT_RPATH, so every soname put on
# LD_LIBRARY_PATH OUTRANKS the store path a binary was actually linked against,
# for every process that inherits the variable.
#
# That is not theoretical here. Putting the whole nix-ld set on LD_LIBRARY_PATH
# breaks the Hyprland stack outright, because those packages come from the
# `hyprland` flake input — which does not `follows` nixpkgs — and are built by
# gcc 16.2.0, while nixpkgs' stdenv here is gcc 15.3.0:
#
#     $ LD_LIBRARY_PATH=$NIX_LD_LIBRARY_PATH hyprctl version
#     hyprctl: .../gcc-15.3.0-lib/lib/libstdc++.so.6: version `GLIBCXX_3.4.36'
#       not found (required by hyprctl)
#
# Note the direction: libstdc++ is BACKWARD compatible, so a newer one serves an
# older consumer and shadowing with an OLDER one is what breaks. Hence gcc16 —
# the newest in this nixpkgs, matching what the Hyprland closure was built with.
#
# Measured with exactly this one package on the path: greenlet imports, all three
# Playwright browsers (chromium, firefox, webkit) launch, and hyprctl and hyprlock
# still exit 0 as children of a uv-launched Python process. Adding the rest of the
# nix-ld set changes none of those outcomes except to break the last two, so it is
# cost with no benefit.
#
# If a future wheel fails on some other soname, the ImportError names it — add
# that one package here rather than widening this to nix-ld's list wholesale, and
# check the addition against the Playwright browsers, whose autoPatchelfHook
# runpaths pin their own icu, GL and ssl.
#
# If the GLIBCXX error above ever appears from this wrapper, something on the host
# is built against a newer gcc than this attribute — bump it to match.
#
# ── Playwright ───────────────────────────────────────────────────────────────
#
# Playwright pins an exact Chromium *revision* per release and the prebuilt
# browsers it downloads will not run on NixOS, so point it at the nixpkgs bundle.
# Same reasoning as the mcp-mermaid pin in home/modules/claude.nix, which solves
# this for the Node side.
#
# The directory PLAYWRIGHT_BROWSERS_PATH names is not always the bundle itself.
# When `playwright-browsers-patchright` is in scope (an overlay in
# modules/software/development.nix puts it in pkgs, and callPackage passes it
# here by name), it is a merged directory: every revision of
# pkgs.playwright-driver.browsers plus the extra revisions patchright needs,
# each top-level entry a symlink to the browser's own store path, exactly as
# nixpkgs' linkFarm lays the bundle out. Playwright picks its directory by
# `<name>-<revision>`, so playwright and patchright each find their own and
# neither is told a version it does not have. A duplicate name fails the build
# rather than letting one set shadow the other. Without the overlay (a host
# that does not import development.nix) it is the plain bundle. See "patchright
# runs one line behind" below.
#
# PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD covers the *automatic* download paths only —
# the driver reads it in installBrowsersForNpmInstall and
# ensureConfiguredBrowserInstalled, not in the explicit `playwright install`
# command, which still tries. That one is stopped by the store being read-only: it
# fails with EROFS on .../playwright-browsers/__dirlock and leaves the bundle
# untouched, so a download fallback is structurally impossible rather than merely
# discouraged. Scripts that run `playwright install` as a pre-flight (syntek-base's
# code/src/scripts/tests/e2e-py.sh does) log a warning and carry on.
#
# These are `--set-default`, not `--set`: a project that genuinely needs its own
# browsers can still export its own value without being wrapped out of it.
#
# NOTE the coupling this creates: the Python `playwright` release must be the one
# whose revisions this bundle ships. `just check-playwright` reports it — it reads
# pkgs.python3Packages.playwright.version, which nixpkgs bumps in the same
# update-script run as playwright-driver, so it cannot drift from the bundle. Do
# not derive it from playwright-driver.version by hand: that is the npm release
# number, and there is no PyPI 1.61.1 to match driver 1.61.1. A mismatch fails
# loudly with "Executable doesn't exist at .../chromium_headless_shell-<rev>",
# never silently.
#
# ── Holding consumers to that pin: UV_CONSTRAINT ─────────────────────────────
#
# PLAYWRIGHT_BROWSERS_PATH only says *where* the browsers are. It cannot make a
# wheel want the revisions that are actually there, and a resolver left to itself
# takes the newest release, which can expect revisions this bundle does not ship
# (playwright 1.63.0 and patchright 1.62.3 against the earlier 1.61 bundle). So
# point uv at a constraints file as well.
#
# A constraint bounds a version *without adding a dependency edge*, so nothing
# here drags playwright into an environment that did not already ask for it; it
# only binds when something in the resolution already depends on one of these.
#
# UV_CONSTRAINT is `--constraints` as an environment variable. Rechecked against
# uv 0.13.13 (21/12/2026; each subcommand's --help, plus a probe constraint
# applied through this wrapper) and uv 0.14.0 (29/12/2026; --help, unchanged),
# it is read by `uv pip install`, `uv pip
# compile`, `uv pip sync`, `uv tool run` (and so `uvx`), `uv tool install` and
# `uv add` — which covers the uvx path an MCP server is spawned on, and every
# ad-hoc `uvx --from ... python`. `uv add` honours it while resolving but does
# not write it into pyproject.toml, so the next `uv lock` is free of it.
#
# It is NOT read by `uv run` (including `uv run --with`), `uv sync`, `uv lock`,
# `uv export`, nor by `uv tool upgrade`, which takes no --constraints at all
# (re-run `uv tool install` to apply it). The project commands resolve from a
# project's lockfile, so a checkout still needs the pin written into its own
# pyproject.toml. That is the `[tool.uv] constraint-dependencies` block
# `just check-playwright` prints, and this variable does not replace it.
#
# `--set-default` again, and the variable takes a space-separated list, so a
# project that needs constraints of its own should append rather than clobber:
#
#     UV_CONSTRAINT="$UV_CONSTRAINT /path/to/mine.txt" uv pip install ...
#
# ── Why one pin is derived and the other is a literal ────────────────────────
#
# playwright comes from python3Packages.playwright.version for the reason the
# NOTE above gives: nixpkgs moves it in lockstep with the bundle, so a
# `nix flake update` carries the constraint along with the browsers instead of
# leaving a stale literal behind.
#
# patchright cannot be derived that way. It is a separate fork (Kaliiiiiiiiii-
# Vinyzu/patchright-python, what Scrapling's StealthyFetcher drives) on its own
# release cadence, and nixpkgs' python3Packages.patchright — 1.58.0 as of this
# writing, against a bundle on the 1.65 line — is packaged independently of
# playwright-driver, so it tracks the bundle only by coincidence. Deriving from
# it would pin the wrong revisions with a straight face. Hence a hand-maintained
# literal, to be rechecked whenever `just check-playwright` reports a move.
#
# To move it: take the newest patchright whose major.minor matches the required
# playwright pin, then diff its revisions against the bundle — they must match
# exactly, name for name.
#
#     uv pip install --target /tmp/pr 'patchright==<candidate>'
#     jq -r '.browsers[] | "\(.name) \(.revision)"' \
#       /tmp/pr/patchright/driver/package/browsers.json
#     ls "$(nix eval --raw '.#nixosConfigurations.laptop-intel.pkgs.playwright-driver.browsers')"
#
# Checked for the pins below (21/12/2026, bundle 1.65.2): playwright 1.65.3 asks
# for chromium 1255, chromium_headless_shell 1255, firefox 1572, webkit 2388 and
# ffmpeg 1013 — exactly what this bundle ships (winldd and android are
# Windows/Android-only and absent on Linux either way).
#
# ── patchright runs one line behind ──────────────────────────────────────────
#
# patchright does not match this bundle. PyPI has no patchright on the 1.65 line
# yet: the newest release is 1.64.4 (02/11/2026), and the upstream Node fork's
# v1.65.2 (09/12/2026) has not been published for Python. patchright 1.64.4, like
# 1.64.3 before it, still asks for chromium 1248, chromium_headless_shell 1248,
# firefox 1555 and webkit 2370 (ffmpeg 1013 matches). The pin sits on the newest
# 1.64 release rather than a fabricated match, and the two Chromium revisions it
# wants come from the nixpkgs that shipped them (playwright-driver 1.64.1, the
# nixpkgs-playwright-1-64 flake input), merged beside the main bundle as
# described under "Playwright" above. Firefox 1555 and WebKit 2370 are not
# carried: Scrapling only launches Chromium through patchright, so a patchright
# Firefox or WebKit launch would still fail with "Executable doesn't exist".
#
# Measured on devtower-intel (21/12/2026), through this wrapper's uvx with
# scrapling[ai]==0.5.4 and playwright==1.65.3: headless Chromium launches via
# patchright (Chromium 156, revision 1248) and via playwright (Chromium 159,
# revision 1255), Scrapling's StealthyFetcher and AsyncStealthySession both
# fetch https://example.com, and so does the MCP server's browser_fetch_once
# tool, called over stdio. Against the plain bundle the same patchright launch
# fails with "Executable doesn't exist at .../chromium_headless_shell-1248/...".
#
# The extra set is not cheap: about 950 MiB on disk while it is carried (127
# store paths that the main bundle's closure does not already have, the set
# included), because the older nixpkgs brings its own glibc and systemd runtime
# alongside the browsers. Measured on devtower-intel (21/12/2026): `nix path-info
# -r` of both browser sets, then `nix path-info -s` summed over the paths only
# the patchright set needs. That cost is a reason to retire it promptly.
#
# This is self-retiring. Recheck PyPI for a patchright on the bundle's line;
# once its browsers.json matches the bundle (`just check-playwright` reports
# whether patchright's revisions are present in the plain bundle), move the pin,
# then delete the flake input and the overlay in modules/software/development.nix.
# This file needs no edit: without the overlay it falls back to the plain bundle.
#
# The floor matters too. scrapling 0.4.15's `fetchers` extra, which `scrapling[ai]`
# (the Scrapling MCP server) pulls in, requires patchright>=1.62.1 and
# playwright>=1.62.0, so the earlier 1.61.2 pin made `uvx --from scrapling[ai]`
# unresolvable. scrapling 0.5.4 (13/12/2026, the version home/modules/mcp-launch.py pins) raises
# those to patchright>=1.64.4 and playwright>=1.64.1, which is why the pin is
# 1.64.4 and not 1.64.3: with 1.64.3, the 0.5 line would not resolve at all.
# Scrapling 0.5.4 launches every browser through patchright, Chromium only:
# StealthyFetcher and its sessions, which back all the MCP server's browser_*
# tools (browser_fetch_once, browser_open and the rest). DynamicFetcher is gone
# from the 0.5 line, and nothing in the package imports playwright; it is still
# a declared dependency, so its pin still has to resolve. It no longer uses
# camoufox.
{
  lib,
  uv,
  symlinkJoin,
  makeWrapper,
  writeText,
  runCommand,
  playwright-driver,
  # Extra browser revisions for patchright, linked beside the bundle; null means
  # the bundle alone. Supplied by the overlay in modules/software/development.nix
  # — see "patchright runs one line behind" above.
  playwright-browsers-patchright ? null,
  # Read for its `version` string only — no build, no closure edge. See "Why one
  # pin is derived and the other is a literal" above.
  python3Packages,
  # Newest gcc in this nixpkgs. Must be >= the gcc every other closure on the host
  # was built with — see "Why this list is one package" above.
  gcc16,
}:

let
  # Hand-maintained; nixpkgs' own patchright does not track the browser bundle.
  patchrightVersion = "1.64.4";

  # The bundle, or the bundle merged with patchright's revisions. One symlink per
  # `<name>-<revision>` entry, pointing at the browser's own store path.
  playwrightBrowsers =
    if playwright-browsers-patchright == null then
      playwright-driver.browsers
    else
      runCommand "playwright-browsers-merged" { } ''
        mkdir "$out"
        for entry in ${playwright-driver.browsers}/* ${playwright-browsers-patchright}/*; do
          name=$(basename "$entry")
          if [ -e "$out/$name" ]; then
            echo "playwright-browsers-merged: $name is in both sets" >&2
            exit 1
          fi
          ln -s "$(readlink -f "$entry")" "$out/$name"
        done
      '';

  browserConstraints = writeText "uv-browser-constraints.txt" ''
    playwright==${python3Packages.playwright.version}
    patchright==${patchrightVersion}
  '';
in

symlinkJoin {
  name = "uv-manylinux-${uv.version}";
  paths = [ uv ];

  nativeBuildInputs = [ makeWrapper ];

  # Both entrypoints: `uvx` is a separate binary, not a `uv` subcommand alias, so
  # wrapping only `uv` would leave every `uvx ...` invocation unfixed.
  postBuild = ''
    for prog in uv uvx; do
      wrapProgram "$out/bin/$prog" \
        --suffix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ gcc16.cc.lib ]}" \
        --set-default PLAYWRIGHT_BROWSERS_PATH "${playwrightBrowsers}" \
        --set-default PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD "1" \
        --set-default UV_CONSTRAINT "${browserConstraints}"
    done
  '';

  # symlinkJoin does not carry passthru across, which would drop uv's updateScript
  # and tests from the wrapped attribute. `unwrapped` is the escape hatch for
  # anything that genuinely needs the bare binary.
  passthru = (uv.passthru or { }) // {
    unwrapped = uv;
    inherit browserConstraints playwrightBrowsers;
  };

  meta = uv.meta // {
    description = "${uv.meta.description}, wrapped for manylinux wheels and the nixpkgs Playwright browsers";
    mainProgram = "uv";
  };
}
