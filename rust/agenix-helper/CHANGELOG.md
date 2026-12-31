# Changelog: agenix-helper

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.1.2] - 31/12/2026

### Changed

- The README lists the GitHub accounts now in use. Commands and output are
  unchanged.

## [0.1.1] - 31/12/2026

### Changed

- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases (including rand 0.10 and base64 0.23). Commands and output are unchanged.

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- `edit`, `rekey` and `list`, working on the agenix secrets in the repository.
- `init` for a new device and `check-keys` to compare host keys with `secrets.nix`.
- `add-server` generates a server login key pair per device. It does not encrypt
  or keep the private keys, so it is not usable yet.
- Validation of names and keys.

### Fixed

- The dedicated `~/.ssh/id_ed25519_agenix` key is passed to agenix when it exists.
- An editor is chosen when `$EDITOR` is unset, so `edit` no longer aborts.
- Key passphrases go to `ssh-keygen` on stdin, not on its command line.
