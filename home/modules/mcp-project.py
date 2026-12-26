"""Per-project opt-in MCP servers for Claude Code, Codex, Antigravity and OpenCode.

Every agent starts with the core servers registered globally (mcp-sync.py).
The optional servers (mcp-servers.nix `optional = true`) load only in a
project that needs them. This tool decides which, for the git repository the
agent starts in, and writes each agent's project-local configuration just
before the agent starts (the `claude`, `codex`, `agy` and `opencode` commands
are wrappers that run `run`):

  Claude Code  local scope: projects.<dir>.mcpServers in ~/.claude.json
  Codex        a profile, $CODEX_HOME/ai-mcp-<id>.config.toml, passed as -p
  Antigravity  <repo>/.agents/mcp_config.json
  OpenCode     <repo>/.opencode/opencode.json

Nothing is written into a repository's history: the two repository files are
added to .git/info/exclude, and a file git already tracks is never touched.
Entries this tool wrote are recognised by their command (the shared launcher,
started with the server's name), so the user's own entries are kept.

Selection, for the repository root:
  1. detection from its files (DETECTORS below);
  2. names its committed .mcp.json declares (the project already wants them);
  3. ~/.config/ai-mcp/projects.toml, outside every repository:

       [[project]]
       path = "~/Repos/syntek/syntek-media"   # or a glob: "~/Repos/syntek/*"
       add = ["elevenlabs"]
       remove = ["playwright"]
       detect = false                          # optional: skip 1 and 2

     Matching entries apply in file order.

Commands:
  run CLIENT INVENTORY BINARY [ARGS...]   select, write CLIENT's config, exec BINARY
  show INVENTORY [DIR]                    print the selection and why (writes nothing)
  apply INVENTORY [DIR]                   write every client's config for DIR

A failure never stops the agent from starting: `run` warns and starts it with
the core servers. AI_MCP_QUIET=1 silences the one-line summary.
"""
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib

LAUNCHER = "-ai-mcp-launch"
COMMENT = "# ai-mcp: per-project MCP servers, untracked (nix-config home/modules/mcp-project.py)"
MAX_FILES = 50_000
MAX_SCAN = 400          # text files read for content signals
MAX_BYTES = 256 * 1024  # per file read
WEB_FRAMEWORKS = ("react", "vue", "svelte", "next", "nuxt", "vite", "astro", "@angular/core",
                  "solid-js", "preact", "@remix-run/react", "gatsby", "@sveltejs/kit")
CLIENTS = ("claude", "codex", "antigravity", "opencode")
# Agent instruction files, and how each server is named in them.
AGENT_DOCS = ("claude.md", "agents.md", "gemini.md", "context.md")
MENTIONS = {
    "elevenlabs": r"\belevenlabs\b",
    "scrapling": r"\bscrapling\b",
    "blender": r"\bblender[ _-]?mcp\b|mcp__blender__",
    "playwright": r"\bplaywright[ _-]?mcp\b|mcp__playwright__",
    "mcp-mermaid": r"\bmcp-mermaid\b|mcp__mcp-mermaid__",
    "davinci-resolve": r"\bresolve[ _-]?mcp\b|mcp__davinci-resolve__",
    "brave-devtools": r"\bbrave-devtools\b|mcp__brave-devtools__",
    "firefox-developer": r"\bfirefox-developer\b|mcp__firefox-developer__",
}


def warn(message):
    print(f"ai-mcp: {message}", file=sys.stderr)


# ── repository facts ──────────────────────────────────────────────────────


def git(root, *arguments):
    return subprocess.run(["git", "-C", str(root), *arguments], capture_output=True, text=True)


def repo_root(directory):
    result = git(directory, "rev-parse", "--show-toplevel")
    return Path(result.stdout.strip()) if result.returncode == 0 and result.stdout.strip() else None


