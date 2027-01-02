# Changelog

**Last Updated**: 02/01/2027
**Version**: 3.0.1
**Maintained By**: Development Team
**Language**: British English (en_GB)
**Timezone**: Europe/London

---

## Table of Contents

- [Unreleased](#unreleased)
- [3.0.1 - 02/01/2027](#301---02012027)
- [3.0.0 - 31/12/2026](#300---31122026)
- [2.0.0 - 31/12/2026](#200---31122026)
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

---

## [3.0.1] - 02/01/2027

### Fixed
- **Meeting and D&D recording** (`just meeting`, `just dnd`): recordings stopped at once with ffmpeg 9, which no longer accepts `-thread_queue_size` on inputs. `meeting-notes` no longer passes it

---

## [3.0.0] - 31/12/2026

One of the four GitHub accounts is no longer used, so its SSH keys and Git identity are gone from every device.

### Breaking changes
- **GitHub account removed**: its SSH host names no longer exist and its repository folder no longer sets a Git identity. Clones that still use them cannot fetch or push until their remote is changed. The personal, syntek and premier accounts are unaffected

### Removed
- The account's encrypted SSH keys for laptop-intel and devtower-intel, with their agenix declarations
- Its SSH host entries, including the short alias kept for older clones
- Its Git identity file, directory rules and `~/Repos` folder
- Its steps in `docs/SECRETS.md` and `docs/INSTALL-INTEL-MANUALLY.md`

### Changed
- **`secrets-verify` 0.3.0** checks the three remaining GitHub accounts
- **`agenix-helper` 0.1.2** lists the current accounts in its README

---

## [2.0.0] - 31/12/2026

A new main desktop (devtower-intel), laptop-intel as its thin client, one shared workspace map, local AI models, hardened SSH and encrypted data drives. This section describes the net result of the work since 1.5.0, not each step on the way.

### Breaking changes
- **Workspaces and keybinds**: every Hyprland device now uses the same 50 workspaces. `SUPER + SHIFT + number` switches to workspaces 11-20 instead of moving a window, and `SUPER + .` followed by a number moves it. Relearn the map with `SUPER + /` (`config/hypr/KEYBINDS.md`)
- **`/tmp` subvolume**: apply this release first with `just rebuild --boot` and a reboot, because `/tmp` moves to its own `@tmp` btrfs subvolume, which is created automatically
- **SSH logins** (full stages): password and root login are refused. Install a key on each machine before rebuilding it
- **Tailscale**: devices on the tailnet reach only ports opened in the NixOS firewall or listed in `networking.tailnetFirewall`, and receiving files with Taildrop no longer works
- **Removed applications**: move anything still kept in Affinity, Obsidian, Discord or Claws Mail; Thunar is replaced by Yazi. laptop-intel also loses its office and creative apps
- **Mail**: Claws Mail accounts are not carried over; set the accounts up for aerc (`docs/EMAIL.md`)
- **Secrets**: devtower-intel's user key is the master editing key and an offline recovery key is its backup. The laptop's user key now opens only laptop-intel's secrets
- **`just add-server` is broken**: it and `agenix-helper add-server` never encrypt and discard the generated keys. Follow the manual steps in `docs/SECRETS.md`
- **LUKS recipes**: `just enroll-tpm2`, `test-luks-passphrase`, `setup-tpm2` and `backup-luks-headers` take a LUKS UUID and refuse `/dev/sdX` names. Delete `preLVM` from any host that still sets it
- **New Git repositories use SHA-256**: use `git init-remote <url> [dir]` when the repository has a remote, so that the object formats match
- **Browser downloads** always go to `~/Downloads`, where the download sorter scans them and renames them to kebab case. Use Save As for another folder
- **Claude Code**: Claude-in-Chrome is denied in favour of the DevTools MCP servers, and the Syntek, D&D and plugin-dev plugins are off by default
- **Neovim**: signature help moved from `<C-k>` to `<leader>k`, and `SUPER + SHIFT + Return` opens the nix-config layout. Plain Neovim is on `SUPER + ALT + Return`
- **Dev shell**: entering it no longer builds the Rust tools; run `just build-rust` for a local build
- **JACK applications** must be started with `pw-jack`

### Added

**Hosts**
- **devtower-intel**: the devtower stages on the current Intel and NVIDIA desktop, with three monitors, encrypted drives, its own dashboard and apps opened at login
- **Laptop as a thin client** (`docs/LAPTOP-TUNNEL.md`): laptop-intel reaches the desktop over its own split WireGuard tunnel, with `ssh devtower`, the data drive at `~/devtower`, forwarded dev server ports and Zed remote projects
- **USB devices over the tunnel**: `usb-share` lends a device plugged into the laptop to the desktop, with no new firewall port
- **Work Mac** (`work-mac`, `docs/MACOS.md`): a nix-darwin configuration with AeroSpace tiling on Hyprland's binds, applied with `just rebuild-mac`. Only evaluated so far, not yet run on a Mac

**Desktop**
- **App launcher keys**: `SUPER + A`, then one key, opens an app on its own workspace; `SHIFT` opens the matching Craft app
- **Workspace navigation**: `SUPER + G` goes to any workspace, `SUPER + comma` moves the focused one to another monitor, and number binds also work on the numpad
- **Yazi file manager** on `SUPER + F`, also used as the Open/Save dialog; udiskie mounts removable drives
- **Download sorter** (`docs/DOWNLOAD-SORTER.md`): scans settled downloads with ClamAV, renames them and keeps a history. Moving files by rule is optional and off
- **Craft apps**: the ArtCraft suite on creative and full stages, with their command-line tools; `just update-craft` bumps them
- **Replit desktop app and phone mirroring** with scrcpy, both on `SUPER + A` keys
- **System monitors**: btop on `SUPER + M` with htop moved to `SUPER + SHIFT + M`, nvtop on hosts with a GPU, and `SUPER + Escape` to restore the dashboard on laptop-intel and devtower-intel
- **Hot-desk monitor** on laptop-intel and framework, matched by model so any desk's unit works
- **Selawik font**, aliased to Segoe UI, and xclip for XWayland apps

**Mail and calendar**
- **aerc** on `SUPER + E` (`docs/EMAIL.md`): business mailboxes with a password per device, and OAuth2 through oama for the other accounts
- **Terminal calendar** on devtower-intel (`docs/CALENDAR.md`): khal on `SUPER + SHIFT + C`, synchronised every five minutes

**Storage and backup**
- **Encrypted drives on devtower-intel**: separate LUKS2 drives for `/home` and for Docker, virtual machines, client servers and models, unlocked by TPM2 with a passphrase fallback, and a VeraCrypt data drive with a nightly mirror that keeps 30 days of history
- **Phone backup** (`docs/PHONE-PHOTO-SYNC.md`): the phone's shared storage goes to devtower-intel every Sunday and Wednesday over a dedicated WireGuard tunnel, with a documented restore
- **Disk health** on every NixOS host (`docs/DISK-HEALTH.md`): scheduled self-tests, alerts, and `just disk-health`, `disk-test` and `disk-detail`
- **Disk space prevention** on devtower-intel (`docs/DISK-PREVENTION.md`): early garbage collection, Docker cache and log limits, and Cargo output outside repositories
- **Client server deployments**: `just deploy-client` builds into a separate Nix store on an encrypted drive

**AI agents**
- **Agent CLIs**: Codex, Antigravity, OpenCode and Perplexity beside Claude Code
- **Shared MCP servers** (`docs/SHARED-MCP.md`): one inventory for every client, now with Scrapling, Playwright, code-review-graph, graphify, Blender and browser DevTools, plus DaVinci Resolve for Claude Code. Most load only in projects that ask for them (`just mcp-project`)
- **Local models on devtower-intel** (`docs/LOCAL-LLM.md`): llama.cpp with CUDA behind llama-swap, controlled with `just llama-*` and measured with `just llm-session` and `just llm-bench`
- **Shared agent rules**: `AGENTS.md`, notes on the Nix source policy and terminal tools, the TypeSafe skill with `just jev`, and language servers for Claude Code and OpenCode

**Development**
- **Neovim layouts**: `dev-layout --nvim` builds the same layouts as Zed, and layout keys focus an open layout instead of starting a second
- **Languages in both editors**: Swift, Kotlin, Slint, Docker, GraphQL, Prisma, PostgreSQL, Kubernetes, Helm, Quadlet, Django and log files
- **SQL viewers**: DBeaver on workspace 44, lazysql, and vim-dadbod in Neovim (`<leader>d`)
- **Containers and brokers**: Podman beside Docker, Kubernetes tools, and command-line tools for Redis, Kafka and RabbitMQ, with no services enabled
- **Mobile testing**: `adb`, `fastboot`, an `android-emulator` command, and iPhone tools
- **DDEV HTTPS trust** (`docs/DDEV-HTTPS.md`): `just ddev-ca` creates one mkcert CA per machine, trusted by the system and every browser
- **tmux on every host**: interactive `ssh` logins attach to a `main` session on the far end. Bypass it with `command ssh`
- **Update checks**: `just check-updates`, `just preview-update` and `just diff-nvd` show what an update would change before it is applied
- **More command-line tools**, including Snyk, Context7, grype, wrangler, Ansible, vhs, hyperfine, bun and `just aws` for SSO logins
- **Global EditorConfig**: `linters/.editorconfig` is installed as `~/.editorconfig`, and projects can override it

**Media**
- **Meeting notes** (`docs/MEETING-NOTES.md`): `just meeting` records, transcribes and writes notes with action points on devtower-intel; `just dnd` does the same for in-person D&D sessions on laptop-intel
- **WhisperFlow dictation and WhisperX transcription**, with WhisperFlow's interface translated into English
- **Creative tools**: MakeMKV, HandBrake, Rhubarb Lip Sync, espeak-ng, OpenSCAD and OrcaSlicer

**Hardware and network**
- **Keychron keyboards and mice** (`docs/KEYCHRON.md`) work from the boot menu and LUKS prompt onwards
- **GoXLR and printer** on devtower-intel: the GoXLR Mini starts with the session, and the HP DeskJet is a driverless local queue
- **Stress and speed tests**: `just stresstest`, a rescue ISO (`just build-stresstest-iso`) and `just speedtest`
- **rEFInd boot menu** on devtower-intel's full stage, started through systemd-boot, which remains the fallback
- **Server access**: a split-tunnel admin VPN (`docs/DESKTOP-CONNECTIVITY.md`), and per-device server login keys (`modules/core/server-ssh-keys.nix`)

### Changed

**Desktop**
- **Hyprland comes from nixpkgs**, so it shares glibc and Mesa with the system; the mismatch had stopped it from starting
- **Brave opens links on devtower-intel**; Zen stays the default elsewhere. Audio, images and video open in Amberol, imv and mpv on every device
- **Browser policies on every desktop stage**: they now come from the browser packages, and all four browsers use the local Squid proxy. Zen, Brave and Firefox layout settings now take effect

**Rust tools**
- **Separate versions**: each crate now has its own version and changelog (`rust/<crate>/CHANGELOG.md`). `just versions` lists them and `just check-versions` catches mismatches
- **Versioning rule**: every change now needs a version bump and changelog entry in the same commit (`.claude/CLAUDE.md`)
- **`malware-scanner` uses yara-x**, VirusTotal's Rust engine, instead of regex matching
- **Cargo subcommands** such as cargo-deny, cargo-nextest and cargo-fuzz come from Nix, with cargo-xwin, cargo-zigbuild and Wine for cross-OS builds
- **Workspace dependencies** moved to their latest releases, with Clippy clean under `-D warnings`

**System**
- **Resource limits**: heavy jobs run in a shared slice with memory and CPU ceilings (`docs/MEDIA-WORKLOADS.md`), Nix builds yield to the desktop, and zram is on at every stage
- **Nix clean-up** keeps the newest five system and Home Manager generations, with no age rule
- **Backup retention defaults** are 7 daily, 5 weekly, 12 monthly and 7 yearly
- **Flake inputs updated** to December 2026 (nixpkgs of 28/12/2026), with Node.js 26 LTS as the system Node

**Development and secrets**
- **Neovim panels** match Zed's docks, terminals open as tabs and each coding agent has a toggle (`docs/NEOVIM-SETUP.md`)
- **Claude Code settings** are shared from `config/claude/settings-base.json`, and Codex, OpenCode and Antigravity receive the same global instructions
- **`just rekey-secrets`** rekeys only files whose recipients changed and lists the ones it cannot open, instead of stopping at the first
- **`just edit-secret`** opens restricted nano in the same terminal; set `SECRET_EDITOR` to use another editor

### Removed
- **Affinity apps**, with the `affinity-nix` input and the `SUPER + D/P/B` keybinds; they were unused and no longer built
- **Obsidian, Discord, Thunar and Claws Mail**, and the unused rclone Google Drive module (`home/modules/cloud.nix`)
- **Office suite, GIMP, Inkscape and Krita on laptop-intel**. Other hosts can opt out with `software.office.enable` and `software.media.extras.enable`

### Fixed
- **Malware scanner false alarms**: low-confidence matches are logged as `Suspicious` rather than as threats, and updated YARA rules now reach the running system
- **Malware scanning on laptop-intel**: the boot scan and real-time monitor, off in 1.5.0, are on again. The scan runs in the background and cannot block boot
- **`just check`** evaluates hosts one at a time under a memory cap, and accepts host names
- **Dev shell start-up** no longer stalls direnv and Zed, and evaluating the flake no longer copies 2.5 GB of fuzzing build files into the store
- **GitHub SSH aliases** resolve on NixOS with pinned host keys, and `secrets-verify` checks the key names that agenix deploys
- **`dev-layout`** is now installed, so its keybinds work
- **Claude Code hook timeouts** are given in seconds, as Claude Code expects, instead of milliseconds
- **Python browser tools**: the wrapped `uv` holds Playwright and Patchright to versions that match the installed browsers

### Security
- **Hardened SSH** on full stages: keys only, fail2ban, and ed25519 and ML-DSA host keys. devtower-intel accepts SSH only through its WireGuard tunnels
- **System hardening** (`docs/SECURITY-HARDENING.md`): kernel sysctls, AIDE integrity checks (`just aide-check`) and scheduled vulnerability scans (`just vuln-scan`)
- **Downloads**: ClamAV scans files on opening and quarantines detections. Files too large to scan whole are unpacked or held until `just approve-download`
- **Encrypted folders**: gocryptfs vaults and the encryption tools are enabled on full stages
- **LUKS recovery**: age-encrypted header backups on a USB stick (`just luks-backup-usb`, `just luks-header-verify`) and passphrase copies in agenix
- **AI agents**: each MCP server receives only the keys it needs, Claude Code asks before force pushes and cannot skip Git hooks, and local models are pinned, checksummed and sandboxed
- **GNOME Keyring** unlocks at login, so apps can store sign-ins there instead of in plaintext files

Version: 1.5.0 → 2.0.0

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

### Also in this release (documented later, 31/12/2026)

Changes made between 1.4.0 and 1.5.0 that were not recorded at the time.

**Added**
- **Browser accountability**: Brave, LibreWolf, Firefox Developer Edition and Zen are locked by policy to a local Squid proxy, with QUIC blocked. On laptop-intel, `squid-digest` adds a weekly digest, blocklist refresh and tamper checks
- **Declarative Claude Code** (`home/modules/claude.nix`): settings, hooks, status line and MCP servers, with tokens from a per-device agenix secret
- **Shared language servers**: Zed and Neovim run the same Nix-installed servers, including for PHP/Laravel, Django, htmx, TeX and Terraform. TeX Live is installed in full
- **`dev-layout`**: new Rust crate that arranges a Zed and terminal layout. `SUPER + SHIFT + Z` opens nix-config and `SUPER + CTRL + Z` picks a project
- **Workspace 1 dashboard** on laptop-intel, opened at login with the keybind cheatsheet and htop
- **Session controls**: `SUPER + CTRL + L/S/Q` and `just lock`, `just sleep` and `just logout`. Sleep refuses to suspend if the lock screen does not appear
- **Claws Mail** on workspace 6, with accounts set up in the application
- **Public Wi-Fi profile** (`modules/network/wifi-profiles.nix`) with its passphrase in agenix and a random MAC address; `just wifi` picks a saved profile
- **Network toolkit** on every host (`modules/software/networking.nix`): DNS, path, HTTP, packet capture and load-testing tools
- **Development tools**: fnm (replacing NVM), PHP, Composer, MariaDB, Terraform, OpenTofu, AWS CLI, Stripe CLI, opengrep, cosign, pandoc, mkcert and others
- **AWS configuration from agenix**: `~/.aws/config` links to a decrypted secret, so new profiles are added by editing the secret
- **Design fonts**: Inter, Montserrat and Poppins. Web fonts are hidden from fontconfig because XeLaTeX cannot embed them
- **Encryption and filesystem modules on laptop-intel**: LUKS with TPM2 unlock and password fallback, btrfs scrub and snapshots, and zram swap
- **`--boot` for `just rebuild` and `just rebuild-host`**, which applies the configuration at the next boot

**Changed**
- **Hyprland configuration in Lua**: the `.conf` files became numbered Lua modules for Hyprland 0.56, which had been ignoring them
- **Workspace map and keybinds** (breaking): development on 2-5, mail on 6, browsers on 7, with application launchers, arrow-key navigation and `SUPER + /` for help
- **Zen is the default browser**, replacing LibreWolf, with Brave Search and Startpage as the search engines
- **Rust toolchain through rustup** (breaking): run `rustup default stable && rustup component add rust-analyzer` after the first rebuild
- **Neovim formatting and keys** (breaking): conform formats on save. Format moved to `<leader>cf` and the diagnostics float to `<leader>ld`
- **Mullvad exits in the UK** (breaking): rotation picks a two-hop route and `just vpn-rotate` needs no arguments. `wireguard-helper set-exit` and `just vpn-set-exit` are gone; `just vpn-kill` is new
- **Mullvad VPN and its kill switch off on laptop-intel** (breaking) until the subscription is renewed, because a dead tunnel broke all DNS lookups
- **Malware boot scan and real-time monitoring off on laptop-intel** (breaking): the boot scan could hold up the login screen
- **Generation clean-up** keeps the three newest generations and removes others after 90 days
- **No default Git identity** (breaking): repositories outside the per-directory includes need their own `git config`
- **framework and devtower aligned with laptop-intel**: LUKS with TPM2, btrfs, zram and matching secret declarations
- **Flake inputs updated**, most recently on 18/08/2026. Home Manager backs up conflicting files as `.hm-backup` instead of stopping the rebuild
- **Google Drive mounts off** until rclone is configured

**Removed**
- **Firefox, Google Chrome and Chromium** (breaking); Zen, Brave, LibreWolf and Firefox Developer Edition remain

**Fixed**
- **Laptop suspended without locking**: hypridle never started, and hyprlock lacked the PAM service it needs to accept a password
- **`just edit-secret` and `just rekey-secrets`**: agenix is installed and `agenix-helper` passes the dedicated key
- **Rust tools**: `wireguard-helper` supports Mullvad's current relay API, `malware-scanner` finds ClamAV and its YARA rules, and `tpm-manage enrolled-devices` detects enrolled devices
- **Neovim start-up**: a removed nvim-treesitter module stopped `init.lua` part-way, so most plugins and keymaps never loaded
- **Desktop and shell**: the kitty theme is restored, deprecated Hyprland options are replaced, direnv loads in the development stage, and `~/.local/bin` and `~/.cargo/bin` are on PATH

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

The repository and each Rust crate are versioned separately: the repository in `VERSION`, each crate in its `Cargo.toml` with its own `rust/<crate>/CHANGELOG.md`. Crates at 0.x follow Cargo's convention: 0.Y for breaking changes, 0.y.Z for everything compatible, features included. `just versions` lists them all.
