{ config, lib, pkgs, inputs, ... }:

let
  # Language servers that nixpkgs does not carry. They are wired into Zed and
  # Neovim in home/modules/{editor,neovim}.nix; see the files themselves for why
  # they are built here rather than pulled from nixpkgs. These `let` bindings shadow the
  # `with pkgs;` names in the package list below.
  laravel-ls = pkgs.callPackage ../../pkgs/laravel-ls.nix { };
  django-template-lsp = pkgs.callPackage ../../pkgs/django-template-lsp.nix { };
  pytest-language-server = pkgs.callPackage ../../pkgs/pytest-language-server.nix { };
  django-language-server = pkgs.callPackage ../../pkgs/django-language-server.nix { };
  quadlet-lsp = pkgs.callPackage ../../pkgs/quadlet-lsp.nix { };

  # uv, wrapped so the Python processes it launches can load manylinux wheels and
  # find the nixpkgs Playwright browsers. Without it, any wheel that dlopens
  # libstdc++ (greenlet, and so all of playwright and scrapling) fails to import.
  # See pkgs/uv-manylinux.nix for the full reasoning, and for why this is scoped
  # to uv rather than exported into the session — the short version is that an
  # exported LD_LIBRARY_PATH outranks DT_RUNPATH and takes out hyprlock.
  uv-manylinux = pkgs.callPackage ../../pkgs/uv-manylinux.nix { };

  # copier, ahead of nixpkgs; see pkgs/copier.nix
  copier = pkgs.callPackage ../../pkgs/copier.nix { };

  # cargo-nextest and maturin, ahead of nixpkgs; see
  # pkgs/cargo-tools.nix
  cargoTools = pkgs.callPackage ../../pkgs/cargo-tools.nix { };

  # Virtual Pixel 8 Pro (Android 17, Google Play) for testing APKs without a
  # phone. See pkgs/android-emulator.nix.
  android-emulator = pkgs.callPackage ../../pkgs/android-emulator.nix { };

  # iPhone counterpart to adb, pinned ahead of nixpkgs (whose copy is old and
  # does not evaluate); see pkgs/pymobiledevice3.nix.
  pymobiledevice3 = pkgs.callPackage ../../pkgs/pymobiledevice3.nix { };

  # scrcpy with its screenshots and recordings kept somewhere fixed; see
  # pkgs/phone-mirror.nix. Where the data drive is mounted (devtower-intel),
  # they follow its layout (docs/SHARED-DATA-DRIVES.md) through ~/Data, the
  # bind mount, so they are mirrored nightly, open from Windows and sit inside
  # the ElevenLabs/syntek-media base path: screenshots beside the phone's own
  # photos (photos/pixel-8-pro/, outside its Syncthing folders) and recordings
  # with raw source footage (film/media/). Hosts without the drive use the
  # XDG Pictures/Videos folders.
  phone-mirror = pkgs.callPackage ../../pkgs/phone-mirror.nix (
    if config.fileSystems ? "/mnt/data" then {
      screenshotDir = "$HOME/Data/personal/photos/pixel-8-pro/scrcpy";
      recordingDir = "$HOME/Data/personal/film/media/scrcpy";
      requireMount = "$HOME/Data";
    } else { }
  );

  # AI agent CLIs. Keep nixpkgs' Antigravity CLI with its self-updater off;
  # perplexity-cli is not in nixpkgs. Home Manager configures their MCP servers.
  antigravity-cli = pkgs.callPackage ../../pkgs/antigravity-cli.nix { };
  perplexity-cli = pkgs.callPackage ../../pkgs/perplexity-cli.nix { };

  # Snyk's official release binary; nixpkgs' `snyk` builds only the legacy
  # TypeScript CLI and lacks sbom, whoami and the MCP server. See pkgs/snyk.nix.
  snyk = pkgs.callPackage ../../pkgs/snyk.nix { };

  # Code graphs for coding agents. code-review-graph is not in nixpkgs, so it is
  # a pinned uvx wrapper; graphify uses nixpkgs' version and source, with
  # its MCP extra and patched skills. Both are also the shared MCP servers
  # (home/modules/mcp-servers.nix) and graphify's skills are linked per client
  # (home/modules/agent-skills.nix) — the same files, so one version everywhere.
  # graphify must stay system-wide: its skills record the profile path
  # /run/current-system/sw/bin/graphify-python (see pkgs/graphify/default.nix).
  code-review-graph = pkgs.callPackage ../../pkgs/code-review-graph.nix { };

  # TEMPORARY: kcat without Avro/Schema Registry support. Its libserdes
  # dependency fails to compile against glibc 2.44 (tinycthread redeclares
  # pthread_once), which fails the whole system build. kcat's configure
  # detects avro-c and libserdes, so with both null it builds without them;
  # plain produce/consume/metadata (-P, -C, -L) is unaffected. Drop this
  # binding once nixpkgs' libserdes builds again.
  kcat = pkgs.kcat.override {
    avro-c = null;
    libserdes = null;
  };

  # cargo-xwin cross-compiles to x86_64-pc-windows-msvc (the target Windows CI
  # runners build) and needs clang-cl, lld-link and llvm-lib on PATH. They are
  # put on cargo-xwin's PATH only, not the system's, so an unwrapped clang never
  # shadows a project's own. One-time setup: `rustup target add
  # x86_64-pc-windows-msvc`; the first build downloads the MSVC CRT and Windows
  # SDK into ~/.cache/cargo-xwin, which accepts Microsoft's licence for them.
  # `cargo xwin test` runs the test binaries under Wine (wineWow64Packages below).
  cargo-xwin = pkgs.symlinkJoin {
    name = "cargo-xwin-with-llvm-${pkgs.cargo-xwin.version}";
    paths = [ pkgs.cargo-xwin ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/cargo-xwin --prefix PATH : ${pkgs.lib.makeBinPath [
        pkgs.llvmPackages.clang-unwrapped
        pkgs.llvmPackages.lld
        pkgs.llvmPackages.llvm
      ]}
    '';
  };
  graphify = pkgs.callPackage ../../pkgs/graphify { };
in
{
  # Development tools and environment
  # IDEs, language servers, build tools, version control

  # services.localLlm.* options: llama.cpp with CUDA + OpenBLAS for NVIDIA
  # hosts. Off unless a host enables it, so importing it here only makes the
  # option available from the dev stage upward (devtower-intel turns it on).
  imports = [
    ./local-llm.nix
    ./ddev-ca.nix # DDEV's mkcert CA, trusted per machine (just ddev-ca)
    ./dev-hosts.nix # /etc/hosts for story worktree stacks (just dev-host-add)
  ];

  # androidenv (the SDK behind android-emulator) refuses to evaluate until the
  # Android SDK licence is accepted — this line is that acceptance. Scoped to the
  # hosts that import this module, which are the ones that get the emulator.
  nixpkgs.config.android_sdk.accept_license = true;

  # TEMPORARY: Chromium and Chromium headless shell at revision 1248, from the
  # nixpkgs that shipped playwright-driver 1.64.1 (the nixpkgs-playwright-1-64
  # flake input), for patchright 1.64.4 — the newest on PyPI, one line behind
  # the main bundle. pkgs/uv-manylinux.nix takes this by name through
  # callPackage and links it beside pkgs.playwright-driver.browsers, so every
  # uv wrapper (here, the MCP servers in home/modules/mcp-servers.nix and the
  # uv-built CLIs) sees both sets of revisions. Firefox, WebKit and ffmpeg are
  # left out: Scrapling drives Chromium only, and ffmpeg 1013 is in the main
  # bundle already. Remove this, and the flake input, once `just
  # check-playwright` reports patchright's revisions present without it.
  nixpkgs.overlays = [
    (final: _prev: {
      playwright-browsers-patchright =
        inputs.nixpkgs-playwright-1-64.legacyPackages.${final.stdenv.hostPlatform.system}.playwright-driver.browsers.override {
          withFirefox = false;
          withWebkit = false;
          withFfmpeg = false;
        };
    })
  ];

  # usbmuxd multiplexes the iPhone's USB connection; pymobiledevice3 and
  # libimobiledevice both talk to the phone through its socket. The module adds
  # the udev rules that start it when an Apple device is plugged in.
  services.usbmuxd.enable = true;

  environment.systemPackages = with pkgs; [
    # Version Control
    git
    gh                  # GitHub CLI
    git-lfs            # Git Large File Storage

    # Environment management
    direnv            # Auto-load dev environments per directory

    # Build tools
    gnumake
    cmake
    ninja

    # Container tools
    docker
    docker-compose
    ddev              # Docker-based local PHP+Node.js dev environments
    podman-compose    # compose files under rootless Podman (`podman compose`
                      #   would otherwise pick docker-compose first)
    buildah           # OCI image builds without a daemon (what `podman build` uses)
    skopeo            # inspect/copy images between registries without pulling
    dive              # browse image layers and wasted space

    # Kubernetes, run locally. kind and minikube both run a cluster inside
    # Docker or Podman (kind: KIND_EXPERIMENTAL_PROVIDER=podman; minikube:
    # --driver=docker|podman|kvm2, kvm2 through libvirtd below).
    kubectl
    kubernetes-helm   # helm (helm-ls is already wired into Zed and Neovim)
    kind              # Kubernetes in containers; quick throwaway clusters
    minikube          # Kubernetes with addons (ingress, metrics-server)
    kustomize
    k9s               # terminal UI for clusters
    kubectx           # kubectx / kubens context and namespace switching
    stern             # tail logs across pods

    # Message brokers, caches and queues. These are the servers and CLIs, for
    # one-off local runs (`redis-server --port 6380`, `valkey-server`,
    # `rabbitmq-server`, kafka-server-start.sh in KRaft mode); none runs as a
    # system service, so project stacks in Docker/Podman keep their ports.
    # Bull/BullMQ is a Node library on top of Redis or Valkey: nothing to
    # install beyond one of the two.
    (lib.hiPrio redis) # redis-server, redis-cli. hiPrio: valkey also ships
                      #   redis-* compatibility names; these stay real Redis
    valkey            # valkey-server, valkey-cli
    apacheKafka       # broker plus kafka-topics.sh, kafka-console-*.sh, etc.
    kcat              # Kafka producer/consumer/metadata CLI
    rabbitmq-server   # rabbitmq-server, rabbitmqctl, rabbitmq-plugins
    rabbitmqadmin-ng  # rabbitmqadmin: management HTTP API CLI

    # Provisioning
    ansible
    ansible-lint      # rung 1 of the Debian ladder: caught broken Jinja that
                      #   `ansible-playbook --syntax-check` passed (N-023)
    cloud-utils       # cloud-localds: cloud-init seed ISOs for throwaway Debian/Ubuntu lab VMs
    opentofu          # tofu: Terraform-compatible (terraform-ls is in the editors)

    # Benchmarking
    hyperfine         # command benchmarks: the Bun vs Node and bun vs pnpm runs

    bubblewrap        # bwrap: unprivileged sandboxing. syntek-evaluation's
                      #   Antigravity catalog runs `agy --version` inside it

    # Database tools
    postgresql
    sqlite
    mariadb           # MySQL-compatible database (client + server)
    # Better MySQL/MariaDB CLI with auto-completion. mycli 2.20.0 pins
    # pycryptodomex~=3.23 but nixpkgs ships 3.24.1; drop once nixpkgs relaxes it.
    (mycli.overridePythonAttrs (old: {
      pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [ "pycryptodomex" ];
    }))
    # SQL viewers. DBeaver: browse and edit data in grids, ER diagrams,
    # exports. lazysql: quick vim-key checks from a terminal (Zed task on
    # ctrl-alt-d, home/modules/editor.nix). Neovim's side is vim-dadbod-ui
    # (home/modules/neovim.nix), which shells out to the clients above.
    # DBeaver's saved passwords are only obfuscated: save them for local
    # DDEV databases only.
    dbeaver-bin       # DBeaver Community (Apache-2.0); nixpkgs has no `dbeaver`
    lazysql           # TUI; connections in ~/.config/lazysql/config.toml or a
                      #   per-project .lazysql.toml (not Nix-managed: it rewrites them)

    # API testing
    postman
    insomnia

    # Node.js — fnm for per-project version management
    # Usage: fnm install 20, fnm use 20, or auto-switch via .node-version
    nodejs_26           # System-level Node.js 26 LTS (for global tools);
                        #   includes npm and npx, so no separate npm package
    fnm                 # Fast Node Manager (per-project Node.js versions)
    yarn
    pnpm
    bun                 # JS runtime + package manager (projects with bun.lock)

    # Deployment
    wrangler            # Cloudflare CLI: `wrangler login`, then
                        #   `wrangler pages deploy <dir> --project-name <name>`

    # Python — uv handles version management and virtual environments
    # Usage: uv python install 3.12, uv venv, uv pip install ...
    python314           # Default for new projects
    python314Packages.pip
    python314Packages.virtualenv
    python313           # For legacy projects
    python313Packages.pip
    python313Packages.virtualenv
    uv-manylinux        # Fast Python package installer + version manager (uv,
                        #   wrapped — see the let block above)
    copier              # Project scaffolding from templates (copier copy/update)

    # Rust toolchain via rustup (provides rustc, cargo, rustfmt, clippy)
    # After install: rustup default stable && rustup component add rust-analyzer
    rustup

    # Building Rust CLIs for other operating systems. Linux and Windows build
    # here; macOS cannot (Apple's SDK licence ties it to Apple hardware), so its
    # leg runs on a Mac or a macOS CI runner. Real Windows and WSL runs use the
    # dual-boot Windows or a Windows CI runner; Wine is a fast smoke test only.
    cargo-xwin          # x86_64-pc-windows-msvc (wrapped; see the let block)
    cargo-zigbuild      # Linux targets against a chosen glibc, and musl
    zig                 #   (the linker cargo-zigbuild drives)
    cargo-cross         # `cross build/test` in target containers (Docker/Podman)
    wineWow64Packages.stable # run Windows test binaries (`cargo xwin test`)

    # Cargo subcommands. These are plain binaries (`cargo foo` runs
    # `cargo-foo` from PATH), so they work with whichever rustup toolchain is
    # active. Nix supplies them instead of `cargo install` into ~/.cargo/bin.
    # Supply chain / security
    cargo-deny          # licence, advisory, ban and source checks (deny.toml)
    cargo-audit         # RustSec advisory scan of Cargo.lock
    cargo-cyclonedx     # CycloneDX SBOM generation
    cargo-sbom          # SPDX / CycloneDX SBOM generation
    # Testing / coverage
    cargoTools.cargo-nextest # faster test runner
    cargo-insta         # snapshot test review (`cargo insta review`)
    cargo-mutants       # mutation testing
    cargo-llvm-cov      # coverage (needs `rustup component add llvm-tools-preview`)
    cargo-fuzz          # libFuzzer targets (`cargo +nightly fuzz run`)
    # Dependency hygiene
    cargo-edit          # cargo upgrade / set-version
    cargo-outdated      # list outdated dependencies
    cargo-machete       # find unused dependencies (fast, stable)
    cargo-udeps         # find unused dependencies (precise, `cargo +nightly udeps`)
    cargo-semver-checks # catch semver-breaking API changes before publishing
    # Development
    cargo-expand        # show macro-expanded source
    bacon               # background check/clippy/test watcher
    taplo               # TOML formatter, linter and LSP (Cargo.toml, deny.toml)
    # Web stack CLIs (Leptos, SQLx, SeaORM). Tokio/Tower/Axum/Serde/utoipa/rmcp
    # need nothing extra: rust-analyzer expands their macros.
    cargo-leptos        # Leptos build/serve/watch (SSR + hydrate)
    leptosfmt           # view! macro formatter (per-project rust-analyzer.toml)
    sqlx-cli            # cargo sqlx prepare/migrate (.sqlx offline query cache)
    sea-orm-cli         # SeaORM entity generation and migrations
    binaryen            # wasm-opt, which cargo-leptos --release requires; not
                        #   tied to crate versions, unlike wasm-bindgen-cli
                        #   (that one belongs in each project's dev shell)
    geckodriver         # WebDriver for wasm-bindgen-test and browser tests;
                        #   drives firefox-devedition (point a project's
                        #   webdriver.json "binary" at it)
    rust-bindgen # bindgen CLI (C headers -> Rust FFI bindings)
    cargoTools.maturin # build/publish PyO3 Rust crates as Python wheels

    # PHP — used by DDEV projects and Blade templates
    php                 # PHP interpreter
    phpPackages.composer # PHP dependency manager
    # Intelephense LSP is downloaded automatically by Zed's PHP extension

    # ── Language servers ────────────────────────────────────────────────
    # One system-wide set, shared by Zed and Neovim. Both editors are pointed at
    # these exact store paths (home/modules/editor.nix pins `lsp.<server>.binary`,
    # home/modules/neovim.nix pins each server's `cmd`) so neither downloads its
    # own copy at runtime and both report identical diagnostics.

    # Web — TypeScript, JavaScript, React / React Native
    typescript-language-server  # tsserver-backed LSP (Neovim)
    vtsls                       # same tsserver via the VS Code TS service (Zed's default)
    vscode-langservers-extracted  # HTML, CSS, JSON and ESLint servers
    tailwindcss-language-server   # Tailwind class completion + linting
    emmet-language-server         # Emmet abbreviations in HTML/JSX/Blade
    htmx-lsp                      # hx-* attribute completion

    # Python / Django
    pyright                     # Python type checking
    django-template-lsp         # {% %} tags, template/static/url names (djlsp)
    django-language-server      # djls: template diagnostics, folding, symbols
    pytest-language-server      # pytest fixtures: definition, completion, refs

    # PHP / Laravel / Livewire / Blade
    intelephense                # PHP LSP; also serves Blade via Zed's blade extension
    laravel-ls                  # Laravel routes, views, config keys, env vars

    # Rust — rust-analyzer is a per-user package (home/modules/claude.nix), which
    # sits ahead of rustup's proxy on PATH for the editors and AI clients

    # Slint (UI markup)
    slint-lsp                   # Slint LSP (wired into Zed and Neovim)
    slint-viewer                # Live preview/reload of a .slint file
    slint-tr-extractor          # Extract translatable strings -> gettext .pot

    # ── AI coding agents ─────────────────────────────────────────────────────
    # claude-code is added per-host (hosts/*/configuration-full.nix) alongside
    # its home-manager module; these are plain CLIs, so they live here and land
    # from stage 3 (dev) upward. codex, agy and opencode do have small
    # home-manager modules (home/modules/{codex,antigravity,opencode}.nix), but
    # those only register the MCP servers shared with Claude Code
    # (home/modules/mcp-servers.nix) — plus, for opencode, the local llama.cpp
    # provider on hosts that run one.
    #
    # codex resolves to the codex-cli-nix overlay in
    # modules/core/base-configuration.nix, NOT the nixpkgs attr — see the
    # comment there — on the full configs, which are the only ones importing
    # that file; stages 3–5 get nixpkgs' codex. Auth: `codex login` (ChatGPT
    # sign-in) or OPENAI_API_KEY.
    codex                       # OpenAI Codex CLI (Apache-2.0)
    antigravity-cli             # Google Antigravity CLI, binary `agy` (unfree;
                                #   nixpkgs version, wrapped above). Auth:
                                #   Google sign-in on first `agy` run (tokens in
                                #   the Secret Service keyring) or GEMINI_API_KEY.
    perplexity-cli              # Perplexity Search API CLI, binary `pplx` (unfree,
                                #   binary-only). Auth: `pplx auth login` or
                                #   PERPLEXITY_API_KEY.
    ctx7                        # Context7 CLI from nixpkgs (MIT): `ctx7 library`
                                #   and `ctx7 docs` fetch current library docs
                                #   from the shell (0.8.0). Works anonymously;
                                #   `ctx7 login` (OAuth) or CONTEXT7_API_KEY
                                #   raises rate limits. Don't run `ctx7 setup`
                                #   or `upgrade`: the MCP server and skills
                                #   are managed by Home Manager
                                #   (home/modules/mcp-servers.nix), and the
                                #   store is read-only — bump via nixpkgs.
    snyk                        # Snyk CLI (Apache-2.0; official 1.1310.0
                                #   binary, see pkgs/). `snyk test`, `snyk
                                #   code test`, `snyk sbom`, `snyk mcp`. Auth:
                                #   `snyk auth` (OAuth) or SNYK_TOKEN.
    opencode                    # OpenCode agent CLI from nixpkgs (MIT).
                                #   Local Qwen via llama-server on
                                #   devtower-intel; hosted providers: `opencode
                                #   auth login` (credentials in its SQLite db).
    code-review-graph           # SQLite code graph: blast radius of a change
                                #   (MIT; 2.3.9 via uvx, see pkgs/). Per repo:
                                #   `code-review-graph build`, then `update`.
    graphify                    # Code + docs knowledge graph, `/graphify` skill
                                #   (Apache-2.0/MIT; 0.9.91). Also graphify-mcp
                                #   and graphify-python.

    # REMOVED 20/09/2026: gemini-cli-bin (and gemini-cli). Google retired Gemini
    # CLI for unpaid, Pro and Ultra accounts in favour of Antigravity CLI, and
    # nixpkgs now carries meta.problems.removal on the package — it still builds
    # but warns on every eval, and will be dropped outright. It was already
    # unusable here: auth needs an enterprise account or a GEMINI_API_KEY.
    #
    # The successor is `antigravity-cli` above (binary `agy`, not `gemini`) — a
    # different tool, not a rename, added deliberately on 27/09/2026 rather than
    # as a drop-in swap. It shares ~/.gemini with the old CLI (settings in
    # ~/.gemini/config, state in ~/.gemini/antigravity-cli).
    # https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/

    # Swift
    # NOTE: nixpkgs' Swift on Linux is 5.10.1 and has been static for some time —
    # well behind upstream Swift 6.x. Fine for tooling/LSP on existing code; if a
    # project needs a 6.x toolchain, use swiftly or the official Linux tarball
    # under nix-ld rather than expecting `nix flake update` to move this.
    swift                       # Swift compiler + Foundation
    sourcekit-lsp               # Swift/C/C++/ObjC LSP (ships with the toolchain)
    swiftformat                 # Swift formatter
    swiftlint                   # Swift linter

    # Kotlin
    kotlin                      # Kotlin compiler (kotlinc)
    kotlin-language-server      # Kotlin LSP
    ktlint                      # Kotlin linter + formatter
    ktfmt                       # Kotlin formatter (Facebook/Meta style)

    # Android
    # No udev rules or adbusers group needed: systemd 258+ grants the logged-in
    # user access to Android devices via uaccess, which is why nixpkgs retired
    # `programs.adb` (its removal notice says to add android-tools instead). The
    # first connection still needs "Allow USB debugging" accepted on the phone.
    android-tools               # adb + fastboot (sideload APKs, logcat, flashing)
    scrcpy                      # mirror + control a phone over adb (USB or
                                #   `adb tcpip`); also drives the emulator
    phone-mirror                # scrcpy on workspace 42 with --record and
                                #   --screenshot saved to fixed folders
    android-emulator            # virtual Pixel 8 Pro: `android-emulator app.apk`
                                #   (see the let block above; needs KVM)

    # iPhone (no shell without a jailbreak: only the services Apple exposes)
    # First connection: unlock the phone and accept "Trust This Computer".
    pymobiledevice3             # adb-alike: apps, syslog, afc, screenshots,
                                #   port forwards, backups (see the let block)
    libimobiledevice            # idevicepair, ideviceinfo, idevicesyslog… —
                                #   stable nixpkgs fallback, weaker on iOS 17+
    ifuse                       # mount the phone's media area (DCIM) as files

    # TeX
    texlab                      # LaTeX/BibTeX LSP (build, forward search, refs)

    # Shell
    bash-language-server        # sh/bash/zsh, backed by shellcheck below

    # Config / infra languages
    terraform-ls                               # Terraform / OpenTofu HCL language server
    tflint                                     # Terraform linter
    nixd                                       # Nix language server (used by Zed)
    nil                                        # Nix language server (used by Neovim)
    lua-language-server                        # Lua (for Neovim config)
    taplo                                      # TOML language server + formatter
    yaml-language-server                       # YAML + schema validation
    nginx-language-server                      # nginx.conf completion + hover
    systemd-lsp                                # systemd unit files (Neovim only)
    quadlet-lsp                                # Podman Quadlet units (.container, .pod…)
    dockerfile-language-server                 # Dockerfile (docker-langserver)
    docker-compose-language-service            # docker-compose*.yml
    graphql-language-service-cli               # GraphQL (graphql-lsp)
    prisma-language-server                     # Prisma schema
    postgres-language-server                   # PostgreSQL .sql files (postgres_lsp)
    helm-ls                                    # Helm chart templates (helm_ls)
    crates-lsp                                 # Cargo.toml dependency versions
    vacuum-go                                  # OpenAPI linter + LSP (Neovim only)

    # ── Linters and formatters (shared by all editors) ──────────────────
    ruff                        # Python linter + formatter (fast!)
    prettier                    # JS/TS/JSON/YAML/Markdown formatter
    eslint                      # JavaScript/TypeScript linter
    shellcheck                  # Shell static analysis (bash-language-server uses it)
    shfmt                       # Shell formatter
    blade-formatter             # Laravel Blade template formatter
    phpPackages.php-cs-fixer    # PHP formatter (PSR-12 etc.)

    # TeX engines — pdflatex, xelatex, lualatex, latexmk, biber, full CTAN set.
    # texliveFull is a large closure (~7GB); texliveMedium is the same engines with
    # a trimmed package set if that ever needs reclaiming.
    texliveFull

    # Document conversion (markdown/html/docx/... -> PDF and between formats)
    pandoc                                     # universal document converter
    wkhtmltopdf                                # HTML -> PDF (also pandoc --pdf-engine=wkhtmltopdf)

    # ── Native build dependencies (pkg-config-discoverable) ──────────────────
    # Rust crates that bind C libraries resolve them through pkg-config in a
    # build script, which runs BEFORE any of the crate's own code compiles — so
    # a missing .pc file aborts `cargo check`/`clippy` for the whole workspace,
    # not just the crate that needs it.
    #
    # The concrete case: Slint's desktop backend pulls
    #   slint -> i-slint-common -> fontique -> yeslogic-fontconfig-sys
    # which needs `fontconfig.pc`. On Debian/Fedora fontconfig-dev is usually
    # already present, so this only bites on NixOS.
    #
    # Two things are required, and the second is the one that is easy to miss:
    #   1. the `dev` output (the `out` output carries no .pc file at all), and
    #   2. PKG_CONFIG_PATH, set below — pkg-config's compiled-in search path
    #      does not include the NixOS system profile, so even a linked .pc is
    #      invisible without it.
    #
    # This is a convenience for ad-hoc work. The reproducible answer is still a
    # per-project flake devShell listing these in buildInputs; that keeps the
    # dependency recorded in the project that actually needs it.
    pkg-config
    fontconfig.dev              # fontconfig.pc — Slint/fontique, cosmic-text, ab_glyph
    freetype.dev                # freetype2.pc — font rasterisation, pulled with fontconfig
  ];

  # Make the .pc files above discoverable. pkg-config does not search the NixOS
  # system profile by default; without this the packages are installed but every
  # build script still reports them missing.
  #
  # Unlike LD_LIBRARY_PATH — which outranks DT_RUNPATH and has broken hyprlock in
  # this config before (see pkgs/uv-manylinux.nix) — PKG_CONFIG_PATH is read only
  # by pkg-config at build time and never by the dynamic loader, so exporting it
  # session-wide is safe.
  #
  # SCOPE: this only applies OUTSIDE a Nix build. nixpkgs' pkg-config is a
  # wrapper that does, when its setup hook has run (i.e. inside a derivation or
  # `nix develop`):
  #     PKG_CONFIG_PATH=$PKG_CONFIG_PATH_<target> exec .../pkg-config "$@"
  # so it REPLACES the value below with one derived from that shell's
  # buildInputs. A project devShell therefore still has to list fontconfig and
  # pkg-config itself — this setting will not leak into it, by design.
  environment.sessionVariables.PKG_CONFIG_PATH =
    "/run/current-system/sw/lib/pkgconfig:/run/current-system/sw/share/pkgconfig";

  # `/lib` is in the default pathsToLink (so /lib/pkgconfig already populates);
  # /share/pkgconfig is not, and some packages ship their .pc there instead.
  environment.pathsToLink = [ "/share/pkgconfig" ];

  # Orca screen reader, for manual accessibility testing alongside axe in
  # Playwright. The module also enables speech-dispatcher; at-spi2-core comes
  # with it. Nothing autostarts: run `orca` (or `orca --setup`) when testing.
  services.orca.enable = true;

  # Docker configuration
  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;
  };

  # Rootless Podman alongside Docker, for probing dev stacks without a root
  # daemon (syntek-base MAP-FRAMEWORK-NEUTRAL-FOUNDATION N-034). Run it as the
  # user: `podman`, `podman-compose`, or `systemctl --user start podman.socket`
  # for a Docker-API socket at $XDG_RUNTIME_DIR/podman/podman.sock. The
  # subuid/subgid ranges rootless needs come from isNormalUser
  # (autoSubUidGidRange). dockerCompat and dockerSocket stay off: both assert
  # against virtualisation.docker, and `docker` must keep meaning Docker.
  # net.ipv4.ip_unprivileged_port_start is deliberately left at 1024, so a
  # rootless container still cannot bind ports below it (port 81 included);
  # the probe should measure that, not have it hidden.
  virtualisation.podman.enable = true;

  # Enable virtualization for VMs
  virtualisation.libvirtd = {
    enable = true;
  };
}
