"""mcp-project.py against throwaway git repositories; nothing outside a temp dir is touched."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

MODULES = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("mcp_project", MODULES / "mcp-project.py")
assert spec and spec.loader
project = importlib.util.module_from_spec(spec)
spec.loader.exec_module(project)

L = "/nix/store/x-ai-mcp-launch"


def entry(name, client="claude"):
    if client == "opencode":
        return {"type": "local", "command": [L, name, "/nix/bin"], "timeout": 120000, "disabled": False}
    base = {"command": L, "args": [name, "/nix/bin"]}
    return dict(base, type="stdio") if client == "claude" else base


OPTIONAL = ["blender", "brave-devtools", "davinci-resolve", "elevenlabs", "firefox-developer",
            "mcp-mermaid", "playwright", "scrapling"]
INVENTORY = {
    "optional": OPTIONAL,
    "core": ["context7", "code-review-graph", "graphify"],
    "clients": {
        "claude": {name: entry(name) for name in OPTIONAL},
        "codex": {name: dict(entry(name, "codex"), startup_timeout_sec=120)
                  for name in OPTIONAL if name != "davinci-resolve"},
        "antigravity": {name: entry(name, "antigravity") for name in OPTIONAL if name != "davinci-resolve"},
        "opencode": {name: entry(name, "opencode") for name in OPTIONAL
                     if name not in ("davinci-resolve", "brave-devtools", "firefox-developer")},
    },
}


class Repo:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name).resolve() / "repo"
        self.root.mkdir()
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)

    def write(self, name, text=""):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def commit(self, *names):
        subprocess.run(["git", "-C", str(self.root), "add", *names], check=True)
        subprocess.run(["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=t@t",
                        "commit", "-q", "-m", "x"], check=True)

    def chosen(self, declarations=None):
        path = Path(self.tmp.name) / "projects.toml"
        if declarations is not None:
            path.write_text(declarations)
        return project.select(self.root, OPTIONAL, path)

    def close(self):
        self.tmp.cleanup()


class DetectionTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo()

    def tearDown(self):
        self.repo.close()

    def test_empty_repository_gets_nothing(self):
        self.assertEqual(self.repo.chosen(), ({}, []))

    def test_signals(self):
        cases = [
            ("scene.blend", "", "blender"),
            ("addon/blender_manifest.toml", "", "blender"),
            ("tools/render.py", "import bpy\n", "blender"),
            ("addon/__init__.py", '"""Add-on."""\nimport os\nimport bpy\n', "blender"),
            ("web/playwright.config.ts", "", "playwright"),
            ("package.json", '{"devDependencies": {"@playwright/test": "1"}}', "playwright"),
            ("docs/erd.mmd", "", "mcp-mermaid"),
            ("docs/arch.md", "# x\n```mermaid\ngraph TD\n```\n", "mcp-mermaid"),
            ("pyproject.toml", '[project]\ndependencies = ["scrapling[ai]>=0.5"]\n', "scrapling"),
            ("requirements.txt", "elevenlabs==2.0\n", "elevenlabs"),
            ("grade/project.drp", "", "davinci-resolve"),
            ("scripts/cut.py", "import DaVinciResolveScript as dvr\n", "davinci-resolve"),
            ("AGENTS.md", "Narration goes through the ElevenLabs MCP.\n", "elevenlabs"),
            ("index.html", "<html></html>", "brave-devtools"),
            ("package.json", '{"dependencies": {"react": "19"}}', "firefox-developer"),
        ]
        for name, text, server in cases:
            with self.subTest(file=name):
                repo = Repo()
                try:
                    repo.write(name, text)
                    self.assertIn(server, repo.chosen()[0])
                finally:
                    repo.close()

    def test_mentions_in_code_or_names_in_strings_do_not_count(self):
        self.repo.write("lib/notes.py", 'PATTERN = "DaVinciResolveScript"\n')  # not an import
        self.repo.write("README.md", "We considered scrapling.\n")              # not an agent doc
        self.repo.write("docs/a.md", "| Mermaid | ```` ```mermaid ```` fences |\n")  # inline, not a fence
        self.assertEqual(self.repo.chosen()[0], {})

    def test_committed_mcp_json_names_are_wanted(self):
        self.repo.write(".mcp.json", json.dumps({"mcpServers": {"scrapling": {}, "perplexity-computer": {}}}))
        self.assertEqual(self.repo.chosen()[0], {"scrapling": ".mcp.json"})

    def test_declarations_add_remove_glob_and_skip_detection(self):
        self.repo.write("index.html")
        parent = str(self.repo.root.parent)
        chosen, notes = self.repo.chosen(f'''
[[project]]
path = "{parent}/*"
add = ["elevenlabs", "not-a-server"]
remove = ["firefox-developer"]
''')
        self.assertEqual(set(chosen), {"brave-devtools", "elevenlabs"})
        self.assertIn("not-a-server is not an optional server on this host; ignored", notes)
        chosen, _ = self.repo.chosen(f'[[project]]\npath = "{self.repo.root}"\ndetect = false\nadd = ["blender"]\n')
        self.assertEqual(chosen, {"blender": "projects.toml"})


class WriteTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repo()
        self.home = Path(self.repo.tmp.name) / "home"
        self.home.mkdir()

    def tearDown(self):
        self.repo.close()

    def apply(self, client, chosen):
        env = {"HOME": str(self.home), "CODEX_HOME": str(self.home / ".codex"),
               "CLAUDE_CONFIG_DIR": str(self.home)}
        with patch.dict(os.environ, env):
            return project.apply(client, self.repo.root, self.repo.root, chosen, INVENTORY)

    def test_opencode_file_created_excluded_and_removed_again(self):
        self.apply("opencode", {"playwright": "x"})
        path = self.repo.root / ".opencode/opencode.json"
        data = json.loads(path.read_text())
        self.assertEqual(data["mcp"]["servers"]["playwright"]["disabled"], False)
        exclude = (self.repo.root / ".git/info/exclude").read_text()
        self.assertIn("/.opencode/opencode.json", exclude)
        status = subprocess.run(["git", "-C", str(self.repo.root), "status", "--porcelain"],
                                capture_output=True, text=True).stdout
        self.assertEqual(status, "")
        self.apply("opencode", {})
        self.assertFalse(path.exists())

    def test_users_own_file_is_never_edited_or_hidden(self):
        text = json.dumps({"mcpServers": {"mine": {"command": "/usr/bin/mine"}}, "other": 1})
        path = self.repo.write(".agents/mcp_config.json", text)
        with patch.object(project, "warn") as warn:
            self.apply("antigravity", {"playwright": "x"})
        self.assertEqual(path.read_text(), text)
        self.assertIn("holds your own settings", warn.call_args[0][0])
        exclude = self.repo.root / ".git/info/exclude"
        self.assertNotIn("/.agents/mcp_config.json", exclude.read_text() if exclude.exists() else "")

    def test_own_file_updated_then_removed_with_its_exclude_line(self):
        path = self.repo.root / ".agents/mcp_config.json"
        self.apply("antigravity", {"playwright": "x", "blender": "y"})
        self.apply("antigravity", {"blender": "y"})
        self.assertEqual(set(json.loads(path.read_text())["mcpServers"]), {"blender"})
        self.apply("antigravity", {})
        self.assertFalse(path.exists())
        self.assertNotIn("mcp_config.json", (self.repo.root / ".git/info/exclude").read_text())

    def test_entries_for_servers_dropped_from_the_inventory_are_removed(self):
        root = str(self.repo.root)
        config = self.home / ".claude.json"
        config.write_text(json.dumps({"projects": {root: {"mcpServers": {
            "perplexity-old": {"command": L, "args": ["perplexity-old"]}}}}}))
        self.apply("claude", {})
        self.assertEqual(json.loads(config.read_text())["projects"][root]["mcpServers"], {})

    def test_claude_leaves_mcp_json_servers_to_project_scope(self):
        self.repo.write(".mcp.json", json.dumps({"mcpServers": {"scrapling": {}}}))
        config = self.home / ".claude.json"
        config.write_text("{}")
        self.apply("claude", {"scrapling": ".mcp.json", "blender": "x"})
        servers = json.loads(config.read_text())["projects"][str(self.repo.root)]["mcpServers"]
        self.assertEqual(set(servers), {"blender"})

    def test_tracked_file_is_never_changed(self):
        path = self.repo.write(".opencode/opencode.json", '{"theme": "x"}\n')
        self.repo.commit(".opencode/opencode.json")
        with patch.object(project, "warn") as warn:
            self.apply("opencode", {"playwright": "x"})
        self.assertEqual(path.read_text(), '{"theme": "x"}\n')
        self.assertIn("tracked by git", warn.call_args[0][0])

    def test_claude_local_scope_keeps_context7_copy_and_user_servers(self):
        config = self.home / ".claude.json"
        root = str(self.repo.root)
        config.write_text(json.dumps({"projects": {root: {"mcpServers": {
            "context7": {"command": L, "args": ["context7"]},      # mcp-sync.py's override copy
            "mine": {"command": "/usr/bin/mine", "args": []},
        }, "allowedTools": []}}, "other": True}))
        self.apply("claude", {"blender": "x"})
        data = json.loads(config.read_text())
        servers = data["projects"][root]["mcpServers"]
        self.assertEqual(set(servers), {"context7", "mine", "blender"})
        self.assertEqual(data["other"], True)
        self.apply("claude", {})
        servers = json.loads(config.read_text())["projects"][root]["mcpServers"]
        self.assertEqual(set(servers), {"context7", "mine"})
        self.assertEqual(oct(config.stat().st_mode & 0o777), "0o600")

    def test_codex_profile(self):
        self.assertEqual(self.apply("codex", {}), [])
        flags = self.apply("codex", {"playwright": "x", "davinci-resolve": "y"})
        self.assertEqual(flags[0], "-p")
        text = (self.home / ".codex" / f"{flags[1]}.config.toml").read_text()
        import tomllib
        server = tomllib.loads(text)["mcp_servers"]["playwright"]
        self.assertEqual(server["enabled"], True)
        self.assertEqual(server["command"], L)          # defined in full, not only switched on
        self.assertEqual(server["args"][0], "playwright")
        self.assertNotIn("davinci-resolve", text)  # not available to Codex

    def test_codex_profile_only_where_codex_accepts_one(self):
        takes = project.codex_takes_profile
        for args in ([], ["fix the bug"], ["exec", "hi"], ["resume"], ["mcp", "list"], ["-m", "o3"]):
            self.assertTrue(takes(args), args)
        for args in (["login", "status"], ["app-server"], ["features"], ["completion", "zsh"], ["--version"]):
            self.assertFalse(takes(args), args)
        self.assertTrue(project.has_profile_flag(["-pwork"]))
        self.assertTrue(project.has_profile_flag(["--profile=work"]))
        self.assertFalse(project.has_profile_flag(["exec", "--", "-p"]))


class RunTests(unittest.TestCase):
    def test_run_execs_with_profile_and_never_blocks_on_failure(self):
        repo = Repo()
        try:
            repo.write("playwright.config.ts")
            inventory = Path(repo.tmp.name) / "inventory.json"
            inventory.write_text(json.dumps(INVENTORY))
            home = Path(repo.tmp.name) / "home"
            env = {"HOME": str(home), "CODEX_HOME": str(home / ".codex"), "AI_MCP_QUIET": "1"}
            cwd = os.getcwd()
            os.chdir(repo.root)
            try:
                with patch.dict(os.environ, env), patch.object(project.os, "execv") as execv:
                    project.main(["run", "codex", str(inventory), "/bin/codex", "exec", "hi"])
                    args = execv.call_args[0][1]
                    self.assertEqual(args[0], "/bin/codex")
                    self.assertEqual(args[1], "-p")
                    self.assertEqual(args[3:], ["exec", "hi"])
                    # The user's own profile wins: no -p added.
                    project.main(["run", "codex", str(inventory), "/bin/codex", "-p", "work"])
                    self.assertEqual(execv.call_args[0][1], ["/bin/codex", "-p", "work"])
                    # Subcommands that refuse a profile run unchanged.
                    project.main(["run", "codex", str(inventory), "/bin/codex", "app-server"])
                    self.assertEqual(execv.call_args[0][1], ["/bin/codex", "app-server"])
                    # A broken inventory still starts the agent.
                    with patch.object(project, "warn"):
                        project.main(["run", "claude", "/nonexistent.json", "/bin/claude", "x"])
                    self.assertEqual(execv.call_args[0][1], ["/bin/claude", "x"])
            finally:
                os.chdir(cwd)
        finally:
            repo.close()


if __name__ == "__main__":
    unittest.main()
