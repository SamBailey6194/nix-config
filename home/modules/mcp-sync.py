"""Merge shared MCP inventory, preserving other settings and disabled flags."""
import json
import os
from pathlib import Path
import stat
import sys
import tempfile
import tomllib
import tomli_w

AGENIX_SECRETS = Path("/run/agenix/claude-secrets")
# Supplied by the launcher; inline copies in a managed server entry are removed.
CREDENTIALS = {"CONTEXT7_API_KEY", "ELEVENLABS_API_KEY"}
# Keys belonging to one transport, dropped when a managed entry uses the other.
HTTP_KEYS = ("url", "serverUrl", "httpUrl", "headers", "http_headers", "env_http_headers",
             "bearer_token_env_var", "bearer_token")
STDIO_KEYS = ("command", "args", "env", "env_vars", "cwd")
# Claude Code ranks a repository's .mcp.json (project scope) above the user
# entries written here, so a project declaring one of these names replaces the
# managed server for every session opened in it. syntek-base's context7 passes
# "${CONTEXT7_API_KEY}", which nothing sets in Claude's environment (the
# launcher reads the key from agenix itself): the server got the literal
# placeholder, and context7-mcp 4.7.1 then runs without a key, at the anonymous
# rate limit (the API itself answers 401 to the placeholder). Local scope (projects.<root>.mcpServers in
# ~/.claude.json) outranks project scope, so the managed entry is copied there
# for every project Claude has opened whose .mcp.json declares the name.
PROJECT_OVERRIDES = {"context7"}
LAUNCHER = "-ai-mcp-launch"


def write(path, data, mode=None):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".mcp-")
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(data)
        os.chmod(tmp, mode if mode is not None else 0o600)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def capture_credentials(home):
    # With the agenix secret in place there is no need for a plaintext copy.
    if os.access(AGENIX_SECRETS, os.R_OK):
        return
    destination = home / ".config/ai-mcp/credentials.json"
    if destination.is_symlink():
        raise ValueError("credential file is a symlink")
    keys = json.loads(destination.read_text()) if destination.exists() else {}
    # Read the preserved Ubuntu home before replacing its Claude commands.
    for source in [home / ".claude.json", Path("/mnt/ubuntu-home/sam-dev/.claude.json")]:
        try:
            servers = json.loads(source.read_text()).get("mcpServers", {})
        except (OSError, ValueError):
            continue
        context = servers.get("context7", {})
        args = context.get("args", [])
        if "--api-key" in args and args.index("--api-key") + 1 < len(args):
            keys.setdefault("CONTEXT7_API_KEY", args[args.index("--api-key") + 1])
        key = context.get("headers", {}).get("CONTEXT7_API_KEY")
        if key:
            keys.setdefault("CONTEXT7_API_KEY", key)
        # The base path is declared in the inventory, so only the key is kept.
        value = servers.get("elevenlabs", {}).get("env", {}).get("ELEVENLABS_API_KEY")
        if value:
            keys.setdefault("ELEVENLABS_API_KEY", value)
    if keys:
        write(destination, json.dumps(keys, indent=2) + "\n", 0o600)


def set_env(entry, declared):
    """Remove inline keys the launcher supplies and set the declared variables.

    Inline credentials go from env values and Codex env_vars names, and so do
    forwarded names of declared variables, which would compete with the value
    written here. The entry's other variables are kept.
    """
    env = entry.get("env")
    if not isinstance(env, dict):
        env = {}
    for key in CREDENTIALS:
        env.pop(key, None)
    env.update(declared)
    if env:
        entry["env"] = env
    else:
        entry.pop("env", None)
    names = entry.get("env_vars")
    if isinstance(names, list):
        # Codex accepts plain names or { name, source } tables.
        names[:] = [var for var in names
                    if (var.get("name") if isinstance(var, dict) else var) not in CREDENTIALS | set(declared)]
        if not names:
            entry.pop("env_vars")


def set_codex_tools(entry, tools):
    """Write an entry's declared per-tool approval in Codex's form.

    Every tool of the server asks by default (default_tools_approval_mode =
    "prompt"), the declared `allow` tools are approved and the `ask` tools set
    to prompt explicitly. Any other tool loses its approval_mode, so a tool
    dropped from `allow` asks again rather than keeping an earlier approval.
    Other keys of a tool's table (output_token_limit) are kept. Codex skips
    these prompts entirely under approval_policy = "never" with full access
    (--yolo).
    """
    entry["default_tools_approval_mode"] = "prompt"
    table = entry.get("tools")
    if not isinstance(table, dict):
        table = {}
    for settings in table.values():
        if isinstance(settings, dict):
            settings.pop("approval_mode", None)
    for name in [name for name, settings in table.items() if settings == {}]:
        del table[name]
    for names, mode in ((tools.get("allow", []), "approve"), (tools.get("ask", []), "prompt")):
        for name in names:
            settings = table.get(name)
            if not isinstance(settings, dict):
                settings = {}
            settings["approval_mode"] = mode
            table[name] = settings
    entry["tools"] = table


def is_managed_copy(entry, name):
    """True for a local entry this script wrote: the launcher, started as `name`."""
    return (isinstance(entry, dict) and str(entry.get("command", "")).endswith(LAUNCHER)
            and entry.get("args", [None])[:1] == [name])


