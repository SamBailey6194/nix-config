# Blender MCP: Blender Lab's own MCP server (https://www.blender.org/lab/mcp-server/,
# source https://projects.blender.org/lab/blender_mcp), not the community
# ahujasid "MCP for Blender". Two halves that talk over localhost:9876:
#
#   MCP client ⇐ stdio ⇒ blender-mcp (this package) ⇐ TCP ⇒ the "MCP" add-on in Blender
#
# `blender-mcp` is the server and the CLI in one: the shared MCP launcher runs
# it (home/modules/mcp-servers.nix), and it is on PATH for anything else. Its
# `*_for_cli` tools need no running Blender: each opens a .blend in
# `blender --background`, found through BLENDER_PATH, which the wrapper sets to
# the same Blender the system installs (with --disable-autoexec), so the
# headless tools and the GUI are one version.
#
# `blender-mcp --transport http` serves the same tools on 127.0.0.1:8000 for
# browser-based clients (llama.cpp's web UI). It has no authentication or
# per-tool approval, and upstream allows every CORS origin with DNS-rebinding
# protection off, so while it runs any web page you open can call
# execute_blender_code. Run it only for as long as you need it.
#
# `addon` (passthru) is the add-on's source directory. home/modules/blender.nix
# links it into Blender's user extensions and enables it; the add-on's own
# preference "Auto Start" (default on) then starts the bridge when the GUI
# starts. It is ignored in --background, where `blender --background file.blend
# --command blender_mcp` serves the bridge instead.
#
# Not on PyPI (the PyPI "blender-mcp" is the community project), so this builds
# the pinned commit with nixpkgs' docutils, mcp_1 and pyyaml. To bump: move `rev`
# to a newer commit or tag on projects.blender.org, refresh `hash`
# (lib.fakeHash, then the hash the build reports) and check the add-on's
# blender_version_min still fits the Blender in modules/software/creative.nix.
{
  lib,
  fetchgit,
  python3Packages,
  makeWrapper,
  writeShellScript,
  blender,
}:

let
  # v1.0.2 plus the large-response truncation fix (#31) and the 5.2 manual and
  # API reference the docs tools search.
  rev = "dbbf836ad4b1025f14a2b3b504c43903f39e0b04";
  src = fetchgit {
    url = "https://projects.blender.org/lab/blender_mcp.git";
    inherit rev;
    hash = "sha256-7+v0AzVpDvDqddnDdCObQRirUpo6gF6aMiUFCsyrW3E=";
  };

  # The *_for_cli tools open a path the model picks. Without this, a .blend
  # with embedded scripts would run them whenever the user has turned on
  # Preferences > Save & Load > Auto Run Python Scripts.
  headless = writeShellScript "blender-mcp-blender" ''
    exec ${blender}/bin/blender --disable-autoexec "$@"
  '';
in
python3Packages.buildPythonApplication {
  pname = "blender-mcp";
  version = "1.0.2-unstable-2026-09-29";
  pyproject = true;

  inherit src;
  sourceRoot = "${src.name}/mcp";

  build-system = [ python3Packages.setuptools ];
  # Upstream pins mcp<2; nixpkgs' `mcp` is 2.x (FastMCP renamed), so the 1.x
  # SDK nixpkgs keeps as mcp_1.
  dependencies = with python3Packages; [
    docutils
    mcp_1
    pyyaml
  ];

  nativeBuildInputs = [ makeWrapper ];

  # A BLENDER_PATH already in the environment still wins.
  makeWrapperArgs = [ "--set-default" "BLENDER_PATH" "${headless}" ];

  pythonImportsCheck = [ "blmcp" ];

  passthru = {
    inherit blender;
    addon = "${src}/addon/blender_mcp_addon";
  };

  meta = {
    description = "Blender Lab's MCP server for Blender's Python API and documentation";
    homepage = "https://www.blender.org/lab/mcp-server/";
    license = lib.licenses.gpl3Plus;
    mainProgram = "blender-mcp";
    platforms = lib.platforms.linux;
  };
}
