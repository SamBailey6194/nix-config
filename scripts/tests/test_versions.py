"""scripts/versions.py --check on a small made-up repository."""
import importlib.util
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("versions", Path(__file__).resolve().parents[1] / "versions.py")
versions = importlib.util.module_from_spec(spec)
spec.loader.exec_module(versions)


class CheckTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.write("VERSION", "2.0.0\n")
        for name in versions.HEADERS:
            self.write(name, "**Version**: 2.0.0\n\n## [Unreleased]\n\n## [2.0.0] - 31/12/2026\n")
        self.write("rust/Cargo.toml", '[workspace]\nmembers = ["tool"]\n')
        self.write("rust/tool/Cargo.toml", '[package]\nname = "tool"\nversion = "0.2.0"\n')
        self.write("rust/tool/CHANGELOG.md", "## [Unreleased]\n\n## [0.2.0] - 31/12/2026\n\n## [0.1.0]\n")
        self.write("rust/Cargo.lock", '[[package]]\nname = "tool"\nversion = "0.2.0"\n')

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def assertProblem(self, text):
        found = versions.problems(self.root)
        self.assertTrue(any(text in p for p in found), found)

    def test_matching_versions_pass(self):
        self.assertEqual(versions.problems(self.root), [])

    def test_repository_bump_without_changelog(self):
        self.write("VERSION", "2.1.0\n")
        self.assertProblem("CHANGELOG.md: newest release is 2.0.0")
        self.assertProblem("README.md: header says 2.0.0")

    def test_crate_bump_without_changelog_or_lock(self):
        self.write("rust/tool/Cargo.toml", '[package]\nname = "tool"\nversion = "0.3.0"\n')
        self.assertProblem("rust/tool/CHANGELOG.md: newest release is 0.2.0")
        self.assertProblem("rust/Cargo.lock: tool is 0.2.0")

    def test_shared_workspace_version_is_refused(self):
        self.write("rust/tool/Cargo.toml", '[package]\nname = "tool"\nversion.workspace = true\n')
        self.assertProblem("needs a version of its own")

    def test_stale_crate_readme_header(self):
        self.write("rust/tool/README.md", "**Version**: 0.7.0\n")
        self.assertProblem("rust/tool/README.md: header says 0.7.0")


if __name__ == "__main__":
    unittest.main()
