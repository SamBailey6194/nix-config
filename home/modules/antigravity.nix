{ config, pkgs, lib, osConfig ? { }, ... }:

# Antigravity CLI (agy): shared MCP servers in ~/.gemini/config/mcp_config.json
# (mcp-activation.nix), and declared settings merged into
# ~/.gemini/antigravity-cli/settings.json.
#
# agy rewrites settings.json itself (its settings screen, and "always allow"
# answers to permission prompts), so it is merged into on activation, like
# opencode.nix, rather than linked read-only into /nix/store. Each activation
# sets colorScheme, removes the retired entries below from permissions.allow
# and permissions.ask (exact matches only) and adds the declared ones that are
# missing. Every other key (trustedWorkspaces, the deny list, the user's own
# allow and ask entries) stays. A symlink, or a file that is not one JSON
# object with a permissions object and allow and ask lists, is left alone with
# a warning.
#
# PERMISSIONS (https://antigravity.google/docs/permissions?tab=cli)
#
# `command(prefix)` matches by whole words from the start of the command, and
# precedence is deny > ask > allow. A `command(gh)` in ask would therefore
# override every gh allow entry, so none is added: agy already asks for gh
# writes. The CLI's sandbox is off by default and its default toolPermission
# is "request-review", so any command no allow rule covers asks first. (With
# the sandbox on, unlisted commands run inside it without network access and
# ask before running outside it.) This merge does not pin toolPermission:
# setting it to "always-proceed" would let gh writes run without asking.
#
# Only read-only gh subcommands are allowed. Not `gh api` (it can POST), and
# not `gh auth status`, whose --show-token prints the token into the session.

let
  allow = [ "command(git status)" "command(grep)" ] ++ map (c: "command(gh ${c})") [
    "pr view" "pr list" "pr status" "pr diff" "pr checks"
    "issue view" "issue list" "issue status"
    "repo view" "repo list"
    "run view" "run list"
    "release view" "release list"
    "search"
  ];

  # Per-tool rules for shared servers that declare `tools` (mcp-servers.nix):
  # mcp(server/tool), exact names (agy has no glob inside a tool name). The ask
  # entries matter even though unlisted MCP tools ask anyway: they still ask
  # under toolPermission "always-proceed", which only ask and deny rules survive.
  # Rules of a server this host does not get are removed.
  blender = import ./blender-mcp-package.nix { inherit lib osConfig; };
  servers = import ./mcp-servers.nix { inherit pkgs lib; home = config.home.homeDirectory; client = "antigravity"; inherit blender; };
  everyServer = import ./mcp-servers.nix { inherit pkgs lib; home = config.home.homeDirectory; all = true; };
  rules = kind: inventory: lib.concatLists (lib.mapAttrsToList
    (name: server: map (tool: "mcp(${name}/${tool})") (server.tools.${kind} or [ ])) inventory);
  absent = removeAttrs everyServer (builtins.attrNames servers);

  defaults = {
    colorScheme = "solarized dark";
    allow = allow ++ rules "allow" servers;
    ask = rules "ask" servers;
    # The broad allow entry earlier set by hand (every gh command, writes too),
    # and the tool rules of servers this host does not get.
    remove = [ "command(gh)" ] ++ rules "allow" absent ++ rules "ask" absent;
  };
in
{
  home.activation.antigravityMcpServers = import ./mcp-activation.nix {
    inherit pkgs lib;
    home = config.home.homeDirectory;
    client = "antigravity";
    browsers = osConfig.services.browserPolicies.enable or false;
    inherit blender;
  };

  home.activation.antigravitySettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.jq ]}:$PATH \
      ${pkgs.bash}/bin/bash ${./antigravity-settings.sh} \
      "$HOME/.gemini/antigravity-cli/settings.json" \
      ${lib.escapeShellArg (builtins.toJSON defaults)} ${./antigravity-merge.jq} \
      || echo "warning: antigravity: settings merge exited $?" >&2
  '';
}
