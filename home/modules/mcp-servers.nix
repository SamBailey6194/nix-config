# Shared inventory from the reference Ubuntu Claude Code configuration.
# Credentials are resolved at runtime, never by Nix evaluation.
#
# An entry may carry `clients`, limiting it to those clients: pass `client` to
# get that client's servers, or null for every managed server (used to retire
# names a client no longer gets). `browsers` adds the browser DevTools servers,
# which need the managed browsers (services.browserPolicies) installed, and
# `resolve` (the davinci-resolve-studio package, ./resolve-package.nix) adds
# Resolve's own server, and `blender` (the blender-mcp package,
# ./blender-mcp-package.nix) Blender Lab's. `all` lists every optional entry by
# name only, without dereferencing `resolve` or `blender`, so retired-name lists
# stay complete on every host.
#
# `optional = true` marks a server that is not registered globally: every
# client starts with the core ones (code-review-graph, context7, graphify) and
# loads an optional one only in a project that needs it, chosen when the agent
# starts (mcp-project.py, mcp-project.nix; docs/SHARED-MCP.md).
#
# An entry's `tools` declares per-tool approval: `allow` runs without asking,
# `ask` always asks, anything else falls to the client's default (asking, in
# Codex, agy and Claude Code; OpenCode allows it). Each client writes these in
# its own form: Claude Code's permissions (claude.nix), Codex's
# default_tools_approval_mode and tools.<name>.approval_mode (mcp-sync.py),
# agy's mcp(server/tool) rules (antigravity.nix) and OpenCode's ask rules
# (opencode.nix). Use exact tool names: agy has no globs inside a tool name.
#
# `home` is the user's home directory (config.home.homeDirectory). An entry's
# `env` holds non-secret variables that registration writes into each client's
# entry; the launcher receives the same values as arguments, so what a client
# shows is what the server gets. Secrets never go here.
{ pkgs, lib, home, client ? null, browsers ? false, resolve ? null, blender ? null, all ? false }:
let
  uv = pkgs.callPackage ../../pkgs/uv-manylinux.nix { };
  # The same derivations modules/software/development.nix puts on PATH, so the
  # CLI and the MCP server are always one version.
  code-review-graph = pkgs.callPackage ../../pkgs/code-review-graph.nix { };
  graphify = pkgs.callPackage ../../pkgs/graphify { };
  launch = pkgs.writeShellScript "ai-mcp-launch" ''
    if [ -r /run/agenix/claude-secrets ]; then
      set -a
      . /run/agenix/claude-secrets
      set +a
    fi
    export LD_LIBRARY_PATH=${lib.makeLibraryPath [ pkgs.portaudio pkgs.libsndfile ]}:"''${LD_LIBRARY_PATH:-}"
    exec ${pkgs.python3}/bin/python ${./mcp-launch.py} "$@"
  '';

  # Claude Code uses these rather than Claude-in-Chrome (denied in its settings).
  browserClients = [ "claude" "codex" "antigravity" ];

  # Drop entries limited to other clients, then the `clients` marker itself.
  forClient = servers: lib.mapAttrs (_: server: removeAttrs server [ "clients" ])
    (lib.filterAttrs (_: server: client == null || !(server ? clients) || lib.elem client server.clients) servers);