def list_files(root):
    """Repository-relative paths: tracked and untracked-but-not-ignored, capped."""
    result = subprocess.run(["git", "-C", str(root), "ls-files", "-z", "--cached", "--others",
                             "--exclude-standard"], capture_output=True)
    if result.returncode != 0:
        return []
    names = [name for name in result.stdout.decode("utf-8", "replace").split("\0") if name]
    return names[:MAX_FILES]


def read(root, name):
    try:
        with open(root / name, "rb") as stream:
            return stream.read(MAX_BYTES).decode("utf-8", "replace")
    except OSError:
        return ""


def dependencies(root, files):
    """Lower-cased text of the dependency manifests (package.json, Python requirements)."""
    manifests = [name for name in files if Path(name).name in ("package.json", "pyproject.toml", "Pipfile")
                 or re.fullmatch(r"requirements[\w.-]*\.(txt|in)", Path(name).name)]
    manifests = [name for name in manifests if "node_modules/" not in name][:50]
    return "\n".join(read(root, name).lower() for name in manifests)


def package_names(root, files):
    """Every dependency name declared in package.json files."""
    names = set()
    for name in files:
        if Path(name).name != "package.json" or "node_modules/" in name:
            continue
        try:
            data = json.loads(read(root, name) or "{}")
        except ValueError:
            continue
        for key in ("dependencies", "devDependencies", "peerDependencies"):
            if isinstance(data.get(key), dict):
                names.update(data[key])
    return names


def scan(root, files, suffixes, pattern):
    """First file (up to MAX_SCAN of the given types) whose text matches pattern."""
    regex = re.compile(pattern)
    candidates = [name for name in files if name.lower().endswith(suffixes)][:MAX_SCAN]
    return next((name for name in candidates if regex.search(read(root, name))), None)


def has_word(text, word):
    return re.search(r"(?<![\w-])" + re.escape(word) + r"(?![\w-])", text) is not None


def detect(root, files):
    """{server: reason} from the repository's own files."""
    found = {}
    lower = [name.lower() for name in files]
    deps = dependencies(root, files)
    packages = package_names(root, files)

    def first(predicate):
        return next((name for name, low in zip(files, lower) if predicate(low)), None)

    # Blender: .blend files, an extension manifest, or bpy in Python.
    hit = first(lambda n: n.endswith((".blend", "/blender_manifest.toml")) or n == "blender_manifest.toml")
    hit = hit or scan(root, files, (".py",), r"(?m)^\s*(import bpy|from bpy\b)")
    if hit:
        found["blender"] = hit
    # Playwright: its config, or the package in either ecosystem.
    hit = first(lambda n: re.search(r"(^|/)playwright\.config\.(ts|js|mjs|cjs|py)$", n) is not None)
    if hit or "@playwright/test" in packages or "playwright" in packages or has_word(deps, "playwright"):
        found["playwright"] = hit or "playwright dependency"
    # Mermaid: diagram files, or mermaid fences in Markdown.
    hit = first(lambda n: n.endswith((".mmd", ".mermaid")))
    hit = hit or scan(root, files, (".md", ".mdx"), r"(?m)^\s*```\s*mermaid\b")
    if hit:
        found["mcp-mermaid"] = hit
    # Scrapling and ElevenLabs: their packages.
    if has_word(deps, "scrapling"):
        found["scrapling"] = "scrapling dependency"
    if has_word(deps, "elevenlabs") or any(p.startswith("@elevenlabs/") or p == "elevenlabs" for p in packages):
        found["elevenlabs"] = "elevenlabs dependency"
    # DaVinci Resolve: project, timeline or bundle files, or its scripting API.
    hit = first(lambda n: n.endswith((".drp", ".drt", ".drx", ".dra")))
    hit = hit or scan(root, files, (".py", ".lua"),
                      r"(?m)^\s*(import|from)\s+(DaVinciResolveScript|fusionscript)\b")
    if hit:
        found["davinci-resolve"] = hit
    # Browser DevTools: a web front end.
    framework = next((p for p in WEB_FRAMEWORKS if p in packages), None)
    page = first(lambda n: n in ("index.html", "public/index.html", "src/index.html"))
    if framework or page:
        reason = f"{framework} front end" if framework else page
        found["brave-devtools"] = reason
        found["firefox-developer"] = reason
    # The project's agent instructions name the server.
    docs = [name for name, low in zip(files, lower)
            if Path(low).name in AGENT_DOCS and "node_modules/" not in low][:MAX_SCAN]
    text = "\n".join(read(root, name) for name in docs)
    for server, pattern in MENTIONS.items():
        if server not in found and re.search(pattern, text, re.IGNORECASE):
            found[server] = "named in the agent docs (" + ", ".join(sorted({Path(n).name for n in docs})) + ")"
    return found


