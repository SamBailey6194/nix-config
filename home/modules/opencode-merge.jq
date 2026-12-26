(if length == 0 then {}
 elif length == 1 and (.[0] | type) == "object" then .[0]
 else error("not a single JSON object") end)
| (if has("$schema") then . else {"$schema": $d.schema} + . end)
| (if has("permissions") or has("permission") then .
   else .permissions = $d.permissions end)
# Managed MCP tool rules (only `ask` ones are declared). Earlier copies, and
# those of servers this host does not get, go: exact { action, resource "*",
# effect "ask" } rules for a managed action. The declared ones are appended so
# they come last (last match wins), except where the user denies that action
# themselves, as a later ask would weaken it. The user's own allow and deny
# rules for these tools stay where they are.
# A v1 `permission` object gets the same as keys ("ask"), never replacing a
# "deny"; a `permissions` that is not a list, or a `permission` that is not an
# object when there is no list, is an error (the file is left alone).
| ($d.managedActions // []) as $managed
| ($d.toolPermissions // []) as $declared
| (if (.permissions | type) == "array" then
     [.permissions[] | select(type == "object" and .effect == "deny") | .action] as $denied
     | .permissions = [.permissions[] | select(
           (type == "object" and .effect == "ask" and .resource == "*"
            and (.action as $a | $managed | index([$a])) != null) | not)]
         + [$declared[] | select(.action as $a | $denied | index([$a]) | not)]
   elif has("permissions") then error("permissions is not a list")
   elif (.permission | type) == "object" then
     reduce $managed[] as $a (.;
       if .permission[$a] == "ask" then del(.permission[$a]) else . end)
     | reduce $declared[] as $r (.;
         if .permission[$r.action] == "deny" then . else .permission[$r.action] = "ask" end)
   elif has("permission") then error("permission is not an object")
   else . end)
# Security baseline ($d.securityPermissions): asks for shell, web and external
# directories, put first when no identical rule exists, so later user rules
# (last match wins) can still make exceptions. v1 keys only where unset; v1
# names the shell action "bash".
# $d.localPermissions (only on a host with the single-slot local provider):
# a subagent deny, merged the same way; v1 names that action "task".
| (($d.securityPermissions // []) + ($d.localPermissions // [])) as $security
| (if (.permissions | type) == "array" then
     .permissions as $have
     | .permissions = [$security[] | select(. as $r | $have | index([$r]) | not)] + $have
   elif (.permission | type) == "object" then
     reduce $security[] as $r (.;
       ({"shell": "bash", "subagent": "task"}[$r.action] // $r.action) as $k
       | if .permission | has($k) then . else .permission[$k] = $r.effect end)
   else . end)
# A missing `lsp` gets the defaults; an object gains only the servers it lacks
# (its own entries, including `disabled`, win); true/false is left alone.
| (if $d.lsp == null then .
   elif has("lsp") | not then .lsp = $d.lsp
   elif (.lsp | type) == "object" then .lsp = $d.lsp + .lsp
   else . end)
| reduce ($d.servers | to_entries[]) as $s (.;
    (if .mcp.servers[$s.key]? != null then ["mcp", "servers", $s.key]
     elif .mcp[$s.key]? != null then ["mcp", $s.key]
     else ["mcp", "servers", $s.key] end) as $sp
    | (getpath($sp) // {}) as $old
    # Inline API keys are dropped (the shared launcher supplies them); declared
    # variables are set over the entry's own, which are otherwise kept.
    | ($old | del(.command, .args, .url, .type)
       | if (.environment | type) == "object"
         then del(.environment.CONTEXT7_API_KEY, .environment.ELEVENLABS_API_KEY) else . end) as $kept
    # `disabled` (optional servers) only where the entry has none of its own.
    | setpath($sp; $kept + ($s.value | if $kept | has("disabled") then del(.disabled) else . end)
        + (if ($kept.environment | type) == "object"
           then {environment: ($kept.environment + ($s.value.environment // {}))} else {} end))
    | if getpath($sp + ["environment"]) == {} then delpaths([$sp + ["environment"]]) else . end)
| reduce ($d.remove // [])[] as $n (.;
    (if (.mcp.servers? | type) == "object" then del(.mcp.servers[$n]) else . end)
    | (if (.mcp? | type) == "object" then del(.mcp[$n]) else . end))
| if $d.provider == null then . else
    (if .providers[$d.provider.id]? != null then ["providers", $d.provider.id]
     elif .provider[$d.provider.id]? != null then ["provider", $d.provider.id]
     else ["providers", $d.provider.id] end) as $p
    | (if getpath($p) == null then setpath($p; $d.provider.value) else . end)
    # Settings the entry lacks (headerTimeout, chunkTimeout, ...) are filled
    # in; its own values, baseURL included, win. Only a v2 entry, or one that
    # already has a settings object, gains them: a v1 entry's own shape is
    # not second-guessed, and a settings that is not an object is left alone.
    | (getpath($p + ["settings"]) as $own
       | if ($own | type) == "object" or ($own == null and $p[0] == "providers")
         then setpath($p + ["settings"]; ($d.provider.value.settings // {}) + ($own // {}))
         else . end)
    | reduce ($d.provider.value.models | to_entries[]) as $m (.;
        ($p + ["models", $m.key]) as $mp
        | getpath($mp) as $old
        | if $old == null then setpath($mp; $m.value)
          elif $m.key == "qwen3.6-35b-a3b"
            and $old.modelID? == "unsloth/Qwen3.6-35B-A3B-GGUF:UD-IQ4_XS"
            and $old.limit.context? == 32768
          then setpath($mp; ($old | .modelID = $m.value.modelID
                                | .limit.context = $m.value.limit.context))
          else . end)
    | if has("model") then . else .model = $d.provider.model end
  end