in forClient ({
  mcp-mermaid = {
    command = [ (toString launch) "mermaid" "${pkgs.nodejs_26}/bin/node" "${pkgs.playwright-driver.browsers}" ];
    optional = true;
  };
  context7.command = [ (toString launch) "context7" "${pkgs.nodejs_26}/bin/npx" ];
  # The file root is the home directory, so a project anywhere under it (such
  # as syntek-media's `media.py check --setup`, which reads it from
  # ~/.claude.json) is inside it.
  elevenlabs = {
    command = [ (toString launch) "elevenlabs" "${uv}/bin/uvx" "${pkgs.python3}/bin/python3" home ];
    env.ELEVENLABS_MCP_BASE_PATH = home;
    optional = true;
  };
  # Scrapling's own server (scrapling[ai]); syntek-media and syntek-author use the
  # same name at project scope, so the two entries are one server. Its Playwright
  # pin is the bundle's (pkgs/uv-manylinux.nix), never a second literal.
  scrapling = {
    command = [ (toString launch) "scrapling" "${uv}/bin/uvx" "${pkgs.python3}/bin/python3" pkgs.python3Packages.playwright.version ];
    optional = true;
  };
  # Microsoft's Playwright MCP from nixpkgs (no npx), which drives the same
  # browser bundle Scrapling and Mermaid use; its own Chromium, not the
  # managed browsers, so every client gets it.
  playwright = {
    command = [ (toString launch) "playwright" "${pkgs.playwright-mcp}/bin/playwright-mcp" ];
    optional = true;
  };
  # Code graphs. Neither is pinned to a repository: each follows the directory
  # the client starts in (code-review-graph its git root, graphify the directory
  # itself), and every tool also takes the project as an argument. Neither
  # builds a graph until asked. syntek-base and others register
  # `code-review-graph` at project scope under the same name, so the two
  # entries are one server.
  code-review-graph.command = [ (toString launch) "code-review-graph" "${code-review-graph}/bin/code-review-graph" ];
  graphify.command = [ (toString launch) "graphify" "${graphify}/bin/graphify-mcp" ];
} // lib.optionalAttrs (all || browsers) {
  # Browsers by their system profile path, so this adds no second copy of them.
  brave-devtools = {
    command = [ (toString launch) "brave" "${pkgs.nodejs_26}/bin/npx" "/run/current-system/sw/bin/brave" ];
    clients = browserClients;
    optional = true;
  };
  firefox-developer = {
    command = [ (toString launch) "firefox" "${pkgs.firefox-devtools-mcp}/bin/firefox-devtools-mcp" "/run/current-system/sw/bin/firefox-devedition" ];
    clients = browserClients;
    optional = true;
  };
} // lib.optionalAttrs (all || resolve != null) {
  # Built into Resolve Studio 21.1+ and pinned by nixpkgs, so no updater. Run
  # through the FHS wrapper, whose libraries it needs. Claude Code only until
  # Codex and agy per-tool approval is managed (settings-base.json gates it).
  davinci-resolve = {
    command = [ (toString launch) "resolve" "${resolve}/bin/davinci-resolve-studio" "${resolve.davinci}/bin/ResolveMCP" ];
    clients = [ "claude" ];
    optional = true;
  };
} // lib.optionalAttrs (all || blender != null) {
  # Blender Lab's server (pkgs/blender-mcp.nix), talking to the MCP add-on that
  # ./blender.nix enables in Blender (localhost:9876). Its *_for_cli tools run
  # their own `blender --background` instead, so they work with Blender closed.
  # Every client: each one's per-tool approval is managed from `tools`.
  blender = {
    command = [ (toString launch) "blender" "${blender}/bin/blender-mcp" ];
    optional = true;
    tools = {
      # Arbitrary Python inside Blender (full access to files and network), and
      # renders written to a path the model picks.
      # The two object jumps can also un-hide and select objects to reach
      # them, which edits the scene (upstream marks them destructive).
      ask = [
        "execute_blender_code"
        "execute_blender_code_for_cli"
        "jump_to_view3d_object_by_name"
        "jump_to_view3d_object_data_by_name"
        "render_thumbnail_to_path"
        "render_viewport_to_path"
      ];
      # Inspection: summaries of the open file, Blender's bundled docs,
      # screenshots, and switching workspace tabs (jump_to_tab_by_space_type may
      # add a workspace to do so; UI only). The *_for_cli
      # summaries open the file in background Blender; with unsaved changes open
      # in the GUI they save a numbered copy beside it (name_mcp_0001.blend) and
      # delete it afterwards.
      allow = [
        "get_blendfile_summary_datablocks"
        "get_blendfile_summary_datablocks_for_cli"
        "get_blendfile_summary_missing_files"
        "get_blendfile_summary_missing_files_for_cli"
        "get_blendfile_summary_of_linked_libraries"
        "get_blendfile_summary_of_linked_libraries_for_cli"
        "get_blendfile_summary_path_info"
        "get_blendfile_summary_path_info_for_cli"
        "get_blendfile_summary_usage_guess"
        "get_blendfile_summary_usage_guess_for_cli"
        "get_object_detail_summary"
        "get_objects_summary"
        "get_python_api_docs"
        "get_screenshot_of_area_as_image"
        "get_screenshot_of_window_as_image"
        "get_screenshot_of_window_as_json"
        "jump_to_tab_by_name"
        "jump_to_tab_by_space_type"
        "search_api_docs"
        "search_manual_docs"
      ];
    };
  };
})