def declared_in_mcp_json(root):
    try:
        servers = json.loads((root / ".mcp.json").read_text()).get("mcpServers", {})
    except (OSError, ValueError, AttributeError):
        return set()
    return set(servers) if isinstance(servers, dict) else set()


def declarations(root, path=None):
    """Matching [[project]] entries from ~/.config/ai-mcp/projects.toml, in order."""
    path = path or Path.home() / ".config/ai-mcp/projects.toml"
    try:
        projects = tomllib.loads(path.read_text()).get("project", [])
    except FileNotFoundError:
        return []
    except (OSError, ValueError) as error:
        warn(f"{path}: {error}; ignored")
        return []
    matches = []
    for entry in projects if isinstance(projects, list) else []:
        pattern = os.path.expanduser(str(entry.get("path", "")))
        if pattern and (fnmatch.fnmatchcase(str(root), pattern.rstrip("/"))):
            matches.append(entry)
    return matches


def select(root, optional, declaration_file=None):
    """({server: reason}, [warnings]) for the repository at root."""
    entries = declarations(root, declaration_file)
    chosen, notes = {}, []
    if all(entry.get("detect", True) for entry in entries):
        chosen.update(detect(root, list_files(root)))
        for name in declared_in_mcp_json(root) & set(optional):
            chosen.setdefault(name, ".mcp.json")
    for entry in entries:
        for name in entry.get("add", []):
            chosen[name] = "projects.toml"
        for name in entry.get("remove", []):
            chosen.pop(name, None)
    for name in [name for name in chosen if name not in optional]:
        notes.append(f"{name} is not an optional server on this host; ignored")
        del chosen[name]
    return chosen, notes


# ── writing each client's configuration ───────────────────────────────────


