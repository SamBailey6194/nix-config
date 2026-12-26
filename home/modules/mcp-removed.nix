# MCP servers dropped from the inventory for good. Every client removes them
# from its global configuration on each activation (mcp-activation.nix,
# opencode.nix), since a name no longer in mcp-servers.nix would otherwise be
# left behind. Claude Code also rejects them when a repository's committed
# .mcp.json declares them (disabledMcpjsonServers, claude.nix).
#   perplexity-computer  needs a Perplexity account type this one is not
#   claude-design        Claude Design moved into claude.ai; standalone
#                        projects are unreachable from Claude Code
[ "perplexity-computer" "claude-design" ]
