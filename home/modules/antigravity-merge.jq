# Merge the declared Antigravity CLI settings into its settings.json.
# Input (jq -s): every JSON document in the file, so none for a missing or
# blank file, which starts from {}. Anything but a single object is an error,
# and so is a `permissions` that is not an object or an `allow` that is not a
# list (or `ask`). $d: { colorScheme, allow, ask, remove } from antigravity.nix.
(if length == 0 then {}
 elif length == 1 and (.[0] | type) == "object" then .[0]
 else error("not a single JSON object") end)
| .colorScheme = $d.colorScheme
| (.permissions // {}) as $p
| if ($p | type) != "object" then error("permissions is not an object") else . end
| ($p.allow // []) as $allow
| if ($allow | type) != "array" then error("permissions.allow is not a list") else . end
| ($p.ask // []) as $ask
| if ($ask | type) != "array" then error("permissions.ask is not a list") else . end
# Retired entries go (exact matches only); the user's own entries stay, in
# their order, and declared entries that are missing are appended. A file
# without an ask list gains one only when there are entries to declare.
| def merged($list; $declared):
    [$list[] | . as $rule | select($d.remove | any(.[]; . == $rule) | not)] as $kept
    | $kept + [$declared[] | . as $rule | select($kept | any(.[]; . == $rule) | not)];
  merged($ask; $d.ask // []) as $asks
| .permissions = $p + {allow: merged($allow; $d.allow)}
| if $asks == [] and ($p | has("ask") | not) then . else .permissions.ask = $asks end
