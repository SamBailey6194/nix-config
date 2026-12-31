# Changelog: storage-manager

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.1.1] - 31/12/2026

### Added

- `--version` flag on `restic-manage`, `zfs-manage` and `raid-manage`.

### Changed

- `restic-manage add-backup` defaults to a retention of `7d,5w,12m,7y` (was
  `7d,4w,6m,2y`). Backup jobs already configured keep their own value.
- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases.

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- `restic-manage`: repositories and backup jobs, repository initialisation and
  connection tests, and a check of the configuration.
- `zfs-manage`: pools, datasets, manual snapshots, snapshot schedules, health
  and ARC statistics.
- `raid-manage`: create, assemble, stop and inspect arrays, manage their
  devices, and switch monitoring on or off.
