# Changelog: vault-manage

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.1.1] - 31/12/2026

### Added

- `--version` flag.

### Changed

- `unmount-all` stops with an error if the current user cannot be determined.
- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases (including whoami 2).

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- `create`, `mount`, `unmount`, `unmount-all`, `list` and `status` for gocryptfs
  vaults, by default in `~/vaults` and mounted under `~/mnt`.
- `change-password`, and `remove` with typed confirmation.
