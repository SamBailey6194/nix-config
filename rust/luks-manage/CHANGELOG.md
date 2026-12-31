# Changelog: luks-manage

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.1.1] - 31/12/2026

### Added

- `--version` flag.

### Changed

- Help for `enroll-tpm2` shows a `/dev/disk/by-uuid/` path as its example.
- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases. Existing commands behave as before.

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- `status`, `test-unlock` and `benchmark`.
- `enroll-tpm2` for automatic unlocking, bound to PCR 7 by default.
- `add-passphrase`, `remove-key` and `rotate-key`.
- `backup-header` and `restore-header`, the latter with typed confirmation.
