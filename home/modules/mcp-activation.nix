# Called by each client module, keeping registration and credentials identical.
#
# Global registration holds the core servers only: optional ones
# (mcp-servers.nix `optional = true`) load per project (mcp-project.py).
# Claude Code and Antigravity have no per-project switch for a global entry,
# so their global files get core servers only and optional ones are removed.
# Codex keeps every entry, optional ones with `enabled = false` (mcp-sync.py),
# for its per-project profile to switch on.
{ pkgs, lib, home, client, browsers ? false, resolve ? null, blender ? null }:
let
  inventory = import ./mcp-servers.nix { inherit pkgs lib home client browsers resolve blender; };
  global = if client == "codex" then inventory else lib.filterAttrs (_: server: !(server.optional or false)) inventory;
  # Managed names this client does not get globally (optional servers outside
  # Codex, client-limited ones), and names dropped from the inventory: removed,
  # so an entry an earlier generation registered goes away.
  managed = builtins.attrNames (import ./mcp-servers.nix { inherit pkgs lib home; all = true; });
  retired = lib.unique (lib.subtractLists (builtins.attrNames global) managed ++ import ./mcp-removed.nix);
  file = pkgs.writeText "shared-mcp-servers.json" (builtins.toJSON global);
  retiredFile = pkgs.writeText "retired-mcp-servers.json" (builtins.toJSON retired);
  python = pkgs.python3.withPackages (p: [ p.tomli-w ]);
in
# Best-effort: a failure never stops activation (it runs under set -e), but
# mcp-sync.py says why on stderr and this line names the client, so it shows
# in the rebuild output instead of passing silently.
lib.hm.dag.entryAfter [ "writeBoundary" ] ''
  ${python}/bin/python ${./mcp-sync.py} ${lib.escapeShellArg client} ${file} ${retiredFile} \
    || echo ${lib.escapeShellArg "warning: ${client}: shared MCP server registration failed"}" (exit $?); fix the cause above and rebuild" >&2
''
