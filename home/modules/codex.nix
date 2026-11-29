{ config, pkgs, lib, osConfig ? { }, ... }:
{
  home.activation.codexMcpServers = import ./mcp-activation.nix {
    inherit pkgs lib;
    home = config.home.homeDirectory;
    client = "codex";
    browsers = osConfig.services.browserPolicies.enable or false;
    # Gated per tool (mcp-sync.py set_codex_tools), unlike davinci-resolve.
    blender = import ./blender-mcp-package.nix { inherit lib osConfig; };
  };
}
