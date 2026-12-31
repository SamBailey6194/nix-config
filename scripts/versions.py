#!/usr/bin/env python3
"""Versions of the repository and of each Rust crate.

  versions.py          list them, with the commits made since each was set
  versions.py --check  exit 1 when a version disagrees with its records

The repository version lives in VERSION, each crate's in its own Cargo.toml.
Every version needs a matching top entry in the CHANGELOG.md beside it; the
crates must also match both Cargo.lock files. "Commits since" counts commits
that touched the crate after its version line last changed: a reminder that a
bump may be due, not an error.
"""
import argparse
import re
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = ("CHANGELOG.md", "VERSION-HISTORY.md", "RELEASES.md", "README.md",
           ".claude/CLAUDE.md")


def latest(changelog):
    """Version of the newest released section, or None."""
    if not changelog.is_file():
        return None
    match = re.search(r"^## \[(\d+\.\d+\.\d+)\]", changelog.read_text(), re.M)
    return match and match[1]


def commits_since(root, version_file, pattern, paths):
    """Commits touching paths after the version line last changed."""
    def git(*args):
        result = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
        return result.stdout.strip()

    base = git("log", "-1", "--format=%H", "-G", pattern, "--", version_file)
    return git("rev-list", "--count", f"{base}..HEAD", "--", *paths) if base else "?"


def crates(root):
    members = tomllib.loads((root / "rust/Cargo.toml").read_text())["workspace"]["members"]
    for name in sorted(members):
        package = tomllib.loads((root / "rust" / name / "Cargo.toml").read_text())["package"]
        yield name, package.get("version")


def problems(root):
    found = []
    version = (root / "VERSION").read_text().strip()
    if latest(root / "CHANGELOG.md") != version:
        found.append(f"CHANGELOG.md: newest release is {latest(root / 'CHANGELOG.md')}, VERSION is {version}")
    for name in HEADERS:
        header = re.search(r"^\*\*Version\*\*: (\S+)", (root / name).read_text(), re.M)
        if not header or header[1] != version:
            found.append(f"{name}: header says {header and header[1]}, VERSION is {version}")

    locks = {
        path: {p["name"]: p["version"] for p in tomllib.loads((root / path).read_text())["package"]}
        for path in ("rust/Cargo.lock", "rust/fuzz/Cargo.lock")
        if (root / path).is_file()
    }
    for name, crate_version in crates(root):
        if not isinstance(crate_version, str):
            found.append(f"rust/{name}/Cargo.toml: needs a version of its own")
            continue
        noted = latest(root / "rust" / name / "CHANGELOG.md")
        if noted != crate_version:
            found.append(f"rust/{name}/CHANGELOG.md: newest release is {noted}, Cargo.toml says {crate_version}")
        readme = root / "rust" / name / "README.md"
        header = readme.is_file() and re.search(r"^\*\*Version\*\*: (\S+)", readme.read_text(), re.M)
        if header and header[1] != crate_version:
            found.append(f"rust/{name}/README.md: header says {header[1]}, Cargo.toml says {crate_version}")
        for path, locked in locks.items():
            # The fuzz workspace only locks the crates it depends on.
            if locked.get(name, crate_version) != crate_version:
                found.append(f"{path}: {name} is {locked[name]}, Cargo.toml says {crate_version}")
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="exit 1 when versions disagree")
    if parser.parse_args().check:
        found = problems(ROOT)
        print("\n".join(found) if found else "Versions agree.")
        return 1 if found else 0

    rows = [("nix-config", (ROOT / "VERSION").read_text().strip(),
             commits_since(ROOT, "VERSION", ".", ["."]))]
    rows += [(name, version, commits_since(ROOT, f"rust/{name}/Cargo.toml", r"^version", [f"rust/{name}"]))
             for name, version in crates(ROOT)]
    print(f"{'':18} {'version':8} commits since")
    for name, version, count in rows:
        print(f"{name:18} {version:8} {count}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