def write_atomic(path, text, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(text)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def managed(entry, name):
    """True for an entry this tool (or mcp-sync.py) wrote: the launcher, started as name."""
    if not isinstance(entry, dict):
        return False
    command = entry.get("command")
    if isinstance(command, list):  # OpenCode: one list
        return bool(command) and str(command[0]).endswith(LAUNCHER) and command[1:2] == [name]
    return str(command or "").endswith(LAUNCHER) and list(entry.get("args") or [None])[:1] == [name]


def merge_servers(servers, wanted, core):
    """Replace this tool's entries with `wanted`; keep the user's entries and core copies.

    A managed entry not wanted any more goes, including one for a server since
    dropped from the inventory. Core servers' managed copies (mcp-sync.py's
    context7 override in Claude's local scope) are left to their owner.
    """
    for name in list(servers):
        if managed(servers[name], name) and name not in wanted and name not in core:
            del servers[name]
    for name, entry in wanted.items():
        if name not in servers or managed(servers[name], name):
            servers[name] = entry
    return servers


def tracked(root, relative):
    return git(root, "ls-files", "--error-unmatch", relative).returncode == 0


def exclude(root, relative):
    """Add /relative to the repository's info/exclude (worktree-aware)."""
    result = git(root, "rev-parse", "--git-path", "info/exclude")
    if result.returncode != 0:
        return
    path = Path(result.stdout.strip())
    path = path if path.is_absolute() else root / path
    line = "/" + relative
    try:
        lines = path.read_text().splitlines() if path.exists() else []
    except OSError:
        return
    if line not in lines:
        path.parent.mkdir(parents=True, exist_ok=True)
        with open(path, "a") as stream:
            if lines and not path.read_text().endswith("\n"):
                stream.write("\n")
            # git takes no trailing comment on a pattern line: it goes above.
            if COMMENT not in lines:
                stream.write(COMMENT + "\n")
            stream.write(line + "\n")


def unexclude(root, relative):
    """Remove this tool's /relative line from info/exclude (the comment goes with the last one)."""
    result = git(root, "rev-parse", "--git-path", "info/exclude")
    if result.returncode != 0:
        return
    path = Path(result.stdout.strip())
    path = path if path.is_absolute() else root / path
    try:
        lines = path.read_text().splitlines()
    except OSError:
        return
    kept = [line for line in lines if line != "/" + relative]
    if not any(line.startswith("/.agents/") or line.startswith("/.opencode/") for line in kept):
        kept = [line for line in kept if line != COMMENT]
    if kept != lines:
        path.write_text("\n".join(kept) + ("\n" if kept else ""))


def owned(data, servers_path, base):
    """True when a file holds nothing but this tool's entries and `base` keys."""
    node = data
    for key in servers_path:
        node = node.get(key, {}) if isinstance(node, dict) else None
        if not isinstance(node, dict):
            return False
    if any(not managed(entry, name) for name, entry in node.items()):
        return False
    top = servers_path[0]
    if len(servers_path) > 1 and set(data.get(top, {})) - {servers_path[1]}:
        return False
    return set(data) <= set(base) | {top}


def repo_json(root, relative, servers_path, wanted, optional, base=None):
    """Merge wanted servers into a JSON file inside the repository, kept untracked.

    The file is created only when there is something to add, and removed again
    when nothing but this tool's entries (and `base`) was in it.
    """
    path = root / relative
    exists = path.exists() or path.is_symlink()
    if not wanted and not exists:
        return
    if tracked(root, relative):
        if wanted:
            warn(f"{relative} is tracked by git; not changed (add the servers there yourself)")
        return
    if path.is_symlink():
        warn(f"{relative} is a symlink; not changed")
        return
    try:
        text = path.read_text() if exists else ""
        data = json.loads(text) if text.strip() else {}
    except (OSError, ValueError) as error:
        warn(f"{relative}: {error}; not changed")
        return
    if not isinstance(data, dict):
        warn(f"{relative} is not a JSON object; not changed")
        return
    base = base or {}
    if exists and not owned(data, servers_path, base):
        # The user's own file: never edited or hidden from git.
        if wanted:
            warn(f"{relative} holds your own settings; not changed (add {', '.join(sorted(wanted))} there "
                 "yourself, or move it aside to let the wrapper manage it)")
        return
    before = json.dumps(data, sort_keys=True)
    nodes = [data]
    for key in servers_path:
        child = nodes[-1].setdefault(key, {})
        if not isinstance(child, dict):
            warn(f"{relative}: {'.'.join(servers_path)} is not an object; not changed")
            return
        nodes.append(child)
    merge_servers(nodes[-1], wanted, set())
    # Drop containers this left empty, innermost first.
    for parent, key in reversed(list(zip(nodes[:-1], servers_path))):
        if parent[key] == {}:
            del parent[key]
    if all(key in base for key in data):
        if exists:
            path.unlink(missing_ok=True)  # only this tool's entries were in it
            unexclude(root, relative)
        return
    for key, value in base.items():
        data.setdefault(key, value)
    if json.dumps(data, sort_keys=True) != before or not exists:
        write_atomic(path, json.dumps(data, indent=2) + "\n", 0o644)
    exclude(root, relative)


def canonical_root(root):
    """The main checkout for a linked worktree (Claude keys project state by it), else root."""
    result = git(root, "rev-parse", "--path-format=absolute", "--git-common-dir")
    common = Path(result.stdout.strip()) if result.returncode == 0 and result.stdout.strip() else None
    if common is not None and common.name == ".git" and common.parent.is_dir():
        return common.parent
    return root


def write_claude(directories, wanted, core, config_path=None, attempts=3):
    """Local scope (projects.<dir>.mcpServers in ~/.claude.json) for each directory.

    Claude Code rewrites this file all the time. The merge is redone if the
    file changed while it was being made, so a running session's write is not
    replaced with a stale copy (best effort: Claude's own lock is not taken).
    """
    path = config_path or Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home()) / ".claude.json"
    if path.is_symlink() or not path.exists():
        return
    for _ in range(attempts):
        stamp = (path.stat().st_mtime_ns, path.stat().st_size)
        text = path.read_text()
        result = merge_claude(text, directories, wanted, core, path)
        if result is None:
            return
        if (path.stat().st_mtime_ns, path.stat().st_size) == stamp:
            write_atomic(path, result, 0o600)
            return
    warn(f"{path} kept changing; Claude's per-project servers not updated this time")


