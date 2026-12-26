{ config, pkgs, lib, osConfig ? { }, ... }:

# Per-project opt-in MCP servers (mcp-project.py; docs/SHARED-MCP.md).
#
# Every agent registers only the core servers globally (mcp-activation.nix).
# The `claude`, `codex`, `agy` and `opencode` commands are wrappers: before
# the agent starts, they pick the optional servers the git repository needs
# (detection, its .mcp.json, ~/.config/ai-mcp/projects.toml) and write that
# agent's project-local configuration, then exec the real binary. A failure
# only warns; the agent still starts with the core servers. Neovim's agent
# terminals and anything else that starts them by name go through the same
# wrappers. `just mcp-project` shows (or applies) a repository's selection.

let
  home = config.home.homeDirectory;
  browsers = osConfig.services.browserPolicies.enable or false;
  resolve = import ./resolve-package.nix { inherit lib osConfig; };
  blender = import ./blender-mcp-package.nix { inherit lib osConfig; };

  # The same per-client inventories the global registration uses.
  inventoryFor = client: args: import ./mcp-servers.nix ({ inherit pkgs lib home client; } // args);
  optionalOf = lib.filterAttrs (_: server: server.optional or false);
  claudeAll = inventoryFor "claude" { inherit browsers resolve blender; };
  claudeServers = optionalOf claudeAll;
  codexServers = optionalOf (inventoryFor "codex" { inherit browsers blender; });
  agyServers = optionalOf (inventoryFor "antigravity" { inherit browsers blender; });
  opencodeServers = optionalOf (inventoryFor "opencode" { inherit blender; });

  # Each client's entry shape, as mcp-sync.py and opencode.nix write them.
  stdio = server: {
    command = builtins.head server.command;
    args = builtins.tail server.command;
  } // lib.optionalAttrs (server ? env) { inherit (server) env; };

  inventory = pkgs.writeText "ai-mcp-inventory.json" (builtins.toJSON {
    optional = lib.unique (builtins.attrNames (claudeServers // codexServers // agyServers // opencodeServers));
    # Their managed copies (mcp-sync.py's context7 override) are never removed here.
    core = builtins.attrNames (removeAttrs claudeAll (builtins.attrNames claudeServers));
    clients = {
      claude = lib.mapAttrs (_: server: { type = "stdio"; } // stdio server) claudeServers;
      # Defined in full in the project profile, not only switched on: Codex
      # refuses a profile enabling a server its base config lacks.
      codex = lib.mapAttrs (_: server: stdio server // { startup_timeout_sec = 120; }) codexServers;
      antigravity = lib.mapAttrs (_: stdio) agyServers;
      opencode = lib.mapAttrs (_: server: {
        type = "local";
        inherit (server) command;
        timeout = 120000;
        disabled = false;
      } // lib.optionalAttrs (server ? env) { environment = server.env; }) opencodeServers;
    };
  });

  python = pkgs.python3;
  script = ./mcp-project.py;
  wrap = name: client: real: pkgs.writeShellScriptBin name ''
    exec ${python}/bin/python3 -I ${script} run ${client} ${inventory} ${real} "$@"
  '';
in
{
  home.packages = [
    # Ahead of pkgs.claude-code (claude.nix), which still provides the rest.
    (lib.hiPrio (wrap "claude" "claude" "${pkgs.claude-code}/bin/claude"))
    # codex, agy and opencode are system packages (development.nix).
    (wrap "codex" "codex" "/run/current-system/sw/bin/codex")
    (wrap "agy" "antigravity" "/run/current-system/sw/bin/agy")
    (wrap "opencode" "opencode" "/run/current-system/sw/bin/opencode")
    (pkgs.writeShellScriptBin "ai-mcp-project" ''
      exec ${python}/bin/python3 -I ${script} "''${1:-show}" ${inventory} "''${@:2}"
    '')
  ];
}