def override_projects(config, servers, names):
    """Copy managed `names` to local scope wherever a project's .mcp.json declares them.

    A copy is removed again once its project stops declaring the name, or the
    name stops being managed. Entries the user wrote at local scope are never
    replaced, and a project whose .mcp.json cannot be read keeps what it has.
    """
    projects = config.get("projects")
    if not isinstance(projects, dict):
        return
    for root, settings in projects.items():
        if not isinstance(settings, dict):
            continue
        try:
            declared = json.loads((Path(root) / ".mcp.json").read_text()).get("mcpServers", {})
        except FileNotFoundError:
            declared = {}
        except (OSError, ValueError, AttributeError):
            continue
        if not isinstance(declared, dict):
            continue
        local = settings.get("mcpServers")
        if local is not None and not isinstance(local, dict):
            continue
        local = local or {}
        for name in list(local):
            if is_managed_copy(local[name], name) and (name not in names or name not in declared):
                del local[name]
        for name in names:
            if name in declared and name in servers and (name not in local or is_managed_copy(local[name], name)):
                local[name] = json.loads(json.dumps(servers[name]))
        if local or "mcpServers" in settings:
            settings["mcpServers"] = local


def sync(client, path, inventory, retired=()):
    """Register `inventory`, and remove `retired`: managed names this client no longer gets."""
    if path.is_symlink():
        raise ValueError("configuration is a symlink")
    old = path.read_text() if path.exists() else ""
    config = (tomllib.loads(old) if client == "codex" else json.loads(old)) if old.strip() else {}
    if not isinstance(config, dict):
        raise ValueError("configuration is not an object")
    before = json.dumps(config, sort_keys=True)
    servers = config.setdefault("mcp_servers" if client == "codex" else "mcpServers", {})
    for name, server in inventory.items():
        entry = servers.setdefault(name, {})
        if not isinstance(entry, dict):
            raise ValueError("server entry is not an object")
        if "command" in server:
            for key in HTTP_KEYS + ("type",):
                entry.pop(key, None)
            entry["command"], entry["args"] = server["command"][0], server["command"][1:]
            # Claude and Antigravity take an env object, Codex an env table.
            set_env(entry, server.get("env", {}))
            if client == "codex":
                entry.setdefault("startup_timeout_sec", 120)
                # Optional servers are defined but off; a project's profile
                # (mcp-project.py) switches them on. Core servers are left as
                # the user set them.
                if server.get("optional"):
                    entry["enabled"] = False
                if server.get("tools"):
                    set_codex_tools(entry, server["tools"])
            if client == "claude":
                entry["type"] = "stdio"
        else:
            for key in STDIO_KEYS:
                entry.pop(key, None)
            entry["url"] = server["url"]
            if client == "antigravity":
                # Older Antigravity/Gemini keys would shadow the managed URL.
                entry.pop("serverUrl", None)
                entry.pop("httpUrl", None)
                # agy signs in to these servers with its own MCP OAuth; a pasted
                # bearer token (Ubuntu's was another client's) only goes stale.
                headers = entry.get("headers")
                if isinstance(headers, dict):
                    headers.pop("Authorization", None)
                    if not headers:
                        entry.pop("headers")
            if client == "claude":
                entry["type"] = "http"
    for name in retired:
        servers.pop(name, None)
    if client == "claude":
        override_projects(config, servers, PROJECT_OVERRIDES & inventory.keys())
    # These files can hold credentials: never wider than owner read/write,
    # whether or not this run changes them.
    if path.exists() and stat.S_IMODE(path.stat().st_mode) & 0o177:
        os.chmod(path, stat.S_IMODE(path.stat().st_mode) & 0o600)
    if json.dumps(config, sort_keys=True) != before:
        mode = stat.S_IMODE(path.stat().st_mode) if path.exists() else 0o600
        data = tomli_w.dumps(config) if client == "codex" else json.dumps(config, indent=2) + "\n"
        write(path, data, mode)


def describe(error):
    """A one-line reason for a failure that never quotes file contents.

    The configurations and the credential file can hold secrets, so parser
    errors give only their position, an OSError its reason and path, and other
    errors (raised here with fixed messages, or a TypeError naming types) their
    message.
    """
    name = type(error).__name__
    if isinstance(error, json.JSONDecodeError):
        return f"{name}: {error.msg} at line {error.lineno} column {error.colno}"
    if isinstance(error, tomllib.TOMLDecodeError):
        line = getattr(error, "lineno", None)
        return f"{name}: invalid TOML" + (f" at line {line} column {error.colno}" if line else "")
    if isinstance(error, OSError):
        reason = error.strerror or "error"
        return f"{name}: {reason}" + (f" ({error.filename})" if error.filename else "")
    if isinstance(error, UnicodeDecodeError):
        return f"{name}: not valid {error.encoding} at byte {error.start}"
    return f"{name}: {error}"


def main():
    client, inventory_file, *retired_file = sys.argv[1:]
    home = Path.home()
    paths = {
        "claude": Path(os.environ.get("CLAUDE_CONFIG_DIR") or home) / ".claude.json",
        "codex": Path(os.environ.get("CODEX_HOME") or home / ".codex") / "config.toml",
        "antigravity": home / ".gemini/config/mcp_config.json",
    }
    try:
        capture_credentials(home)
        retired = json.loads(Path(retired_file[0]).read_text()) if retired_file else []
        sync(client, paths[client], json.loads(Path(inventory_file).read_text()), retired)
    except (OSError, ValueError, TypeError) as error:
        print(f"warning: shared MCP servers not registered for {client}: {describe(error)}; "
              f"its configuration was left unchanged", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