def merge_claude(text, directories, wanted, core, path):
    """The new ~/.claude.json text, or None when nothing changes."""
    config = json.loads(text)
    if not isinstance(config, dict):
        raise ValueError(f"{path} is not a JSON object")
    before = json.dumps(config, sort_keys=True)
    projects = config.setdefault("projects", {})
    for directory in directories:
        settings = projects.get(str(directory))
        if settings is None:
            if not wanted:
                continue
            settings = projects[str(directory)] = {}
        if not isinstance(settings, dict) or not isinstance(settings.get("mcpServers", {}), dict):
            continue
        servers = merge_servers(dict(settings.get("mcpServers", {})), wanted, core)
        if servers or "mcpServers" in settings:
            settings["mcpServers"] = servers
    if json.dumps(config, sort_keys=True) == before:
        return None
    return json.dumps(config, indent=2) + "\n"


def toml_value(value):
    """A TOML value for strings, numbers, booleans and lists of strings (JSON escapes are valid TOML)."""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return "[" + ", ".join(toml_value(item) for item in value) + "]"
    return json.dumps(str(value), ensure_ascii=False)


def codex_profile(root, wanted, codex_home=None):
    """Write the project's Codex profile; return its name, or None with nothing to enable.

    Each server is defined in full, not only switched on: Codex refuses a
    profile that enables a server its base config does not define (a failed
    or not yet run registration), and the agent would not start.
    """
    if not wanted:
        return None
    home = Path(codex_home or os.environ.get("CODEX_HOME") or Path.home() / ".codex")
    name = "ai-mcp-" + hashlib.sha256(str(root).encode()).hexdigest()[:12]
    lines = [f"# ai-mcp: optional MCP servers for {root} (nix-config mcp-project.py)"]
    for server in sorted(wanted):
        entry = dict(wanted[server], enabled=True)
        env = entry.pop("env", None)
        lines += ["", f"[mcp_servers.{json.dumps(server)}]"]
        lines += [f"{key} = {toml_value(value)}" for key, value in entry.items()]
        if env:
            lines += ["", f"[mcp_servers.{json.dumps(server)}.env]"]
            lines += [f"{json.dumps(key)} = {toml_value(value)}" for key, value in env.items()]
    text = "\n".join(lines) + "\n"
    path = home / f"{name}.config.toml"
    if not path.exists() or path.read_text() != text:
        write_atomic(path, text, 0o600)
    return name


# Codex accepts --profile only for its runtime commands; every other
# subcommand (login, app-server, completion, features, plugin, update, ...)
# refuses to run with one. A first positional that is not a subcommand is the
# prompt of an interactive session, which takes it.
CODEX_RUNTIME = {"exec", "e", "review", "resume", "fork", "queue", "archive", "delete", "unarchive",
                 "mcp", "sandbox"}
CODEX_OTHER = {"login", "logout", "app-server", "completion", "doctor", "features", "plugin", "update",
               "apply", "a", "mcp-server", "cloud", "debug", "help", "generate-ts", "proto",
               "responses-api-proxy", "migrate-nfs-db"}


