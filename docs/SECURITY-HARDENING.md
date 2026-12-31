# Security hardening (Phases 1-3)

**Last Updated**: 26/12/2026
**Language**: British English (en_GB)

This document covers the security controls that a local-model (qwen via
opencode) pass started and that were then reviewed, fixed and enabled on
devtower (and so devtower-intel), laptop-intel and framework. work-mac is
nix-darwin and imports none of these modules.

Every control is built so that a failure in it can never block boot, greetd,
sshd or WireGuard: the new services are timer-, path- or manually-started,
nothing is ordered after them, and a rebuild never waits on them.

## Contents

- [Overview](#overview)
- [First rebuild checklist (devtower-intel)](#first-rebuild-checklist-devtower-intel)
- [Phase 1: hardened SSH daemon](#phase-1-hardened-ssh-daemon-securitysshdaemon)
- [Phase 2: LUKS header backups on the KEYS stick and restore test (3F)](#luks-header-backups-on-the-keys-stick-phase-2-and-restore-test-phase-3f)
- [Per-folder encryption and encryption tools](#per-folder-encryption-gocryptfs-vaults-and-encryption-tools)
- [Malware scanner](#malware-scanner-boot-scan-and-real-time-monitor)
- [Phase 3A: idle lock](#phase-3a-idle-lock)
- [Phase 3B: kernel sysctl hardening](#phase-3b-kernel-sysctl-hardening-securitykernelhardening)
- [Phase 3C: file integrity monitoring (AIDE)](#phase-3c-file-integrity-monitoring-aide)
- [Phase 3D: scheduled vulnerability scanning](#phase-3d-scheduled-vulnerability-scanning-securityvulnscan)
- [Phase 3E: Tailscale allow-list](#phase-3e-tailscale-restricted-to-an-allow-list)
- [Insecure packages](#insecure-packages-permittedinsecurepackages)
- [opencode and llama-swap timeouts](#opencode-and-llama-swap-timeouts-devtower-intel)

## Overview

| Control | Module / option | Hosts | Verify after rebuild | Main limitation |
|---|---|---|---|---|
| Hardened sshd + fail2ban | `modules/security/ssh-daemon.nix`, `security.sshDaemon.enable` | devtower(-intel), laptop-intel, framework | `sudo sshd -T -C lport=22,user=$USER,addr=10.201.0.2`; `sudo fail2ban-client status sshd` | Keys only: laptop-intel and framework have no declared authorised keys yet, so nobody can SSH *into* them |
| LUKS header backup + restore test (3F) | `modules/security/luks-backup-usb.nix`, `security.luksBackupUsb.enable` | all three | `just luks-backup-usb`, `just luks-header-verify` with the KEYS stick | Manual (age passphrase prompts); VeraCrypt data pair not covered |
| gocryptfs vaults | `modules/security/folder-encryption.nix`, `security.folderEncryption` | all three | `systemctl --user status vault-autounmount` | Use `vault-manage-simple`; the Rust `vault-manage` ignores these settings |
| Encryption tools | `modules/security/encryption-tools.nix`, `security.encryptionTools.enable` | all three | `gpg --version; age --version; tomb -h` | VeraCrypt off by default (cryptsetup opens VeraCrypt volumes) |
| SSH client `HashKnownHosts yes` | `modules/core/ssh-config.nix` | every NixOS host | `ssh -G localhost \| grep hashknownhosts` | Existing entries stay plain until `ssh-keygen -H` |
| Malware boot scan + monitor | `modules/security/malware-scanner.nix`, `security.malwareScanner` | all three | `just malware-status`; EICAR test | Alerts only; YARA confidence is fixed at 0.90 |
| Idle lock (3A) | `home/modules/hyprland.nix` (`services.hypridle`, `programs.hyprlock`) | every Hyprland host | wait 10 min or SUPER+CTRL+L | Locks only, never suspends (by design) |
| Kernel sysctls (3B) | `modules/security/kernel-hardening.nix`, `security.kernelHardening.enable` | all three | `sysctl kernel.kptr_restrict kernel.kexec_load_disabled` | kexec/BPF locks last until reboot; `perf` cannot resolve kernel symbols |
| AIDE (3C) | `modules/security/aide.nix`, `security.aide.enable` | all three | `just aide-check` twice: second run clean | Databases live on the host they protect |
| vulnix + grype (3D) | `modules/security/vuln-scan.nix`, `security.vulnScan.enable` | all three | `systemctl list-timers 'vuln-scan-*'`; `just vuln-scan` | grype is CPE-only and noisy (advisory) |
| Tailnet allow-list (3E) | `modules/network/tailscale.nix`, `networking.tailnetFirewall` | every host importing tailscale.nix | `sudo iptables -t mangle -S nixos-tailnet-in` | Taildrop receive stops working; container ports published on the host are no longer reachable from the tailnet unless listed in `allowedTCPPorts`; not enforced under nftables |
| Insecure package list | `modules/core/nix-settings.nix` | every NixOS host | `nix eval --json .#nixosConfigurations.devtower-intel.pkgs.config.permittedInsecurePackages` | Fixed version strings, updated by hand |
| opencode/llama timeouts | `home/modules/opencode.nix`, `modules/software/local-llm-models.nix` | devtower-intel | `jq '.providers["llama-cpp"].settings' ~/.config/opencode/opencode.json` | v1-style provider entries do not gain the timeouts |

## First rebuild checklist (devtower-intel)

devtower-intel is used remotely from the laptop over `wg-laptop`, and this
rebuild changes sshd, the firewall (tailnet chain) and sysctls at once. Do it
from a position where a mistake cannot lock you out.

1. **New files must be visible to the flake.** The flake is git-backed, so
   untracked files are invisible to `just rebuild`. Stage (or commit) them first:

   ```bash
   git add modules/security/{aide,kernel-hardening,luks-backup-usb,vuln-scan}.nix \
           scripts/{aide-integrity.sh,luks-backup-usb.sh,luks-header-common.sh,luks-header-verify.sh,vuln-scan.py} \
           scripts/tests/test_vuln_scan.py docs/SECURITY-HARDENING.md
   ```

2. **Keep a second SSH session open** from the laptop (`ssh devtower`) before
   switching, and leave it open until step 4 passes. Better still, switch from
   the local console.
3. **Build first, then switch:** `just build` (or `nixos-rebuild build --flake .`),
   then `just rebuild`. `just diff-nvd` shows what changes.
4. **From the laptop, in a *new* terminal** (the old session stays open):
   - `ssh devtower` logs in with the key (no password prompt).
   - `ls ~/devtower` (sshfs through the SFTP jail on 2222) lists the data drive.
   - `usb-share` still attaches a device on the desktop.
   - `ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no devtower`
     is refused.
5. **fail2ban:** `sudo fail2ban-client status sshd` shows the jail running and
   `sudo fail2ban-client get sshd ignoreip` includes `10.201.0.2/32`.
6. **sshd host keys:** `ls /etc/ssh/ssh_host_*` shows ed25519 and
   mldsa44_ed25519 only (unused RSA and ECDSA keys are removed; every client in this
   repo pins ed25519).
7. **Kernel and firewall:** `sysctl kernel.kptr_restrict kernel.sysrq`
   (2 and 176), `sudo iptables -t mangle -S nixos-tailnet-in` (RETURN rules,
   then DROP), `journalctl -u firewall -b | grep tailscale` (no "left
   unrestricted" lines). The two boot parameters (`slab_nomerge
   page_alloc.shuffle=1`) appear in `/proc/cmdline` only after a reboot.
8. **LUKS headers on the KEYS stick:** plug in the KEYS stick, let udiskie
   mount it, then:

   ```bash
   just luks-backup-usb                     # cryptroot, crypthome, cryptstore; sudo once, age passphrase x3 each
   just luks-header-verify --test-passphrase
   ls /run/media/$USER/KEYS/luks/$(hostname)
   just usb-eject
   ```

   Repeat `just luks-backup-usb` after every TPM re-enrolment (BIOS update,
   Secure Boot change). If an earlier test run left a `luks-test` folder on the
   stick, check it and delete it by hand; nothing here touches it.
9. **AIDE first runs:** `just aide-check` creates both baselines (no alert);
   run `just aide-check` again: both databases report `clean`. After the *next*
   rebuild, `journalctl -u aide-rebaseline` should say "Accepted ... managed".
10. **vulnix first run:** `just vuln-scan`, then `journalctl -fu vuln-scan-vulnix`.
    The first run downloads the NVD feeds (about 200 MB) and keeps its result as
    the baseline (no notification). Compare with `just audit-cves`.
11. **Malware scanner:** `just malware-status`; the first rebuild fires the boot
    scan timer straight away (in the background, idle priority). Then the EICAR
    test in [Malware scanner](#verify-after-a-rebuild).
12. **Vaults and tools:** `systemctl --user status vault-autounmount` is
    `active (exited)`; `ssh -G localhost | grep hashknownhosts` says `yes`.
    Optionally run `ssh-keygen -H` once, then delete `~/.ssh/known_hosts.old`.
13. **opencode:** `jq '.providers["llama-cpp"].settings' ~/.config/opencode/opencode.json`
    shows headerTimeout 1800000 and chunkTimeout 3600000.

---

## Phase 1: hardened SSH daemon (`security.sshDaemon`)

`modules/security/ssh-daemon.nix` is imported by the full configs of devtower
(and so devtower-intel), laptop-intel and framework, and enabled with
`security.sshDaemon.enable = true;`.

**What it does**
- Only keys can log in: password, keyboard-interactive and root login are all
  off. On devtower-intel the laptop's login key is declared in
  `hosts/devtower-intel/laptop-tunnel.nix` and only accepted from 10.201.0.2,
  so remote use over wg-laptop keeps working.
- fail2ban runs an `sshd` jail that reads the systemd journal: 5 failures
  within 10 minutes bring a 1 h ban, and repeat offenders get longer bans.
  Some addresses are never banned:
  - loopback;
  - every wireguard-home peer allowed to reach SSH (the laptop now, the Mac
    once wg-mac is set up);

  The tailnet is not exempt: shared-in nodes are untrusted, and your own
  devices use keys, whose failures fail2ban does not count. Add more with `security.sshDaemon.fail2ban.ignoreIP`.
- Dead-peer detection: a client that misses 3 keepalives sent 60 s apart
  (`deadPeerInterval`, `deadPeerCount`) is disconnected, which frees its
  session and forwards. This is **not** an idle timeout. An idle but reachable
  session, such as sshfs or usb-share, stays up.
- Host keys: the ed25519 key (agenix's identity, and the key clients pin) and
  the post-quantum mldsa44-ed25519 key are kept. RSA and ECDSA are not
  generated (even when nixpkgs adds them to its defaults), and unused DSA, ECDSA
  and RSA key files are removed on activation. Set
  `removeObsoleteHostKeys = false` to keep them.
- Agent forwarding, X11 forwarding, tunnels and PermitUserEnvironment are off.
- Left at their defaults on purpose:
  - Ciphers, MACs and key exchange stay at NixOS's defaults, which include the
    post-quantum mlkem768x25519 and sntrup761 key exchanges.
  - TCP forwarding stays on for port 22: usb-share's reverse forward and the
    laptop's forwards for 3000, 5173, 8000 and 8443 need it. The SFTP jail on
    2222 turns it off for itself.
  - GatewayPorts stays `no`.

**Optional settings**
- `pubkeyAcceptedAlgorithms`: restrict which key types are accepted. Include
  the `sk-` (FIDO) and `-cert` variants of anything you list.
- `firewallInterfaces = [ "enp5s0" ]`: open SSH only on the listed interfaces.
  Trusted interfaces (lo) and the wireguard-home tunnels still get through.
  devtower-intel sets it to `[ ]`, so SSH is reachable only through the tunnels.
- `banner = "..."`: text shown before login.
- `audit = true`: runs auditd and records writes to the host keys, to each
  user's `~/.ssh` and to the system profile (a new generation is what changes
  sshd_config). Search with `ausearch -k ssh_hostkeys`, `-k ssh_userkeys` or
  `-k nixos_generation`.
- `passwordAuthentication = true`: emergency escape hatch only.

**Before relying on SSH into a host**, make sure every account you SSH into has
a key in `users.users.<name>.openssh.authorizedKeys.keys`. laptop-intel and
framework currently have none, so nobody can SSH into them; local login is
unaffected.

**Verify after rebuild**
```bash
sudo sshd -T -C lport=22,user=$USER,addr=10.201.0.2 | grep -Ei 'passwordauth|permitroot|maxauthtries|allowtcpforwarding|clientalive'
#   passwordauthentication no, permitrootlogin no, maxauthtries 6,
#   allowtcpforwarding yes, clientaliveinterval 60, clientalivecountmax 3
sudo fail2ban-client status sshd          # jail running, no banned tunnel IPs
sudo fail2ban-client get sshd ignoreip    # includes 10.201.0.2/32 on devtower-intel
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no localhost   # must be refused
ls /etc/ssh/ssh_host_*                    # ed25519 and mldsa44_ed25519 only
```
From the laptop: `ssh devtower`, `ls ~/devtower` (sshfs on 2222) and
`usb-share` must all still work.

**Limitations**
- fail2ban bans port 22 only. The 2222 jail is protected by the wg-laptop-only
  firewall rule instead.
- With `audit = true`, the very first boot of a fresh install may load no
  watches, because the host keys do not exist yet when the rules load. This is
  logged and never blocks boot.
- Removing the RSA and ECDSA host keys affects any client outside this repo that
  pinned them.

---

## LUKS header backups on the KEYS stick (Phase 2) and restore test (Phase 3F)

Module: `modules/security/luks-backup-usb.nix` (`security.luksBackupUsb.enable = true`,
set on devtower, laptop-intel and framework; devtower-intel inherits it from
devtower).

### What it does

The automatic header copies in `/var/lib/luks-backups` live inside
`cryptroot`, so they don't help when `cryptroot`'s own header is what broke.
The off-disk copy on the KEYS stick is the one that counts
(docs/BACKUP-AND-DATA-ENCRYPTION.md, finishing step 5). The module turns that
manual step into two commands:

- **`luks-backup-usb`** (`just luks-backup-usb`): for each LUKS device in the
  configuration it does the following.
  - Takes a fresh `cryptsetup luksHeaderBackup` into a root-only folder on
    tmpfs (`/run`), so the plaintext never touches a disk.
  - Encrypts it with `age -p`, like the doc.
  - Writes it to `KEYS/luks/<host>/NAME-header-<UTC stamp>.age`.
  - Decrypts the copy on the stick, compares it with `cmp`, then shreds the
    plaintext.
  - It never deletes or overwrites anything on the stick. Every run adds new
    date-stamped files, so older header generations are kept.
- **`luks-header-verify [--test-passphrase]`** (`just luks-header-verify`): the
  non-destructive restore test. For each device it does the following.
  - Decrypts the newest backup to tmpfs and checks it is a valid LUKS header
    (`cryptsetup isLuks` / `luksDump`).
  - Checks its UUID matches the live device.
  - Compares it byte for byte with the live header. If the header changed after
    the backup (a TPM re-enrolment after a BIOS update, or a keyslot or token
    change), it shows the keyslot/token differences and asks you to take a new
    backup.
  - With `--test-passphrase` it also asks for a passphrase and checks it opens
    a keyslot in the backup header (`cryptsetup open --test-passphrase
    --disable-external-tokens --header ...`, so the TPM cannot answer instead).
    Nothing is mapped or restored.
  - Exit codes: 0 means every backup is current, 2 means a backup is out of
    date, 1 means a backup failed or is missing.
- A **quarterly user timer** (`luks-header-verify-reminder.timer`, at 10:00 on
  1 January, April, July and October; Persistent) only sends a desktop
  notification that the restore test is due, with the date of the last
  successful test. It never touches a drive or the stick.

The device list comes from the configuration: `boot.initrd.luks.devices` (fed
by `security.luksEncryption.devices`), the LUKS entries in `/etc/crypttab`, and
`security.luksBackupUsb.extraDevices`. On devtower-intel that is `cryptroot`,
`crypthome` and `cryptstore`. You can view the resolved list with
`nix eval .#nixosConfigurations.<host>.config.security.luksBackupUsb.devices`.
Devices that are absent (an unconverted drive, or a placeholder UUID on
framework/devtower) are skipped with a warning.

Nothing runs at boot or activation, so none of this can hold up boot, greetd,
sshd or WireGuard.

### How to use

1. Plug in the KEYS stick and let udiskie mount it (`/run/media/<user>/KEYS`).
   The commands find it with `findmnt -S LABEL=KEYS`, check it is a real mount
   point and refuse to write unless `agenix/` is there. If the stick is missing
   they say so and exit 1.
2. Run `just luks-backup-usb` from a terminal. It asks for sudo once, because
   cryptsetup needs root to read the headers. Then, for each device, it asks
   for the age passphrase twice to encrypt and once more to check. Use the
   passphrase you keep for header backups (store it in your password manager).
   An empty passphrase makes age generate one and show it: write it down.
3. Run it again after every TPM enrolment or re-enrolment (BIOS/firmware
   update, Secure Boot change), every keyslot change and every newly converted
   drive, because these change the header.
4. Each quarter, when the reminder appears, run `just luks-header-verify` (or
   `just luks-header-verify --test-passphrase` to also prove you remember a
   passphrase).
5. Eject the stick (`just usb-eject`) and put it away.

The backup files belong to the user who owns `agenix/` on the stick, with mode
0600. On a FAT stick they stay owned by root, which is only a warning.

Options:
- `recipients`: encrypt to age/SSH public keys instead of a passphrase, for
  example the `sam-keys-recovery` key. The check step then decrypts with
  `identityFile` (default `agenix/id_ed25519_recovery`) on the stick.
- `latestCopy`: also keep `NAME-header-latest.age`, the only file that gets
  overwritten.
- `stickLabel` (default `KEYS`) and `directory` (default `luks`).
- `reminder.enable` and `reminder.onCalendar`.

### Restoring (only if a header is actually damaged)

From a live USB:

```sh
age -d -o /tmp/NAME-header KEYS/luks/<host>/NAME-header-<stamp>.age
cryptsetup luksHeaderRestore /dev/disk/by-uuid/<luksUuid> --header-backup-file /tmp/NAME-header
shred -u /tmp/NAME-header
```

Then re-enrol TPM2 if the backup predates the last enrolment.

### How to verify after rebuild

- `command -v luks-backup-usb luks-header-verify` should show both under
  `/run/current-system/sw/bin`.
- `systemctl --user list-timers luks-header-verify-reminder.timer` should show
  the next quarterly run. `systemctl --user start luks-header-verify-reminder.service`
  should show the notification.
- With the stick unplugged, `just luks-backup-usb` should print "the KEYS stick
  is not mounted" and exit 1.
- With the stick plugged in, run `just luks-backup-usb`, then
  `just luks-header-verify`. Every device should report "identical to the live
  header", and `ls KEYS/luks/$(hostname)` should show the new date-stamped
  `.age` files.

### Limitations

- In passphrase mode each device needs three passphrase prompts per backup and
  one per verify. age only reads passphrases from the terminal, so none of this
  can run unattended. That is deliberate.
- Elevation uses sudo only; pkexec is not used.
- VeraCrypt volumes (the devtower-intel data pair) are not LUKS and are not
  covered.
- A backup only restores the keyslots and tokens it contains. After
  re-enrolling TPM2, take a new backup. The verify step reports when one is out
  of date.
- `/var/lib/luks-backups` (the activation-time copies from
  luks-encryption.nix) is unchanged and still lives inside cryptroot.

---

## Per-folder encryption (gocryptfs vaults) and encryption tools

### What it does

- `security.folderEncryption` (on for devtower/devtower-intel, laptop-intel
  and framework):
  - Installs gocryptfs, `vault-manage-simple` and `vault-unmount-all`.
  - Turns on the setuid `fusermount3` wrapper. `user_allow_other` stays off, so
    no vault can be shared with other local users.
  - Creates `vaultsPath` and `mountPath` with mode 0700.
  - Writes the settings to `/etc/folder-encryption/<user>.env`.
- Auto-lock on logout: two systemd user units unmount every gocryptfs vault you
  own when stopped:
  - `vault-autounmount.service` when your Hyprland session ends (Home Manager
    stops `hyprland-session.target`, which stops `graphical-session.target`);
  - `vault-autounmount-manager.service` when your systemd user manager stops
    (last login closed, including SSH-only sessions from the laptop, also
    after you have left Hyprland).

  If a vault is busy, it is lazily unmounted: the path disappears at once, and
  gocryptfs exits when the last open file closes. The unit never fails a logout
  and gives up after 30 s.
- `idleTimeout = N` (minutes, default 0 = off): vaults mounted with
  `vault-manage-simple` get gocryptfs' own `-idle Nm` timer. A vault with an
  open file or a shell `cd`'d into it never counts as idle.
- `security.encryptionTools` installs:
  - cryptsetup
  - GnuPG and paperkey, with the gpg-agent using curses pinentry
  - p7zip, gocryptfs, age and tomb
  - optionally YubiKey tools (`enableYubikey`) and VeraCrypt (`enableVeraCrypt`)

  VeraCrypt is off by default. cryptsetup already opens VeraCrypt volumes
  (`cryptsetup open --type tcrypt --veracrypt`, as devtower-intel's data pair
  does), and the veracrypt package is unfree and builds from source.

  The gpg-agent does not handle SSH; the OpenSSH agent from
  `modules/core/ssh-config.nix` does. If you set `gpg.enableSSHSupport = true`
  while `programs.ssh.startAgent` is on, evaluation fails with an assertion.
- The SSH client now sets `HashKnownHosts yes`. New entries in
  `~/.ssh/known_hosts` are hashed. Existing plain entries still work; run
  `ssh-keygen -H` once to hash them, then delete `~/.ssh/known_hosts.old`.

### Usage

```
vault-manage-simple create secure      # asks for a new passphrase
vault-manage-simple mount secure       # unlocks to ~/mnt/secure
vault-manage-simple list | status
vault-manage-simple unmount secure
vault-manage-simple unmount-all        # same as what logout runs
vault-manage-simple create-defaults    # creates any missing defaultVaults
```

`VAULTS_PATH`, `MOUNT_PATH` and `IDLE_MINUTES` in the environment override the
configured values for one command.

### Verify after rebuild

```
systemctl --user status vault-autounmount     # active (exited)
cat /etc/folder-encryption/$USER.env
grep user_allow_other /etc/fuse.conf          # should be commented out
ssh -G localhost | grep hashknownhosts        # hashknownhosts yes
gpg --version; age --version; tomb -h | head -1
```

Lock test:
1. Mount a vault.
2. Run `systemctl --user stop vault-autounmount`. The vault should be gone from
   `findmnt -t fuse.gocryptfs`.
3. Run `systemctl --user start vault-autounmount` to re-arm it.

### Limitations

- Logging out of Hyprland also locks vaults that were mounted from an SSH
  session. Locking the screen (hyprlock) does not stop the session, so it does
  not unmount anything.
- The Rust `vault-manage` (installed on every host by `modules/core/common.nix`)
  ignores these settings, does not use `idleTimeout`, and runs `fusermount`
  (fuse2), which NixOS does not wrap setuid, so its unmount fails for normal
  users. Use `vault-manage-simple` until the Rust tool is fixed.
- A mounted vault is plaintext to any process running as you, including
  backups that cover `~/mnt`.
- Hardened gpg.conf settings are not managed. They belong in Home Manager
  (`programs.gpg.settings`).
- The `vault-master-key` agenix secret (secrets-desktop.nix, secrets-laptop.nix)
  has no consumer yet.

---

## Malware scanner: boot scan and real-time monitor

Module: `modules/security/malware-scanner.nix`. Engine: `rust/malware-scanner`
(ClamAV via clamd, YARA rules, heuristics). Enabled on devtower (and so
devtower-intel), framework and laptop-intel with:

```nix
security.malwareScanner = {
  enable = true;
  realTimeMonitoring.enable = true;
  bootScan.enable = true;
};
```

`docs/MALWARE-SCANNER.md` has the CLI reference; this section is the current
description of the services.

### What it does

**Boot scan (`malware-scan-boot`).** A timer starts it 5 minutes after boot
(`bootScan.delay`). Nothing is ordered after it, so boot, greetd, sshd and
WireGuard never wait for it, and `nixos-rebuild switch` does not wait for it
either. It scans small high-risk places for each normal user: `~/Downloads`,
`~/.config/autostart`, `~/.config/systemd/user`, `~/.local/share/applications`
and `~/.local/bin`, plus `/tmp` and `/var/tmp`. It never scans all of `/home`,
and excluded paths such as `~/Data` are never walked.
- It runs at idle CPU and I/O priority within a time budget
  (`bootScan.timeout`, default 600 s). If the budget runs out, the scan logs
  that it is incomplete and records the result as not clean, so the next boot
  scans again. This is not a failure.
- After a clean scan, boots in the next 24 hours skip it (`skipOnClean`).
- On a detection it lists the files in the journal and raises a desktop
  notification (via systembus-notify, the route smartd and AIDE use) and a wall
  message, which also reaches SSH sessions. Nothing is moved, deleted or
  isolated. It never drops to emergency mode.
- Exit codes of `malware-boot-check`: 0 clean or skipped, 1 the scan could not
  run (the unit shows as failed, nothing else is affected), 2 threats found (an
  alert is raised and the unit succeeds).

**Real-time monitor (`malware-monitor`).** Uses inotify on:
- the persistence folders above, recursively, including subfolders created
  later (up to `maxDepth` 8 levels and `maxWatches` 4096 watches);
- `/tmp` and `/var/tmp`, top level only (`shallowWatchPaths`), so build trees
  and repository copies further down do not flood it.

Each file is scanned once it has been written and closed, or moved in. A
detection raises the same desktop and wall alert. By default nothing is
quarantined, and the service has read-only access to `/home`. Set
`realTimeMonitoring.autoQuarantine = true` to move detections with at least 90%
confidence into the encrypted quarantine; the watched folders then become
writable for the service. Its resource limits: CPUQuota 50%, idle priority,
MemoryMax 1G. If it fails it restarts every 30 s, at most 5 times in 10 minutes.

**Overlap with clamonacc.** `download-antivirus.nix` already blocks infected
files in `~/Downloads` when they are opened (clamonacc, up to 5M), and the
download sorter scans the rest. The monitor therefore does not watch
`~/Downloads`. The boot scan does include it, at most once a day: that adds the
YARA rules and heuristics, and covers files larger than clamonacc's limit.

**False positives.** No heuristic can call a file malicious because of one
keyword. Everyday words (screenshot, webcam, encrypt/decrypt, .bashrc) and
ordinary libc-linked binaries stay below the 0.5 "malicious" line. The YARA ELF
rule needs reverse-shell indicators (meterpreter/reverse_tcp, `/dev/tcp/`, or
an interactive shell together with dup2 and connect).

Matches below that line are logged as `Suspicious`, not `Threat detected`, and
counted separately. They raise no alert and the scan still counts as clean. Two
rules stay at that level where the file type explains the match:
- ransom words in documentation (`.md`, `.markdown`, `.rst`, `.adoc`; not
  `.txt` or `.html`, the usual ransom note formats). The YARA rule
  `Ransomware_Note` still flags an actual ransom demand in any of them;
- obfuscation strings in built JavaScript of 50 KiB or more, named `bundle*.js`,
  `*.bundle.js`, `*.chunk.js` or `*.min.js`.

`/tmp` itself is not excluded.

### How to use

```bash
just malware-status                         # monitor + timer state, this boot's scan log
systemctl status malware-monitor malware-scan-boot.timer --no-pager
journalctl -u malware-scan-boot -b          # this boot's scan, any findings
journalctl -u malware-monitor -f            # live monitor log
sudo malware-scanner database recent        # recent detections
sudo malware-scanner scan ~/Downloads/file  # scan something by hand
sudo systemctl start malware-scan-boot      # run the boot scan now
```

### Verify after a rebuild

1. `systemctl list-timers malware-scan-boot.timer` shows the timer.
   `systemctl show -p OnFailure malware-scan-boot` is empty.
2. `journalctl -u malware-monitor -b` shows `Watching ... (recursive)` lines
   for the persistence folders, `(top level)` for `/tmp` and `/var/tmp`, and
   `Real-time monitoring active with N watches`.
3. Alert test (as your user):
   `printf '%s' 'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*' > /tmp/eicar-test.txt`
   Within a few seconds a "Malware detected: ..." notification appears, along
   with a wall message in open terminals, and `journalctl -u malware-monitor`
   shows `THREAT DETECTED`. Then `rm /tmp/eicar-test.txt` (nothing was moved).
4. After the boot scan has run: `journalctl -u malware-scan-boot -b` ends with
   `Boot scan finished: N files ...` (or `stopped at its time budget`), and
   `systemctl is-failed malware-scan-boot` is not `failed`.

The first `just rebuild` after this change fires `malware-scan-boot.timer`
straight away, because its OnBootSec time has already passed. It runs in the
background at idle priority.

### Limitations

- Every YARA match counts as 90% confidence whatever the rule's level, so
  documents about crypto mining can still raise an alert. This is noise only,
  because nothing is moved.
- clamd's stream limit (25M by default) is below the scanner's 100M file limit.
  Larger files skip the ClamAV engine (counted as a scan error) but are still
  checked by YARA and heuristics.
- inotify sees files written after the watch exists. Existing files and folders
  the monitor does not watch are left to the boot scan and to clamonacc.
- A scanner running on the host it protects detects common malware and
  droppers. It is no defence against an intruder who already has root.
- Not yet exercised as root under systemd: after the first rebuild, check that
  `malware-monitor` reaches clamd and that the EICAR alert shows in dunst.

---

## Phase 3A: idle lock

Phase 3A was already implemented in Home Manager before this pass, so there is
no system module for it:

- `home/modules/hyprland.nix`: `services.hypridle` dims the screen after
  5 minutes, runs `loginctl lock-session` (hyprlock) after 10 minutes and turns
  the displays off after 15 minutes. `programs.hyprlock` is the locker, and
  `security.pam.services.hyprlock` gives it a PAM service.
- `config/hypr/60-keybinds.lua`: SUPER+CTRL+L locks by hand.

There is deliberately **no suspend listener**: the machine locks when idle but
never goes to sleep, so agents, shell scripts and other long jobs keep running
(and devtower-intel stays reachable over wg-laptop).

qwen's `modules/security/hypridle.nix` was deleted. It was never imported,
wrote a config file hypridle does not read, and importing it would have created
a second hypridle unit next to Home Manager's.

---

## Phase 3B: kernel sysctl hardening (`security.kernelHardening`)

**What it does.** `modules/security/kernel-hardening.nix` applies a small set
of kernel and network settings that are safe on every host here (Steam/Proton,
Wine, DaVinci Resolve, Docker/Podman, NVIDIA, llama.cpp, the stress-test tools,
strace). It is opt-in, and each host turns it on with
`security.kernelHardening.enable = true;`.

| Setting | Value | Why |
|---|---|---|
| `kernel.dmesg_restrict` | 1 | Only root reads the kernel log |
| `kernel.kptr_restrict` | 2 | Hides kernel addresses, from root too (set 1 on a host if you add perf or bpftrace) |
| `kernel.unprivileged_bpf_disabled` | 1 | No unprivileged BPF, locked until reboot |
| `net.core.bpf_jit_harden` | 2 | Constant blinding for all JIT-compiled BPF |
| `kernel.yama.ptrace_scope` | 1 | A process can only trace its own children; gdb and strace still work (3 would break them) |
| `fs.suid_dumpable` | 0 | Setuid processes write no core dumps |
| `kernel.kexec_load_disabled` | 1 | The running kernel cannot be replaced without a reboot (one-way until reboot) |
| `kernel.sysrq` | 176 | SysRq sync, remount read-only and reboot (S-U-B) only |
| `dev.tty.ldisc_autoload` | 0 | Users cannot auto-load line-discipline modules |
| `fs.protected_fifos` / `fs.protected_regular` | 2 | Stops /tmp FIFO and file-creation races |
| `net.ipv4/6.conf.*.accept_redirects`, `send_redirects`, `secure_redirects` | 0 | No ICMP redirects |
| `net.ipv4/6.conf.*.accept_source_route` | 0 | No source-routed packets |
| `icmp_echo_ignore_broadcasts`, `icmp_ignore_bogus_error_responses`, `tcp_syncookies`, `tcp_rfc1337` | 1 | Standard network-stack protections |

Boot parameters, which need a reboot: `slab_nomerge` and `page_alloc.shuffle=1`.
Turn them off with `security.kernelHardening.bootParams = false;`.

**Deliberately not set:** strict `rp_filter=1` (it would break Mullvad,
wg-laptop, wg-home, wg-arwyn and Tailscale; the NixOS firewall does loose
reverse-path checking), `ip_forward` (owned by the WireGuard modules and
Docker), `tcp_timestamps=0`, `log_martians`, user-namespace and io_uring limits
(the Nix sandbox, Podman and Steam need them), `lockdown` (refuses the NVIDIA
module), `init_on_free`, and `debugfs=off`. The module header gives the reason
for each.

**Overriding.** The module sets its values with `mkOverride 900`, so any plain
host assignment wins, for example `boot.kernel.sysctl."kernel.kptr_restrict" = 1;`.

**Verify after rebuild:**
```bash
sysctl kernel.kptr_restrict kernel.unprivileged_bpf_disabled kernel.kexec_load_disabled kernel.sysrq fs.protected_regular fs.suid_dumpable
sysctl net.ipv6.conf.all.accept_redirects net.ipv4.conf.all.send_redirects
sysctl -a 2>/dev/null | grep -E 'conf\.(wg|tailscale|docker).*\.(accept|send)_redirects'   # every interface reads 0
cat /proc/cmdline   # slab_nomerge page_alloc.shuffle=1 (after a reboot)
journalctl -b -u systemd-sysctl
```

**Limitations.** `kexec_load_disabled` and `unprivileged_bpf_disabled=1` cannot
be undone until the next reboot. With `kptr_restrict=2`, root sees zeroed
addresses in /proc/kallsyms, so `perf` cannot resolve kernel symbols.

---

## Phase 3C: file integrity monitoring (AIDE)

`modules/security/aide.nix` turns on AIDE file integrity checks with
`security.aide.enable = true;`. It is enabled on laptop-intel, framework,
devtower and devtower-intel; never import it on work-mac. The entry point is
`aide-integrity` (`scripts/aide-integrity.sh`), which you can also run through
`just`.

### What it watches, and why there are two databases

On NixOS, the usual AIDE setup would alert on every rebuild. `/etc` is mostly
symlinks into `/etc/static`, which points at the current generation.
Activation rewrites the real files it generates: passwd, group, shadow, sudoers
and `authorized_keys.d`. The bootloader install rewrites the ESP. `/nix/store`
is never scanned: it is read-only and content-addressed, and
`nix-store --verify --check-contents` is the right tool for it. Inode, mtime
and ctime are not compared, because activation recreates files on every switch
and boot. Contents (SHA-512), permissions, owner, ACLs, xattrs and link targets
are compared.

| Database (`/var/lib/aide`, root-only) | Covers | Re-baselined |
|---|---|---|
| **managed** | `/etc` (except the protected files), the `/etc/static` target, `/usr`, `/bin`, the ESP (`/boot`), and the Home Manager symlinks among each home's watched files | Automatically when the system generation changes (switch, `nixos-rebuild boot`, rollback): soon after the rebuild (`aide-rebaseline.path` watches `/nix/var/nix/profiles`), or at the next check at the latest. What was accepted is logged to the journal. |
| **protected** | `/etc/machine-id`; SSH host keys and `authorized_keys.d` / `laptop-sftp-authorized-keys`; `/etc/sudoers`; `/etc/nixos`; permissions on each home and `~/.ssh`. In each home and in `/root`, the real files in `~/.ssh` (authorized_keys, config, rc, environment), the shell rc files (including `~/.config/zsh`), `.xprofile`, `.pam_environment`, `~/.config/autostart`, `~/.config/systemd/user` and `~/.config/environment.d` | Never automatically, only with `just aide-accept` |

Files that change on their own are excluded (`security.aide.excludes`):
- the `/etc` lock and stamp files
- Mullvad's rotating device key in `/etc/mullvad-vpn`
- systemd-boot's `loader/random-seed`
- rEFInd's `EFI/refind/vars` and `refind.log`

**Security trade-off.** The automatic re-baseline accepts anything that changed
in the *managed* paths between the last check and a rebuild. The accepted
differences stay in `journalctl -u aide-rebaseline -u aide-check` and
`/var/lib/aide/accept-managed.report`. Anyone who can run a rebuild is root and
could rewrite the databases anyway, so an on-host checker could not protect
against that. This is why the files an intruder would plant for access or
persistence are in the *protected* set, where a rebuild never hides a change.
Choosing an older generation in the boot menu also counts as a new generation.
AIDE catches tampering by anyone short of a root intruder who knows it is
there; it is not a defence against one.

### When it runs and how it alerts

- `aide-check.timer` runs 15 minutes after boot and daily (randomised by up to
  30 minutes, caught up after downtime). The job runs at idle CPU and I/O
  priority with a 2-hour timeout. Nothing waits for it: boot, greetd, sshd and
  WireGuard are unaffected even if it fails.
- Results go to `journalctl -u aide-check`. When changes are found, or AIDE
  fails, you get:
  - a desktop notification through systembus-notify (the same route as
    smartd's disk alerts)
  - a one-line `wall` message, which also reaches SSH sessions from the laptop
- The alert repeats daily until the changes are accepted. You can turn either
  alert off with `security.aide.notifications.desktop` or
  `security.aide.notifications.wall`.
- The services are sandboxed: read-only system and homes, only `/var/lib/aide`
  writable, no network.

### Usage

```bash
just aide-check            # run a check now (hardened service), then show the result
just aide-status           # last result, generations, one line per changed entry
just aide-report           # full report with old | new values
just aide-accept           # after review: accept everything as the new baseline
just aide-accept protected # or only one database (managed | protected)
sudo aide-integrity init   # recreate both baselines from scratch
aide-integrity config-check  # parse both generated configs
```

In a summary line, `f > ...    .H..  : /etc/passwd` means a regular file grew
and its hashes changed. `f++++…` is a new entry and `f----…` a removed one.

### Verify after rebuilding

1. `systemctl list-timers aide-check.timer` and
   `systemctl status aide-rebaseline.path` should both show as active.
2. `just aide-check`: the first run creates both baselines ("Creating the
   managed/protected baseline"), with no alert.
3. Run `just aide-check` again: it should report `clean` for both databases.
4. After the next `just rebuild`, `journalctl -u aide-rebaseline` should show
   "Accepted the current state into the managed baseline (new system
   generation …)", and the following check should be clean with no
   notification.
5. Optional alert test: `touch ~/.config/autostart/test.desktop`, then
   `just aide-check`. You should get a notification listing one added protected
   entry. Then remove the file and run `just aide-accept protected`.

### Limitations

- A Home Manager symlink in a watched path that is repointed shortly before a
  rebuild is accepted with it. Real files dropped there are always caught.
- Only the listed home paths are watched, not whole homes (caches and history
  would be noise). Add more with `security.aide.homeFiles` and
  `security.aide.homeDirs`.
- Firmware or tools that write to `/etc` or the ESP on their own will alert
  outside rebuilds until they are added to `security.aide.excludes`.
- The databases live on the machine they protect. For tamper-evidence against
  root, copy `/var/lib/aide/*.db.gz` off the machine (e.g. alongside the LUKS
  header backups) and compare its SHA-256 with the one printed in each report.

---

## Phase 3D: scheduled vulnerability scanning (`security.vulnScan`)

Module: `modules/security/vuln-scan.nix`, script `scripts/vuln-scan.py` (tests
in `scripts/tests/test_vuln_scan.py`). Enabled on laptop-intel, framework and
devtower (devtower-intel inherits it).

### What it does

| Scan | When | What |
|------|------|------|
| `vuln-scan-vulnix` | weekly, Sunday 12:00 | `vulnix --closure /run/current-system` with `config/vulnix/whitelist.toml` (copied into the store). The same scan as `just audit-cves`, so the two agree. vulnix knows Nix package names and hides CVEs fixed by a patch named after them: **this is the list to act on.** |
| `vuln-scan-grype` | monthly, the 1st at 13:00 | `sbomnix` writes a CycloneDX SBOM of the same closure, then `grype sbom:` scans it. grype matches Nix packages by CPE only and cannot see Nix patches, so most entries are false positives or already patched. It is a second opinion for products vulnix misnames. Only new **High/Critical** grype findings raise a notification. |

Both timers are `Persistent` with a random delay of up to 2 h. A run missed
while the machine was off happens after the next boot.

Each run:
- writes `/var/lib/vuln-scan/<scanner>/<YYYY-MM-DD_HHMMSS>.txt` (readable
  report) and a `.json` (normalised findings), and points `latest.txt` at the
  newest. The last 12 of each are kept (`security.vulnScan.keep`).
- compares its findings with the previous report, keyed on package name
  (without version) and CVE, so an upgrade that still carries a CVE is not
  "new".
- logs a summary to the journal and each new finding at warning priority.
- sends a desktop notification **only for new findings**, by the same
  systembus-notify path smartd uses for disk alerts. The first run is a
  baseline and is only logged. Turn notifications off with
  `security.vulnScan.notify = false`.

Data caches: vulnix NVD data in `/var/cache/vuln-scan/vulnix` (about 200 MB),
the grype DB in `/var/cache/vuln-scan/grype/db`, and sbomnix's CPE dictionary
in `/var/cache/vuln-scan/sbomnix`. The first run of each downloads its data, so
allow time.

### Safety

- Only the timers start the services. Nothing is ordered after them, and a
  rebuild never restarts (or waits on) a running scan (`restartIfChanged = false`).
  They cannot hold up boot, greetd, sshd or WireGuard.
- Offline: the scan checks for a connection for up to about 5 minutes, then
  skips with one journal line (`offline (...) unreachable; skipping this scan`)
  and exits 0. That week's run is skipped, because the timer has already fired.
- The services run as the unprivileged `vuln-scan` user in `workload.slice`, at
  Nice 19 with idle CPU and I/O scheduling, with a 3 h timeout, a read-only
  system (`ProtectSystem=strict`, `ProtectHome`) and no capabilities. Store
  queries go through the nix-daemon socket.
- Findings never fail the unit. A failed unit means the scan itself broke (see
  the journal).

### Usage

```bash
just vuln-scan            # start the vulnix scan now (background, idle priority)
just vuln-scan grype      # or grype / all
journalctl -fu vuln-scan-vulnix
just vuln-report          # latest report of each scanner (no sudo)
just vuln-report grype
just vuln-report --list   # every kept report
vuln-scan-report          # same as just vuln-report
systemctl list-timers 'vuln-scan-*'
```

Reading a report: the "New" and "Resolved" sections compare with the previous
run, and "All findings" groups CVEs by package with severity, CVSS score and
(grype) the upstream fix version. For a real vulnix finding: check the nixpkgs
derivation, update nixpkgs, or record it in the review. **Never add a real CVE
to the vulnix whitelist** (see its header). Only add confirmed false positives,
with a comment.

### Verify after rebuild

```bash
systemctl list-timers 'vuln-scan-*'          # both timers scheduled
systemctl cat vuln-scan-vulnix.service       # ExecStart has --whitelist /nix/store/...-whitelist.toml
just vuln-scan && journalctl -fu vuln-scan-vulnix
# expect: "vulnix: N findings in M packages; report /var/lib/vuln-scan/vulnix/..."
#         "vulnix: first report, kept as the baseline for the next diff"
just vuln-report vulnix
ls -l /var/lib/vuln-scan/vulnix
systemctl --user status systembus-notify     # active in the desktop session
```

The first vulnix run downloads the full NVD feed set and can take a while.
Compare its findings with `just audit-cves`: the unwhitelisted CVEs should be
the same.

### Limitations

- grype is CPE-only for Nix: noisy, blind to Nix patches, and version strings
  such as `2.44-79` can mis-compare. Treat it as advisory.
- vulnix matches NVD product names, so collisions still need whitelisting as
  false positives. It only sees patches named after the CVE.
- Scans cover the running system's runtime closure, not the Home Manager
  profile, dev shells or old generations.
- If the machine is offline when a timer fires, that run is skipped
  (journalled) until the next scheduled run or `just vuln-scan`.
- Notifications need `systembus-notify` running in the desktop session (enabled
  by default; disk-health already uses it). The journal always has the summary.
- Not yet exercised as the unprivileged `vuln-scan` user (store queries through
  the nix-daemon): check `journalctl -u vuln-scan-vulnix` after the first run.

---

## Phase 3E: Tailscale restricted to an allow-list

**What it does.** `tailscale0` is no longer a trusted interface. Before, every
tailnet peer, including nodes shared in from other tailnets, could reach every
port on the machine. Taking tailscale0 out of `trustedInterfaces` is not enough
on its own: tailscaled's netfilter mode inserts `-j ts-input` at the top of
INPUT, and that chain accepts everything on tailscale0. So
`modules/network/tailscale.nix` enforces the list earlier, in a chain
`nixos-tailnet-in` hooked into mangle PREROUTING. It applies only to packets
arriving on tailscale0 and addressed to this host. Allowed through:

- established and related traffic (replies to your own Remmina and SSH
  connections out to clients)
- ICMP (ping only if `networking.firewall.allowPing`)
- ports the firewall opens globally (for example SSH 22; not on devtower-intel)
- ports opened on tailscale0: VNC 5900 from `remote-desktop.nix`, SSH
  (`networking.tailnetFirewall.allowSsh`, default true, off on devtower-intel), and
  `networking.tailnetFirewall.allowedTCPPorts` / `allowedUDPPorts`

Everything else from tailscale0 is dropped. UDP 41641 stays open (it arrives on
the physical interface), and `checkReversePath` stays `"loose"`.

**How to use.** To open more ports to tailnet peers on one host:
```nix
networking.tailnetFirewall.allowedTCPPorts = [ 3389 ];
```
To go back to the old behaviour on a host: `networking.tailnetFirewall.enforce = false;`.

**Verify after rebuild:**
```bash
sudo iptables -t mangle -S PREROUTING | grep tailnet       # -i tailscale0 -m addrtype --dst-type LOCAL -j nixos-tailnet-in
sudo iptables -t mangle -S nixos-tailnet-in                # RETURN rules for your ports, then DROP
sudo ip6tables -t mangle -S nixos-tailnet-in
journalctl -u firewall -b | grep tailscale                 # must show no "left unrestricted" lines
# From another tailnet node, once logged in:
nc -zv <this-host-tailnet-ip> 22     # open
nc -zv <this-host-tailnet-ip> 2222   # times out
```

**Limitations.** Taildrop receive and other peerAPI features stop working,
because peers dial a random port on the tailnet address. Sending still works.
With `networking.nftables.enable` the list is not enforced, and evaluation
shows a warning. If any rule fails to load, the chain is not hooked in, so
tailscale0 is left unrestricted as before and the firewall unit log says so.
This is deliberate, so that a firewall failure can never stop the firewall
service or cut off remote access.

---

## Insecure packages (permittedInsecurePackages)

**What it does.** `modules/core/nix-settings.nix` keeps a short list in
`nixpkgs.config.permittedInsecurePackages` of packages that are allowed even if
nixpkgs marks them insecure. At the moment that is only LibreWolf (`librewolf`
and `librewolf-unwrapped`). Each entry names one exact version
(`name-version`). An entry for an older version does nothing, so the list never
becomes a blanket exemption. If nixpkgs flags a new version, the build stops
until someone reads the advisory and adds that version.

**Current state (lock of 16/12/2026).** LibreWolf 162.0.1-1 is the newest
version in nixpkgs (the same in nixos-unstable and master). nixpkgs no longer
marks it insecure because it has active maintainers again. The entries are kept
on purpose so that a future re-flagging of this exact version does not break
rebuilds. A full scan found nothing else marked insecure in any host's closure,
home-manager profiles and work-mac included.

**After `just update`.** Check the LibreWolf version and update both list
entries to match:

```bash
nix eval --raw .#nixosConfigurations.devtower-intel.pkgs.librewolf.version
```

**Verify after a rebuild.**

```bash
readlink -f /run/current-system/sw/bin/librewolf   # .../librewolf-<version>
nix eval --json .#nixosConfigurations.devtower-intel.pkgs.config.permittedInsecurePackages
```

To scan a closure for anything nixpkgs marks insecure, work in a throwaway copy
made by `scripts/prepare-nix-source.py`. There, temporarily replace the list
with `allowInsecurePredicate = p: builtins.trace "INSECURE-PKG ${p.name}" true;`
and evaluate `config.system.build.toplevel.drvPath`. Every flagged package
prints a trace line. Never commit that predicate.

**Limitations.** The list uses fixed strings: nixpkgs.config cannot read
package versions without infinite recursion. So the entries have to be updated
by hand when LibreWolf's version changes. work-mac installs LibreWolf from
Homebrew, so this list does not apply there.

---

## opencode and llama-swap timeouts (devtower-intel)

**What it does.** OpenCode's local `llama-cpp` provider now waits up to 30
minutes for response headers (`headerTimeout = 1800000`) and up to 60 minutes
between stream chunks (`chunkTimeout = 3600000`).

- llama-server has a single slot, so a queued request gets no headers until
  that slot is free. The old 5-minute default cancelled 16 queued requests in
  session 20261226-094615-tuned.
- No chunks arrive while a long prompt is being prefilled, and a cold prefill
  of 100-180k tokens takes 8-27 minutes.
- On hosts with the local provider, OpenCode also gets a default
  `{ action = "subagent"; resource = "*"; effect = "deny"; }` rule. Background
  subagents would otherwise take turns on the one slot with the main session,
  each pushing the others' state out of memory.
- Qwen3.6-35B-A3B runs with `--cache-ram 4096`. llama-server's default 8 GiB
  RAM prompt cache pushed the mmapped expert weights out of memory under
  llama-swap's 18G MemoryHigh limit.

**How to use.** Nothing to do. Home Manager activation merges the new keys into
`~/.config/opencode/opencode.json`, and keys you already set are kept. To allow
a subagent, add a later rule, for example
`{ "action": "subagent", "resource": "explore", "effect": "allow" }`; the last
matching rule wins. To try a different prompt cache size without a rebuild, run
`just llama-start qwen3.6-35b-a3b --cache-ram 6144`.

**Verify after rebuild.**
- `jq '.providers["llama-cpp"].settings' ~/.config/opencode/opencode.json`
  shows headerTimeout 1800000 and chunkTimeout 3600000.
- `jq '.permissions[] | select(.action=="subagent")' ~/.config/opencode/opencode.json`
  shows the deny rule.
- `systemctl cat llama-swap` or the llama-swap config shows `--cache-ram 4096`
  in the qwen3.6-35b-a3b command.
- During a session (`just llm-session start` / `stop`) there should be no HTTP
  499s at 300 s. `cat /sys/fs/cgroup/compute.slice/llama-swap.service/memory.events`
  should show `high` barely rising from its value at session start, and
  `systemctl status llama-swap` should show "read from disk" close to one model
  load (about 18G), not terabytes.

**Limitations.**
- A v1-style provider entry without a `settings` object (for example one using
  `options`) does not gain the timeouts; add them by hand.
- Changing services.localLlm.host/port still needs a manual baseURL edit.
- Deleting the subagent deny rule brings it back on the next rebuild; override
  it with a later allow rule instead.
- If one ~180k-token context no longer fits in the 4 GiB cache, main-session
  cache hits drop sharply after another request has used the slot. If so, raise
  it to 6144. If memory.events `high` still climbs, lower it to 2048.
