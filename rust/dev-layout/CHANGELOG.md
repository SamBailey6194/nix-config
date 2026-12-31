# Changelog: dev-layout

Versions follow Cargo's SemVer for 0.x: 0.Y is breaking, 0.y.Z is compatible.

## [Unreleased]

## [0.2.0] - 31/12/2026

### Added

- `--nvim`: Neovim in Kitty instead of Zed, in both modes.
- `--new --remote HOST PATH`: a layout for a project on another machine over SSH.
- `DEV_LAYOUT_NIX_CONFIG_WS` sets the workspace of the nix-config layout,
  which the dev pool may not cover.
- `--version` (`-V`) flag.

### Changed

- **Breaking:** a layout is one editor window filling the workspace. The two
  Kitty terminals (classes `nixcfg-term` and `devpool-term-N`) and the 75/25
  split are gone.
- **Breaking:** the nix-config layout focuses its workspace when that already
  holds windows, instead of opening another editor.
- `--help` shows the workspaces in effect, including environment overrides.
- The crate now has its own version instead of the workspace's shared 0.1.0.
- Dependencies updated to current releases.

## [0.1.0] - 16/09/2026

The state shipped with repository version 1.5.0.

### Added

- The nix-config layout on workspace 2: Zed beside two Kitty terminals.
  Replaces the earlier shell script.
- `--new [PATH]`: the same layout for any project, on the lowest free workspace
  of the dev pool (3-5).
- `DEV_LAYOUT_NIX_CONFIG`, `DEV_LAYOUT_POOL_FIRST` and `DEV_LAYOUT_POOL_LAST`.
- Desktop notifications for failures, and a lock against double key presses.

### Fixed

- The editor column takes 75% of the width on Hyprland 0.56.