def has_profile_flag(arguments):
    for arg in arguments:
        if arg == "--":
            break
        if arg in ("-p", "--profile") or arg.startswith("--profile=") or (arg.startswith("-p") and len(arg) > 2
                                                                          and not arg.startswith("--")):
            return True
    return False


def codex_takes_profile(arguments):
    """True when Codex would accept -p for this command line."""
    if any(arg in ("-h", "--help", "-V", "--version") for arg in arguments):
        return False
    first = next((arg for arg in arguments if not arg.startswith("-")), None)
    return first is None or first in CODEX_RUNTIME or first not in CODEX_OTHER


def apply(client, root, launch_dir, chosen, inventory):
    """Write `client`'s configuration; return extra command-line arguments for it."""
    servers = inventory["clients"].get(client, {})
    optional = set(inventory["optional"])
    core = set(inventory.get("core", []))
    wanted = {name: servers[name] for name in chosen if name in servers}
    if client == "claude":
        # Names the repository's .mcp.json declares stay Claude's own project
        # scope, with its approval prompt; a local copy would override both.
        for name in declared_in_mcp_json(root):
            wanted.pop(name, None)
        directories = {canonical_root(root), root}
        write_claude(sorted(directories), wanted, core)
    elif client == "codex":
        name = codex_profile(root, wanted)
        return ["-p", name] if name else []
    elif client == "antigravity":
        repo_json(root, ".agents/mcp_config.json", ["mcpServers"], wanted, optional)
    elif client == "opencode":
        repo_json(root, ".opencode/opencode.json", ["mcp", "servers"], wanted, optional,
                  base={"$schema": "https://opencode.ai/config.json"})
    return []


def summary(client, chosen, inventory):
    available = inventory["clients"].get(client, {})
    names = [name for name in sorted(chosen) if name in available]
    if not names:
        return None
    reasons = sorted({chosen[name] for name in names})
    return f"{client}: + {', '.join(names)}  ({'; '.join(reasons)})"


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] not in ("run", "show", "apply"):
        print(__doc__, file=sys.stderr)
        return 2
    command = argv.pop(0)
    if command == "run":
        client, inventory_file, binary, *arguments = argv
        extra = []
        try:
            inventory = json.loads(Path(inventory_file).read_text())
            launch_dir = Path.cwd()
            root = repo_root(launch_dir)
            if root is not None:
                chosen, notes = select(root, inventory["optional"])
                for note in notes:
                    warn(note)
                if client == "codex" and has_profile_flag(arguments):
                    if chosen:
                        warn("codex was given its own profile; optional servers not added")
                elif client == "codex" and not codex_takes_profile(arguments):
                    chosen = {}  # a subcommand that refuses -p: run it unchanged
                else:
                    extra = apply(client, root, launch_dir, chosen, inventory)
                line = summary(client, chosen, inventory)
                if line and not os.environ.get("AI_MCP_QUIET"):
                    warn(line)
        except Exception as error:  # never block the agent
            warn(f"per-project MCP selection failed ({type(error).__name__}: {error}); core servers only")
            extra = []
        os.execv(binary, [binary, *extra, *arguments])
        return 0  # not reached: execv replaces this process
    inventory_file, *rest = argv
    inventory = json.loads(Path(inventory_file).read_text())
    directory = Path(rest[0] if rest else ".").resolve()
    root = repo_root(directory)
    if root is None:
        print(f"{directory}: not in a git repository; every agent gets the core servers only")
        return 0
    chosen, notes = select(root, inventory["optional"])
    for note in notes:
        warn(note)
    print(f"{root}")
    if not chosen:
        print("  optional servers: none (core only)")
    for name in sorted(chosen):
        print(f"  {name:20} {chosen[name]}")
    for client in CLIENTS:
        missing = sorted(name for name in chosen if name not in inventory["clients"].get(client, {}))
        if missing:
            print(f"  {client}: not available to it: {', '.join(missing)}")
    if command == "apply":
        for client in CLIENTS:
            apply(client, root, directory, chosen, inventory)
        print("written (Codex: start it through the codex wrapper to pass the profile)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
