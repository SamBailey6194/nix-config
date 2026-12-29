# Work Mac (`work-mac`)

Configuration for an employer-issued Apple silicon MacBook, using
[nix-darwin](https://github.com/nix-darwin/nix-darwin) and Home Manager.
Bare minimum: development, browsers, Microsoft 365 and Replit. The only GitHub
account on it is Premier.

| Part | Where | What |
|------|-------|------|
| System, apps | `hosts/work-mac/default.nix` | Microsoft 365, Teams, Replit, Xcode, WireGuard, browsers, fonts, SSH, Touch ID for sudo, macOS settings |
| Tiling | `hosts/work-mac/aerospace.nix` | AeroSpace keys, gaps and which app opens on which workspace |
| User | `home/work-mac.nix` | zsh, kitty, tmux, Git (Premier account), Zed, Neovim, direnv, Node, Python, Rust, database clients (psql, mariadb, sqlite3) and lazysql |

The shell, kitty, tmux, Git, Zed and Neovim modules are the ones the NixOS
machines use, so a change there reaches the Mac too.

## Before you start

- Ask IT whether you may install Nix and Homebrew, and use your own
  browsers. You need an administrator account.
- Delete from `homebrew.casks` anything IT already installs (often Office and
  Teams).
- Set `username` in `hosts/work-mac/default.nix` to the output of `whoami` on
  the Mac. It is `sam-mac` until then.

## Install

1. Install Nix with the [Lix installer](https://lix.systems/install/), which
   nix-darwin recommends because it can uninstall itself. nix-darwin manages
   Nix from then on.

2. Clone over HTTPS (no SSH key needed yet). macOS offers to install the
   command line tools the first time `git` runs; accept.

   ```bash
   mkdir -p ~/Repos/personal && cd ~/Repos/personal
   git clone https://github.com/SamBailey6194/nix-config.git && cd nix-config
   ```

3. Set `username`, then do the first rebuild **without Homebrew installed**.
   It applies everything except the apps and says Homebrew was skipped.

   ```bash
   sudo nix --extra-experimental-features 'nix-command flakes' \
     run .#darwin-rebuild -- switch --flake .#work-mac
   ```

   If it stops over an existing file in `/etc`, rename that file as the message
   says and run it again.

4. Sign in to the App Store, open a new terminal, then install
   [Homebrew](https://brew.sh) and the apps. Xcode is a large download.
   `GIT_DEFAULT_HASH` is needed because this setup makes new Git repositories
   SHA-256, which Homebrew's installer cannot fetch into.

   ```bash
   GIT_DEFAULT_HASH=sha1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   just rebuild-mac
   ```

   If Xcode fails (for example, IT blocks the App Store), the rebuild stops
   there. Remove the `masApps` lines, install those apps another way and rebuild.

5. Finish Xcode's setup:

   ```bash
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -license accept
   sudo xcodebuild -runFirstLaunch
   rustup default stable
   ```

6. Create the GitHub key and add the `.pub` file to the Premier account. The
   test should greet `Sam-Premier`.

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/github-work-mac-premier
   ssh -T git@github.com
   ```

   Then allow AeroSpace under System Settings > Privacy & Security >
   Accessibility (it may ask again after an update), sign in to Microsoft 365 and
   Replit, and choose the default browser in System Settings.

## `ssh devtower`

The Mac reaches devtower-intel over its own WireGuard tunnel, like the laptop
([LAPTOP-TUNNEL.md](LAPTOP-TUNNEL.md)) but with SSH only. SSH lands in the
shared tmux session, and Zed lists devtower under "Open Remote".

This links an employer-managed machine to your home PC: whoever controls the Mac
could use an open session. Ask IT first, as many employers forbid it.

| | Mac | devtower-intel |
|-|-----|----------------|
| Address | `10.202.0.2` | `10.202.0.1`, only TCP 22 open |
| Port | - | UDP 51823 |
| Keys | WireGuard app, `~/.ssh` | agenix, `hosts/devtower-intel/mac-tunnel.nix` |

1. **On the PC**, from the repo in `nix develop`, create its key and the shared
   key. Note the public key it prints.

   ```bash
   d=$(mktemp -d -p "$XDG_RUNTIME_DIR")
   (umask 077; wg genkey > "$d/desktop.key"; wg genpsk > "$d/psk.key")
   wg pubkey < "$d/desktop.key"
   TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-mac-devtower-intel-private < "$d/desktop.key"
   TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-mac-devtower-intel-psk < "$d/psk.key"
   shred -u "$d"/*.key && rmdir "$d"
   git add secrets/wireguard-mac-devtower-intel-{private,psk}.age
   ```

2. **On the router**, forward UDP 51823 to the PC, next to 51821 and 51822.

3. **On the Mac**, create the login key with a strong passphrase. In the
   WireGuard app choose "Add Empty Tunnel", which generates the Mac's key pair.

   ```bash
   ssh-keygen -t ed25519 -a 100 -f ~/.ssh/ssh-devtower-login-work-mac
   ```

4. **On the PC**, set `macPublicKey` (from the app) and `sshLoginPublicKey` (the
   `.pub` file) in `hosts/devtower-intel/mac-tunnel.nix`, then `just rebuild`.

5. **On the Mac, at home**, read the shared key over the LAN with your password:

   ```bash
   ssh -t sam-desktop@192.168.1.183 sudo cat /run/agenix/wireguard-mac-devtower-intel-psk
   ```

   Complete the tunnel in the app, keeping the `PrivateKey` it generated. Do not
   commit the endpoint: this repo is public.

   ```ini
   [Interface]
   PrivateKey = <generated by the app>
   Address = 10.202.0.2/32

   [Peer]
   PublicKey = <printed in step 1>
   PresharedKey = <shared key>
   AllowedIPs = 10.202.0.1/32
   Endpoint = <home DDNS name or IP>:51823
   PersistentKeepalive = 25
   ```

6. Activate the tunnel and run `ssh devtower`. Test it away from home (a phone
   hotspot will do), because some routers cannot reach their own public address
   from inside.

**When you return the Mac**, set both keys in `mac-tunnel.nix` back to `null`,
rebuild the PC and remove the router forward.

## Git

Every repo uses the Premier name, email and key, wherever it is cloned, so
GitHub's normal `git@github.com:` URLs work. This config repo is public and can
be pulled without an account. Commit and push changes to it from another
machine, because a commit made here would carry the Premier identity.

## Daily use

```bash
just rebuild-mac   # apply changes (on the Mac)
just check-mac     # check it still evaluates (also works on NixOS)
```

Office, Teams, Replit and the browsers update themselves; Xcode updates
through the App Store.

## Tiling with AeroSpace

Hyprland only runs on Linux. AeroSpace tiles windows on top of the normal macOS
desktop, without its animations, blur or scratchpad. **Mod is Ctrl+Option**, in
place of Super.

| Keys | Action |
|------|--------|
| Mod + Return / Z / F | kitty / Zed / Finder |
| Mod + W / Shift+W | Zen / Brave |
| Mod + E / T | Outlook / Teams |
| Mod + H J K L or arrows | Focus (add Shift to move the window) |
| Mod + 1-9, 0 | Workspace 1-10 (add Shift for 11-20) |
| Mod + . then a number | Move the window there (Shift for 11-20, Esc cancels) |
| Mod + Q / V / F11 | Close / float / full screen |
| Mod + ` (or §) | Switch split direction |
| Mod + - / = | Shrink / grow |

Apps open on fixed workspaces, numbered as on NixOS: 4 Outlook, 5 Word,
6 PowerPoint, 7 Excel, 11 Teams, 12 Zen, 13 LibreWolf, 14 Firefox Developer
Edition, 15 Brave, plus 16 Safari and 17 Xcode. If an app opens elsewhere, get
its ID from `aerospace list-apps` and correct it in `aerospace.nix`.

VoiceOver uses Ctrl+Option as well, so change `mod` if you need both.

## Browsers and Playwright

| Browser | Playwright |
|---------|------------|
| Safari | Not directly. Use Playwright's own WebKit, the closest match |
| Brave | Yes, by path (Playwright does not officially support it) |
| Firefox Developer Edition, Zen, LibreWolf | No: Playwright needs its own patched Firefox. Test these by hand |

In each project, install the browsers that match its Playwright version:

```bash
pnpm exec playwright install chromium firefox webkit
```

```ts
// playwright.config.ts
projects: [
  { name: 'webkit', use: { ...devices['Desktop Safari'] } },
  { name: 'firefox', use: { ...devices['Desktop Firefox'] } },
  {
    name: 'brave',
    use: {
      ...devices['Desktop Chrome'],
      launchOptions: {
        executablePath: '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
      },
    },
  },
],
```

To automate the real Safari, use Apple's `safaridriver` with Selenium or
WebdriverIO instead (`sudo safaridriver --enable` once).

## Not on the Mac

- **agenix secrets**, so no AWS profiles, mail accounts or API keys.
- **Browser policies, Squid and the accountability digest.** Every browser is
  unfiltered here.
- **Claude Code and the MCP servers.** Check the employer's AI policy first.
- **Containers.** Docker Desktop may need a paid licence, so use what the
  employer provides.
- Language servers set up for Linux only: laravel-ls, htmx-lsp, djls,
  pytest-language-server and quadlet-lsp. systemd-lsp is left out as well.
