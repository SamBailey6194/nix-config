# Changelog: wireguard-helper

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.1.1] - 31/12/2026

### Added

- `--version` flag.
- Library: `mullvad_api::validate_relay` is public.

### Changed

- Requests to the Mullvad API send the crate's real version as User-Agent.
- The crate now has its own version, no longer kept at 0.1.0.
- Dependencies updated to current releases (including reqwest 0.13, still on the system's OpenSSL).

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- `init` generates a key pair and encrypts the private key with agenix.
- `rotate` picks new Mullvad servers: an entry relay in another country and an
  exit relay fixed to the UK, avoiding recently used ones.
- `verify`, `status`, `metrics` and `vpn-app`.

### Fixed

- Two-hop routing connects to the entry relay on the exit relay's multi-hop port.
- `rotate` uses the client addresses assigned by Mullvad, given as arguments.
- Host names are validated before use.
