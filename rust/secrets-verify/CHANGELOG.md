# Changelog: secrets-verify

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.3.0] - 31/12/2026

### Removed

- **Breaking:** one GitHub account is no longer checked or tested, because its
  keys were removed from the repository. Three remain: personal, syntek and
  premier.

## [0.2.0] - 31/12/2026

### Added

- `--hostname` sets the device name used in the key file names. The default is
  this machine's hostname.

### Changed

- **Breaking:** GitHub keys are looked up as `github-<hostname>-<account>`, the
  names agenix deploys, instead of `github-<account>`.
- **Breaking:** a fourth GitHub account is checked too. The exit code is 1 when its
  key is missing.
- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases.

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- Checks that the GitHub SSH keys exist with the right permissions and format,
  and exits with code 1 when one does not.
- `--test-github` tests the SSH connection of each account.
- `--secrets-dir` and `--verbose`.

### Fixed

- The user id is read through a safe wrapper instead of an unsafe call.
