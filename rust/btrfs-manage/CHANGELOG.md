# Changelog: btrfs-manage

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.1.1] - 31/12/2026

### Added

- `--version` flag.

### Changed

- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases. Existing commands behave as before.

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- `snapshot`, `list-snapshots` and `cleanup` (keeps the last N, with `--dry-run`).
- `rollback`, which prints the manual steps rather than performing them.
- `balance`, `scrub`, `defrag`, `usage` and `subvolumes`.
