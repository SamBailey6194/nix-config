# Changelog

**Last Updated**: 16/09/2026
**Version**: 1.5.0
**Maintained By**: Development Team
**Language**: British English (en_GB)
**Timezone**: Europe/London

---

## Table of Contents

- [Unreleased](#unreleased)
- [1.5.0 - 16/09/2026](#150---16092026)
- [1.4.0 - 22/02/2026](#140---22022026)
- [1.3.1 - 22/02/2026](#131---22022026)
- [1.3.0 - 22/02/2026](#130---22022026)
- [1.2.1 - 22/02/2026](#121---22022026)
- [1.2.0 - 22/02/2026](#120---22022026)
- [1.1.0 - 22/02/2026](#110---22022026)
- [1.0.1 - 22/02/2026](#101---22022026)
- [1.0.0 - 03/02/2026](#100---03022026) 🎉
- [0.12.0 - 30/01/2026](#0120---30012026)
- [0.10.0 - 30/01/2026](#0100---30012026)
- [0.9.2 - 30/01/2026](#092---30012026)
- [0.9.1 - 30/01/2026](#091---30012026)
- [0.8.0 - 29/01/2026](#080---29012026)
- [0.7.1 - 29/01/2026](#071---29012026)
- [0.7.0 - 29/01/2026](#070---29012026)
- [0.6.7 - 28/01/2026](#067---28012026)
- [0.6.6 - 28/01/2026](#066---28012026)
- [0.6.5 - 28/01/2026](#065---28012026)
- [0.6.4 - 27/01/2026](#064---27012026)
- [0.6.3 - 27/01/2026](#063---27012026)
- [0.6.2 - 27/01/2026](#062---27012026)
- [0.6.1 - 27/01/2026](#061---27012026)
- [0.6.0 - 27/01/2026](#060---27012026)
- [0.5.10 - 25/01/2026](#0510---25012026)
- [0.5.0 - 25/01/2026](#050---25012026)
- [0.4.0 - 24/01/2026](#040---24012026)
- [0.3.0 - 24/01/2026](#030---24012026)
- [0.2.0 - 24/01/2026](#020---24012026)
- [0.1.0 - 14-20/01/2026](#010---14-20012026)
- [0.0.1 - 14/01/2026](#001---14012026)

---

## [Unreleased]

### Added
- **Hot-desk monitor** on laptop-intel and framework: ASUS VA249HG over HDMI, 1920x1080 at 120 Hz to the right of the laptop screen, matched by model rather than serial or connector. `SUPER + comma` moves the focused workspace to the other monitor and back
- **Work Mac** (`work-mac`, `docs/MACOS.md`): nix-darwin configuration for an Apple silicon MacBook with Microsoft 365, Teams, Replit, Xcode, AeroSpace tiling (Hyprland's binds and workspace numbers) and five browsers, plus the shared zsh, kitty, tmux, Git, Zed and Neovim modules. `just rebuild-mac` and `just check-mac`. `ssh devtower` from it uses a separate SSH-only WireGuard tunnel (`wg-mac`, UDP 51823, `hosts/devtower-intel/mac-tunnel.nix`), off until the Mac's key is set. Premier is its only GitHub account, used for every repo. kitty moved to `home/modules/kitty.nix` and GitHub's host keys to `modules/core/github-known-hosts.nix` so both systems share them; the four-account Git setup is now `home/modules/git-accounts.nix`, NixOS only
- **Scrapling MCP server** (`scrapling`) for Claude Code, Codex, Antigravity and OpenCode: `uvx --from "scrapling[ai]==0.4.15" --with "playwright==<bundle>" scrapling mcp` through the shared launcher and the wrapped uv; no credentials. The `playwright` pin is `python3Packages.playwright.version` (1.63.0). Both browser fetchers (DynamicFetcher, StealthyFetcher) launch the nixpkgs Chromium 1243; `real_chrome` is unavailable on NixOS
- **Playwright MCP server** (`playwright`) for every client: nixpkgs `playwright-mcp` through the shared launcher, on the same browser bundle; headed on the desktop session, headless without one; no credentials
- **code-review-graph** (2.3.9) on PATH and as a shared MCP server (`code-review-graph`) for Claude Code, Codex, Antigravity and OpenCode: `pkgs/code-review-graph.nix`, a pinned `uvx --from "code-review-graph==2.3.9"` wrapper through the wrapped uv (not in nixpkgs; it needs `tree-sitter-language-pack<1`). The server follows each client's working directory; `CRG_HOME` moves to `$XDG_STATE_HOME/code-review-graph`, so a server started in `~` no longer treats the home directory as a project. Projects whose hooks call the bare command (syntek-base's PostToolUse refresh and SessionStart `status`, lefthook's `detect-changes`) now actually run them
- **graphify** (0.9.91) on PATH (`graphify`, `graphify-mcp`, `graphify-python`), as a shared MCP server (`graphify`) for every client, and as the `/graphify` skill for every client: `pkgs/graphify`, nixpkgs' 0.9.74 bumped, with its `mcp`, `watch`, `pdf`, `video` and `gemini`/`openai` extras; `graphify hook install` pins the profile interpreter rather than a store path. Its skill is patched to use `graphify-python` instead of `uv tool run --from graphifyy` / `pip install graphifyy`, and links into `~/.claude/skills`, `~/.agents/skills` (Codex), `~/.config/opencode/skills` and `~/.gemini/config/skills` (agy). Leiden is not packaged (graspologic-native too old), so clustering uses networkx's Louvain
- **Claude Code permissions**: `mcp__code-review-graph__*` and `mcp__graphify__*` allowed; `mcp__code-review-graph__apply_refactor_tool`, which edits source files, set to ask
- **bun** in the development packages, beside pnpm
- **SQL viewers**: DBeaver (`dbeaver-bin`) and lazysql on every dev host (`modules/software/development.nix`); vim-dadbod, vim-dadbod-ui and vim-dadbod-completion in Neovim with a `<leader>d` group, the drawer handled as a side panel, run-on-save kept (`docs/NEOVIM-SETUP.md`); a Zed `lazysql` task on `ctrl-alt-d`. work-mac gets psql, the MariaDB client, sqlite3 and lazysql (no DBeaver). DDEV connection URLs in `docs/DDEV-HTTPS.md`
- **DDEV HTTPS trust** (`docs/DDEV-HTTPS.md`): `just ddev-ca` writes each machine's public mkcert CA to `certs/mkcert/<host>.pem`. The CA signs every DDEV project, so this is done once per machine. `modules/software/ddev-ca.nix` adds it to the system bundle, the Gecko policies add it with `Certificates.Install` (so fresh MCP profiles trust it), and `home/modules/ddev-ca.nix` adds it to `~/.pki/nssdb` for Brave and Playwright's Chromium

### Changed
- **WhisperFlow in English**: its German-only interface is translated at build time (`pkgs/whisperflow-english.py`), and devtower-intel seeds English as the dictation language
- **Default microphone on devtower-intel**: the GoXLR's Chat Mic, ahead of the USB capture card that WirePlumber preferred
- **DBeaver on workspace 44**: it has its own window rule instead of taking the first free overflow workspace, and `SUPER + A`, `CTRL + D` launches it. The spares are now 45-50
- **Gecko proxy policies**: `.ddev.site` added to `Proxy.Passthrough` in Firefox Developer Edition, LibreWolf and Zen, matching Brave's `ProxyBypassList`. Squid previously answered DDEV sites with "Access Denied". The proxy and its lock are unchanged; the policy hashes change, so the squid-digest watcher reports the rebuild
- **devtower-intel data volume at F:**: `davinciDriveLetter = "f"`, the letter Windows VeraCrypt mounts the WD at, so Affinity's Wine prefix maps `f:` to `/mnt/data`. The Windows checklist and Resolve notes record the Personal and Business libraries, the SSD-first Media Storage and the `F:\` mapped mount, with the Windows half still to do
- **Flake inputs updated** (29/12/2026): nixpkgs (nixos-unstable) 16/12 -> 28/12 (uv 0.14.0, antigravity-cli 1.6.2, electron 45.8.2), home-manager, Hyprland, nix-darwin, zen-browser, affinity-nix, claude-code-nix and codex-cli-nix
- **Pinned packages**: copier 9.19.1 -> 9.19.3 (GHSA-9chr-p9rw-f6j4, GHSA-gphj-7pjm-g589, GHSA-6v92-69x2-366q), maturin 1.16.0 -> 1.17.3, replit-desktop 1.1.37 -> 1.1.39, pymobiledevice3 11.80.0 -> 11.84.0. The rust-bindgen and cargo-cyclonedx overrides are gone: nixpkgs now has the same version (and, for cargo-cyclonedx, the fixed source hash)
- **`pkgs/uv-manylinux.nix`**: `patchright` constraint 1.61.2 -> 1.63.0. Scrapling 0.4.15's `fetchers` extra needs `patchright>=1.62.1`, so 1.61.2 made `scrapling[ai]` unresolvable; 1.63.0 asks for exactly the 1.63.0 bundle's revisions (chromium 1243, firefox 1543, webkit 2359, ffmpeg 1011)

### Removed
- **Affinity apps** (Designer, Photo, Publisher): the `affinity-nix` flake input and overlay, the packages on every creative and full stage, devtower-intel's Wine drive-letter link (`davinciDriveLetter`), the `SUPER + D/P/B` keybinds and the DavinciProj `g a` key in Yazi. Unused, and the 28/12 affinity-nix revision no longer built (its winetricks cache fetches a `NetFx64.exe` Microsoft has taken down)

### Fixed
- **WhisperFlow on the GPU** (devtower-intel): it used nixpkgs' CPU-only CTranslate2, so CUDA failed with a notification at every start. It now shares meeting-notes' CUDA build (`pkgs/ctranslate2-cuda.nix`)
- **WhisperFlow dictation**: the overlay no longer opens on an overflow workspace and takes focus from the app being dictated into, and text is pasted with `Shift+Insert`, which also works in terminals (Zed, Kitty)
- **Malware scanner false alarms**: low-confidence matches are logged as `Suspicious` and counted apart from threats. Ransom words in documentation and obfuscation strings in large built JavaScript bundles are now suspicious only, so source code unpacked in `/tmp` during a boot scan raises fewer alerts (`docs/SECURITY-HARDENING.md`)
- **Shared MCP launcher**: every key in `/run/agenix/claude-secrets` is now removed unless the server needs it; `TYPESAFE_API_KEY` (and any unlisted key) previously reached every shared server

---

## [1.5.0] - 16/09/2026

### Added
- **`pkgs/uv-manylinux.nix`**: `uv`/`uvx` wrapped so the Python processes they launch can load manylinux wheels and find the nixpkgs Playwright browsers
  - `--suffix LD_LIBRARY_PATH` with `gcc16.cc.lib` — a manylinux wheel's `.so` carries no `DT_RUNPATH` for external libraries, so CPython's `dlopen` at import time found nothing and `import greenlet` (and therefore all of `playwright` and `scrapling`) failed with `libstdc++.so.6: cannot open shared object file`
  - `programs.nix-ld` does not cover this: nix-ld *is* the loader at `/lib64/ld-linux-x86-64.so.2` and is only entered by an ELF whose `PT_INTERP` points there, which the store CPython's does not
  - Scoped to uv rather than exported into the session: `LD_LIBRARY_PATH` outranks `DT_RUNPATH`, and the Hyprland stack (from the `hyprland` flake input, gcc 16.2.0) breaks against nix-ld's gcc 15.3.0 `libstdc++` with `GLIBCXX_3.4.36 not found` — a session-wide export takes out `hyprlock`
  - One package, not nix-ld's whole set: measured, `gcc16.cc.lib` alone is enough for greenlet and for all three Playwright browsers, while leaving `hyprctl`/`hyprlock` working
  - `--set-default PLAYWRIGHT_BROWSERS_PATH` / `PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD` — Playwright pins an exact Chromium revision per release and its prebuilt browsers do not run on NixOS; same reasoning as the mcp-mermaid pin in `home/modules/claude.nix`
- **`just check-playwright`**: reports the PyPI `playwright` pin that matches the nixpkgs browser bundle, read from `pkgs.python3Packages.playwright.version` (bumped in the same nixpkgs update-script run as `playwright-driver`, so it cannot drift from the bundle)

### Changed
- **`modules/software/development.nix`**: `uv` replaced by the wrapped `uv-manylinux`

### Files Changed
- `pkgs/uv-manylinux.nix` - New wrapped-uv derivation (126 lines)
- `modules/software/development.nix` - Build and install the wrapper in place of bare `uv` (9 lines)
- `justfile` - `check-playwright` recipe (28 lines)

### Notes
- Consumers of the nixpkgs browser bundle must use the Python `playwright` release whose Chromium revision it ships. With the current `flake.lock` that is `playwright==1.61.0` — not derivable by hand from `playwright-driver` 1.61.1, as there is no PyPI 1.61.1. A mismatch fails loudly with `Executable doesn't exist at .../chromium_headless_shell-<rev>`.

Version: 1.4.0 → 1.5.0

---

## [1.4.0] - 22/02/2026

### Added
- **Rust CLI tools system-wide**: All 9 Rust workspace tools installed via `modules/core/common.nix` (DRY - one place instead of per-host)
  - `secrets-verify` - Verify secrets deployed correctly
  - `agenix-helper` - Manage encrypted secrets
  - `wireguard-helper` - VPN management CLI
  - `malware-scanner` - Multi-engine malware scanning
  - `restic-manage` - Backup configuration CLI
  - `zfs-manage` - ZFS management helper
  - `raid-manage` - RAID management helper
  - `luks-manage` - LUKS container management
  - `tpm-manage` - TPM2 enrollment and key management
- **Real hardware configuration**: Replaced template with actual laptop-intel device config
  - BTRFS on LUKS: /dev/sda2 encrypted with LUKS, BTRFS filesystem
  - Subvolume layout: root, home, nix, log, snapshots with zstd compression
  - Boot partition: /dev/sda1 FAT32 EFI system partition at /boot
  - Intel CPU microcode updates enabled

### Changed
- **DRY principle**: Moved Rust tool installation from per-host to common.nix for all devices

### Removed
- **Redundant session variable**: Removed XDG_DATA_DIRS from Hyprland config (set elsewhere)

### Files Changed
- `hosts/laptop-intel/hardware-configuration.nix` - Real BTRFS on LUKS config (62 lines)
- `modules/core/common.nix` - Added 9 Rust CLI tools system-wide (6 lines)
- `modules/desktop/hyprland/default.nix` - Removed redundant XDG_DATA_DIRS (1 line)

Version: 1.3.1 → 1.4.0

---

## [1.3.1] - 22/02/2026

### Fixed
- **All `nix flake check` warnings resolved** (zero warnings, zero errors across 18 configs)
- **Firefox bookmarks**: Migrated to new submodule format with `force` and `settings` keys
- **Firefox search engines**: Switched from display names to IDs (`"DuckDuckGo"` → `"ddg"`, `"Google"` → `"google"`)
- **`iconUpdateURL` deprecated**: Replaced with `icon` across all search engine definitions
- **`greetd.tuigreet` renamed**: Updated to `pkgs.tuigreet`
- **`programs.zsh.initExtra` deprecated**: Migrated to `programs.zsh.initContent`
- **`programs.zsh.dotDir` warning**: Set to XDG config directory (`${config.xdg.configHome}/zsh`)
- **`xfce.thunar-volman` and `xfce.thunar-archive-plugin`**: Moved to top-level `pkgs`
- **`vimPlugins.fugitive` renamed**: Updated to `vimPlugins.vim-fugitive`
- **`programs.neovim.extraLuaConfig` renamed**: Migrated to `programs.neovim.initLua`
- **Neovim lualine empty strings**: Changed Lua `''` to `""` to avoid Nix string delimiter conflict
- **`programs.git.*` renamed**: Migrated `userName`, `userEmail`, `extraConfig`, `aliases` to unified `programs.git.settings`
- **`programs.bash.enableCompletion` renamed**: Updated to `programs.bash.completion.enable`
- **`pkgs.system` deprecated**: Replaced with `pkgs.stdenv.hostPlatform.system` across all host configs
- **`system` argument deprecated**: Replaced with `nixpkgs.hostPlatform` module in all 18 `nixosSystem` blocks

### Changed
- **Terminal**: Replaced terminator with kitty as default terminal (`Super+Return` opens kitty)
- **Git account names**: Corrected to match actual GitHub usernames (SamBailey6194, Syntek-Studio, sam-missional-gen)

### Removed
- **terminator**: Removed package, config file, and keybinding references
- **`config/terminator/config`**: Deleted unused terminator configuration
- **`config/kitty/terminator-layout.session`**: Deleted unused session file (Hyprland handles tiling)

### Files Changed
- `flake.nix` - Replaced `system` with `nixpkgs.hostPlatform` module, cleaned up devShell
- `home/modules/browsers.nix` - Firefox bookmarks, search engines, icon URLs
- `home/modules/git.nix` - Migrated to `settings` API, corrected account names
- `home/modules/neovim.nix` - `initLua`, `vim-fugitive`, empty string fix
- `home/modules/shell.nix` - `initContent`, `dotDir`
- `home/common.nix` - `thunar-volman`, `thunar-archive-plugin`
- `home/stages/desktop.nix` - Removed terminator, cleaned up kitty references
- `config/hypr/keybinds.conf` - `Super+Return` → kitty
- `modules/desktop/hyprland/default.nix` - `tuigreet`, `stdenv.hostPlatform.system`
- `modules/core/base-configuration.nix` - `prev.stdenv.hostPlatform.system`
- `modules/core/common.nix` - `bash.completion.enable`
- `hosts/*/configuration-{full,creative}.nix` (6 files) - `stdenv.hostPlatform.system`

Version: 1.3.0 → 1.3.1

---

## [1.3.0] - 22/02/2026

### Added
- **Rust Nix derivations**: New `rust/nix/default.nix` builds all 9 Rust CLI tools as proper Nix packages (`nix build .#malware-scanner`, etc.)
- **Flake packages output**: Rust tools available via `packages.x86_64-linux` with a combined `default` package
- **Rust tools overlay**: Added to `base-configuration.nix` so tools are available as `pkgs.<tool-name>` across all modules
- **Mullvad VPN activated** on laptop-intel: Multi-hop routing (5 hops), kill switch, per-app VPN (Firefox, LibreWolf, Chrome, Transmission), UK exit, weekly rotation, metrics logging
- **Malware scanner activated** on laptop-intel: Real-time file monitoring and boot scan enabled
- **4 Mullvad encrypted secrets**: Account number, relay cache, route history, and WireGuard config for laptop-intel
- **wireguard-tools**: Added to common system packages for all devices

### Fixed
- **Missing core module imports**: Added `base-configuration.nix` and `common.nix` imports to framework and devtower host configurations
- **Malware scanner package reference**: Simplified to use `pkgs.malware-scanner` from overlay (removed fallback `callPackage`)

### Files Changed
- `flake.nix` - Added Rust tools packages output and overlay
- `rust/nix/default.nix` - New: Nix derivations for 9 Rust workspace crates
- `hosts/laptop-intel/configuration-full.nix` - Activated VPN, malware scanner, reformatted
- `hosts/framework/configuration-full.nix` - Added missing core module imports
- `hosts/devtower/configuration-full.nix` - Added missing core module imports
- `modules/core/base-configuration.nix` - Added Rust tools nixpkgs overlay
- `modules/core/common.nix` - Added wireguard-tools package
- `modules/security/malware-scanner.nix` - Simplified package reference
- `secrets/secrets.nix` - Uncommented Mullvad secrets for laptop-intel
- `secrets/mullvad-*.age` (4 files) - New encrypted Mullvad secrets

Version: 1.2.1 → 1.3.0

---

## [1.2.1] - 22/02/2026

### Changed
- **flake.lock**: Added to version control for reproducible builds (previously gitignored, now tracked after .gitignore update in 1.1.0)

### Files Changed
- `flake.lock` - Locked dependency versions for all flake inputs

Version: 1.2.0 → 1.2.1

---

## [1.2.0] - 22/02/2026

### Added
- **Direnv integration**: Auto-load dev environments from `.envrc` files with nix-direnv caching for fast reloads
- **DDEV**: Docker-based local PHP and Node.js development environments
- **nixd language server**: Nix language server for Zed IDE (alongside nil for Neovim)
- **.envrc**: Project-level `use flake` for automatic dev shell activation

### Changed
- **development.nix**: Added direnv, ddev, and nixd packages to system-level development tools
- **flake.nix**: Added nixd to the Nix dev shell for editor integration
- **home/common.nix**: Enabled `programs.direnv` with nix-direnv for cached `nix develop`

### Files Changed
- `flake.nix` - Added nixd to dev shell
- `modules/software/development.nix` - Added direnv, ddev, nixd packages
- `home/common.nix` - Enabled direnv with nix-direnv
- `.envrc` - New file: `use flake` for auto dev shell

Version: 1.1.0 → 1.2.0

---

## [1.1.0] - 22/02/2026

### Added
- **Per-device encrypted secrets**: 9 agenix-encrypted `.age` files for laptop-intel (GitHub SSH keys, LUKS passphrase, malware scanner key, vault master key, server ACME credentials, Wireguard private key)
- **Dynamic hostname interpolation**: secrets-laptop.nix now uses `config.networking.hostName` for portable per-device secret paths
- **LUKS passphrase secret**: Fallback decryption when TPM2 auto-unlock fails
- **Malware scanner quarantine key**: 256-bit AES-GCM key for quarantine encryption
- **Vault master key**: gocryptfs recovery key for per-folder encryption
- **Server ACME secrets**: SSH key and passphrase for server deployments

### Changed
- **secrets.nix**: Replaced placeholder keys with real user and host keys, added per-device agenix user key, commented out unimplemented Mullvad/Wireguard secrets, enabled server-acme secrets
- **.gitignore**: Allow `.age` files (encrypted, safe to commit), track `flake.lock`, protect unencrypted private keys
- **configuration-full.nix**: Enabled `secrets-laptop.nix` and `ssh-config.nix` imports (previously commented out)

### Security
- Real SSH ed25519 keys deployed for laptop-intel user and host
- Per-device agenix user key for encrypt/decrypt during development
- Zero-trust model: each device only decrypts its own secrets

### Files Changed
- `secrets/secrets.nix` - Real keys, per-device user key, tidied declarations
- `modules/core/secrets-laptop.nix` - Dynamic hostname, 6 new secret declarations
- `.gitignore` - Allow .age files, track flake.lock
- `hosts/laptop-intel/configuration-full.nix` - Enabled secrets and SSH imports
- `secrets/*.age` (9 new files) - Encrypted secrets for laptop-intel

Version: 1.0.1 → 1.1.0

---

## [1.0.1] - 22/02/2026

### Fixed
- **Hyprland GSettings warnings**: Added `gsettings-desktop-schemas` and `glib` packages to resolve "does not exist" warnings for cursor-theme and cursor-size settings
- **Hyprland XDG_DATA_DIRS**: Added session variable to include GSettings schema paths
- **Neovim lualine separators**: Fixed empty string escaping in lualine section_separators configuration
- **Git safe directory**: Added system-level gitconfig allowing root to use the live nix-config repo in `/etc/nixos/nix-config`

### Files Changed
- `modules/desktop/hyprland/default.nix` - GSettings schema packages and XDG_DATA_DIRS fix
- `home/modules/neovim.nix` - Lualine separator string escaping
- `modules/core/base-configuration.nix` - Git safe directory for root

Version: 1.0.0 → 1.0.1

---

## [1.0.0] - 03/02/2026 🎉

**PRODUCTION READY MILESTONE** - First stable release with comprehensive encryption, multi-device support, and production-grade security.

### Added
- **LUKS + BTRFS Encryption Support**: Full disk encryption with TPM2 auto-unlock and password fallback
  - LUKS encryption modules with TPM2 integration (`modules/security/luks-encryption.nix`)
  - BTRFS filesystem with subvolumes, compression, and snapshots (`modules/filesystem/btrfs.nix`)
  - BTRFS layout presets for laptop and devtower configurations (`modules/filesystem/btrfs-layouts.nix`)
  - zram compressed swap support (no swap partition needed) (`modules/filesystem/zram.nix`)
  - Automatic LUKS header backups for disaster recovery
  - TRIM support for SSD performance with encryption

- **Comprehensive Installation Guide**: Production-ready installation documentation
  - Device-specific instructions for laptop-intel, framework, and devtower (`docs/INSTALLATION.md`)
  - Side-by-side comparison: Standard (ext4) vs LUKS+BTRFS installation methods
  - Multi-drive setup guide for devtower (OS, home, and media drives)
  - TPM2 auto-unlock configuration guide
  - BTRFS snapshot management and rollback procedures
  - Staged installation workflow (6 stages from minimal to full)
  - Comprehensive troubleshooting section
  - Installation checklist for tracking progress

- **Security Modules**: Production-grade security tooling
  - Encryption tools suite with GPG, VeraCrypt, 7-Zip, gocryptfs (`modules/security/encryption-tools.nix`)
  - Folder-based encryption with EncFS and CryFS (`modules/security/folder-encryption.nix`)
  - Hardened SSH daemon configuration (`modules/security/ssh-daemon.nix`)
  - Security implementation documentation (`SECURITY-IMPLEMENTATION-SUMMARY.md`)
  - Encryption guide for end-users (`docs/ENCRYPTION-GUIDE.md`)

- **Rust Storage Management Tools**: CLI utilities for managing encrypted storage
  - `btrfs-manage`: BTRFS pool creation, snapshot management, and scrubbing
  - `luks-manage`: LUKS container management and key rotation
  - `tpm-manage`: TPM2 enrollment and key management
  - `vault-manage`: HashiCorp Vault integration for secrets storage

- **Remote Desktop Infrastructure** (ready to enable):
  - Wireguard + Defguard + RustDesk remote desktop setup (`modules/network/remote-desktop.nix`)
  - 2FA authentication gateway via Defguard
  - Zero-trust remote access over Wireguard VPN
  - Firewall rules scoped to Wireguard interface only
  - Documentation for enabling remote desktop features

- **Multi-Device Support**: Enhanced device-specific configurations
  - Device-specific BTRFS layouts (single-drive laptop vs multi-drive devtower)
  - Per-device encryption settings with hardware-appropriate defaults
  - GPU-specific creative software configurations
  - RAM-appropriate zram swap sizing

### Changed
- **Updated INSTALLATION.md**: Integrated encryption options throughout installation workflow
- **Enhanced configuration-full.nix**: Added commented imports for all new security and filesystem modules
- **Improved remote-desktop.nix**: Added future Wireguard/Defguard/RustDesk setup alongside existing Tailscale
- **Updated flake inputs**: Added dependencies for new Rust storage management tools

### Removed
- **Deleted fuzzing workflow**: Removed `.github/workflows/fuzzing.yml` (not applicable to NixOS configs)

### Security
- ✅ Full disk encryption with LUKS2
- ✅ TPM2 integration for auto-unlock with password fallback
- ✅ BTRFS with transparent compression (zstd)
- ✅ Automatic snapshots for system rollback
- ✅ Hardware-appropriate security defaults per device
- ✅ Zero-trust remote desktop architecture (Wireguard + 2FA)

### Breaking Changes
- None - all encryption and security features are opt-in
- Existing configurations continue to work without modification
- New installations can choose Standard or LUKS+BTRFS at install time

### Migration Notes
- **New installations**: Choose LUKS+BTRFS during initial setup for full encryption
- **Existing systems**: Can migrate to encryption by backing up, repartitioning, and restoring
- **Standard installations**: Continue to work as-is with no changes required

### Version Significance
This 1.0.0 release marks the configuration as **production-ready** with:
- ✅ Comprehensive security features (encryption, TPM2, hardening)
- ✅ Multi-device support (laptop-intel, framework, devtower)
- ✅ Complete installation documentation
- ✅ Disaster recovery capabilities (snapshots, LUKS header backups)
- ✅ Professional remote desktop infrastructure (ready to enable)

---

## [0.12.0] - 30/01/2026

### Added
- Native Nix package for Claude Code via `claude-code-nix` flake input
- Automatic hourly updates for Claude Code through Nix package management
- Nixpkgs overlay to provide `pkgs.claude-code` across all modules

### Changed
- Replaced curl-based Claude Code installation with native Nix package
- Removed `.local/bin` PATH addition from shell configuration (no longer needed)
- Updated documentation in `nix-settings.nix` to reflect native package installation

### Removed
- Manual PATH configuration for Claude Code installation directory

---

## [0.10.0] - 30/01/2026

### Added
- Python 3.14 as default Python version for new development projects
- Python 3.13 maintained for legacy project support
- Complete package management tooling (pip, virtualenv) for both Python versions
- Seamless integration with UV package manager for fast dependency installation

### Changed
- Updated development environment to support latest Python 3.14 features
- Dual Python version support enables smooth migration path from legacy to modern Python

---

## [0.9.2] - 30/01/2026

### Fixed
- Hyprland configuration syntax errors across all device configs (laptop-intel, framework, devtower)
- Converted deprecated colon syntax to new nested block syntax for decoration settings
- Fixed animation bezier definitions using correct top-level `bezier` keyword
- Prevents Hyprland boot errors due to deprecated syntax

### Changed
- Added explicit monitor configuration for laptop-intel (1920x1080@60 on eDP-1)
- Migrated `decoration:blur:size` syntax to nested `decoration { blur { size } }` blocks
- Migrated `animations:bezier` to top-level `bezier` declarations

---

## [0.9.1] - 30/01/2026

### Fixed
- Home Manager file collision errors during `nixos-rebuild switch`
- Comprehensive legacy dotfile cleanup system backs up 40+ conflicting files before Home Manager activation
- Automatic one-time cleanup prevents mimeapps.list and other file conflicts

### Added
- `home/modules/legacy-cleanup.nix` - Modular legacy file backup and removal system
- `docs/LEGACY-FILE-CLEANUP.md` - User guide for backup and restoration
- `docs/LEGACY-CLEANUP-IMPLEMENTATION.md` - Technical implementation details

### Changed
- Refactored `home/stages/base.nix` - Replaced inline backup script with modular legacy-cleanup import
- Removed inline mimeapps.list cleanup from `home/stages/desktop.nix` (now handled by module)

---

## [0.9.0] - 29/01/2026

### Added
- Tailscale VPN service for secure mesh networking across devices
- Remmina remote desktop client for VNC/RDP connections to client computers
- Firewall rules for Tailscale traffic (trusted interface)
- Optional x11vnc server configuration for incoming remote connections
- Comprehensive setup guide: `docs/TAILSCALE-REMMINA-SETUP.md`

### Technical Details
- Tailscale service enabled with automatic network-online dependency
- Firewall configured with `checkReversePath = "loose"` for Tailscale
- Remmina installed with VNC, RDP, and SSH protocol support
- x11vnc server configuration provided (commented out by default for security)
- VNC firewall rules configured to only allow Tailscale interface connections
- Deployed across all hosts: laptop-intel, framework, devtower

---

## [0.8.0] - 29/01/2026

### Added
- NVM (Node Version Manager) integration in zsh shell configuration
- Auto-initialisation of NVM in shell sessions via `home/modules/shell.nix`
- Support for XDG-compliant NVM directory configuration

### Technical Details
- NVM_DIR automatically set to `~/.nvm` or `$XDG_CONFIG_HOME/nvm`
- NVM script sourced on shell initialisation if present
- Proper Nix escaping for shell variables in Home Manager configuration

---

## [0.7.1] - 29/01/2026

### Fixed
- Fixed duplicate `decoration` blocks in Hyprland device-specific configurations causing boot errors
- Converted nested decoration/animation blocks to direct property overrides using colon syntax
- Applied fix to laptop-intel.conf, framework.conf, and devtower.conf

### Changed
- Replaced `decoration { blur { ... } }` syntax with `decoration:blur:property = value` syntax
- Replaced `animations { ... }` block in devtower.conf with individual animation property overrides

---

## [0.7.0] - 29/01/2026

### Added
- Progressive staged installation with Home Manager integration across all 6 stages
- Greetd display manager for lightweight Wayland-native session management
- UEFI boot order management with efibootmgr package
- Modular Hyprland configuration split into separate .conf files

### Changed
- Switched Hyprland configuration from Nix expressions to native .conf format
- Replaced LightDM display manager with greetd for better Wayland support
- Integrated Home Manager into desktop stage configuration

### Fixed
- Improved Hyprland startup performance by eliminating Nix evaluation overhead

---

## [0.6.7] - 28/01/2026

### Fixed
- Removed duplicate xdg-desktop-portal-hyprland declaration

---

## [0.6.6] - 28/01/2026

### Fixed
- Resolved systemd service symlink collision in Hyprland module

---

## [0.6.5] - 28/01/2026

### Changed
- Updated deprecated nix.gc options to new syntax

### Fixed
- Resolved dependency errors in Nix configuration
- Fixed package dependency resolution issues

---

## [0.6.4] - 27/01/2026

### Fixed
- Corrected noto-fonts-cjk package name in Hyprland module
- Replaced invalid programs.ssh options with system-level SSH configuration
- Blacklisted rtsx_pci kernel modules to prevent 90-second boot hang on laptop-intel
- Updated hardware configuration for better hardware compatibility

---

## [0.6.3] - 27/01/2026

### Added
- Flake.lock file for reproducible builds (then removed from version control)

### Changed
- Added flake.lock to .gitignore for user-specific lock files

---

## [0.6.2] - 27/01/2026

### Fixed
- Resolved duplicate environment.systemPackages declarations in storage modules
- Updated ZFS module configuration for NixOS compatibility
- Fixed syntax errors in storage module declarations

---

## [0.6.1] - 27/01/2026

### Added
- Minimal installation configuration for bare-bones NixOS deployment
- Minimal installation documentation guide
- Zsh shell enabled in minimal installation
- Device-specific SSH keys added to configuration

### Changed
- Removed problematic packages from base configuration for installation compatibility
- Commented out unused SSH keys until installation completion

---

## [0.6.0] - 27/01/2026

### Added
- Documentation consolidation: Created central hub with 9 active documentation files
- Staged installation system: 6 progressive stages to avoid tmpfs issues
- Multi-device support: Configurations for laptop-intel, framework, and devtower (18 total)
- Affinity Apps integration: Designer, Photo, and Publisher via affinity-nix flake
- Storage modules in Stage 1 (Minimal): Restic, ZFS, and RAID management
- VPN and malware scanner in Stage 6 (Full): Mullvad WireGuard and ClamAV

### Changed
- Moved 20 legacy documentation files to `docs/archive/` for historical reference
- Enabled Hyprland and Affinity Apps inputs in flake.nix
- Updated README.md to focus on staged installation approach
- Enhanced modules/software/creative.nix with Affinity Apps package

### Deprecated
- Direct full configuration installation (still available but not recommended)

---

## [0.5.10] - 25/01/2026

### Fixed
- Temporarily disabled Affinity Apps module for NixOS installation compatibility
- Fixed WireGuard module import structure by moving imports to top level
- Escaped empty strings in Neovim lualine configuration
- Removed duplicate zsh initExtra and Ubuntu-specific configuration
- Fixed sessionPath usage in Home Manager configuration
- Corrected Ubuntu font family name in configuration

---

## [0.5.0] - 25/01/2026

### Added
- Phase 6: Mullvad WireGuard VPN with multi-hop routing, kill switch, and split tunnelling
- Phase 7: Multi-engine malware scanner with ClamAV and fuzzing infrastructure
- Phase 8: Storage management with Restic backups, ZFS, and RAID support
- GitHub Actions workflows for NixOS configuration validation
- OpenRGB hardware control for RGB lighting management
- Comprehensive task automation with justfile
- Five new Rust CLI tools: wireguard-helper, malware-scanner, storage-manager components

### Changed
- Enhanced secrets-verify and agenix-helper with validation and error handling
- Updated package lists and module imports across configurations

---

## [0.4.0] - 24/01/2026

### Added
- Phase 2: Per-device secrets management with zero-trust architecture
- Two Rust CLI tools: secrets-verify and agenix-helper
- Auto-generated SSH configuration per device
- Two-tier security: passphrase for servers, none for GitHub keys
- Comprehensive secrets management documentation

### Changed
- Migrated to per-device SSH keys (not shared between devices)
- Enhanced flake.nix with Rust tooling development shell

---

## [0.3.0] - 24/01/2026

### Added
- Phase 4: Home Manager integration for declarative user environment
- Modular Hyprland configuration with separate .conf files
- Full Neovim IDE-like configuration with LSP and autocomplete
- DaVinci Resolve AMD GPU support for video editing
- Multi-account git configuration with conditional includes
- Complete Zed IDE configuration and settings

### Changed
- Integrated Home Manager into all host configurations
- Restructured dotfiles into Home Manager modules

### Removed
- Old standalone dotfiles (migrated to Home Manager)

---

## [0.2.0] - 24/01/2026

### Added
- Phase 1: Modular NixOS foundation with reusable module system
- Multi-device support for laptop-intel, framework, and devtower
- Core modules: base-configuration, common, users, nix-settings
- Hardware modules: intel-laptop, amd-laptop, amd-desktop, go-xlr
- Hyprland Wayland compositor desktop module
- Flake-based configuration with locked dependencies

---

## [0.1.0] - 14-20/01/2026

### Added
- Comprehensive Zed IDE configuration with language servers
- Multi-account git setup with conditional includes for 3 GitHub accounts
- Cross-platform installation wizard and verification script
- Linter configurations: EditorConfig, ESLint, Prettier, Ruff, Markdownlint
- Task automation with justfile
- Language server support for Python, TypeScript, Rust, Markdown, PHP

---

## [0.0.1] - 14/01/2026

### Added
- Initial repository with basic README

---

## Release Notes

### Versioning

This project uses [Semantic Versioning](https://semver.org/):
- **MAJOR**: Breaking changes (incompatible API changes)
- **MINOR**: New features (backwards compatible)
- **PATCH**: Bug fixes (backwards compatible)

Pre-1.0 versions (0.x.x) indicate development phase where breaking changes may occur in minor versions.
