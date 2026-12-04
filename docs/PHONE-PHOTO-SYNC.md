# Phone Backup (Pixel 8 Pro → devtower-intel)

Twice-weekly, wireless backup of the Pixel 8 Pro's whole internal shared
storage (`/storage/emulated/0`: photos, videos, downloads, documents,
recordings, WhatsApp media and its encrypted chat backups, and so on) onto the
encrypted data drive of devtower-intel, over a private WireGuard tunnel, using
Syncthing. The aim: a new or reset phone can be restored from the desktop's
drives ([Restore](#restore-onto-a-new-phone)). What this does **not** cover is
listed under [Not backed up](#not-backed-up). (The file name is historical: it
started as a photo upload.)

| Piece | Where | What it does |
|-------|-------|--------------|
| `modules/network/wireguard-home.nix` | module | Home WireGuard tunnels (`tunnels.<name>`, one peer each); here `tunnels.phone` = `wg-home`, firewall, Mullvad exclusion |
| `hosts/devtower-intel/photo-sync.nix` | host | Defines `tunnels.phone`, Syncthing (five receive-only folders), Sunday + Wednesday timer |
| WireGuard (Android app) | phone | Split tunnel to `10.200.0.1/32` only |
| Syncthing-Fork (Android) | phone | Five send-only folders that together cover internal storage |

## How it works

```
Pixel 8 Pro                                devtower-intel
Syncthing-Fork (send-only)                 Syncthing (receive-only)
  10.200.0.2 ──── WireGuard, UDP 51821 ────► wg-home 10.200.0.1:22000
                  via router port forward
/storage/emulated/0/                       ~/Data/personal/   (~/Data = /mnt/data, encrypted WD)
  DCIM/  Pictures/  Movies/          ──►     photos/pixel-8-pro/{DCIM,Pictures,Movies}/
  (everything else)                  ──►     phone/pixel-8-pro/storage/
  Android/media/com.whatsapp/
    WhatsApp/Databases/              ──►     phone/pixel-8-pro/whatsapp-databases/
```

The five folders:

| Folder ID | Phone path | Desktop path (under `~/Data/personal/`) | Deletions on the phone | Old copies (`.stversions/`) |
|-----------|------------|-----------------------------------------|------------------------|-----------------------------|
| `pixel-8-pro-dcim` | `/storage/emulated/0/DCIM` | `photos/pixel-8-pro/DCIM` | kept (archive) | 10 per file, forever |
| `pixel-8-pro-pictures` | `/storage/emulated/0/Pictures` | `photos/pixel-8-pro/Pictures` | kept (archive) | 10 per file, forever |
| `pixel-8-pro-movies` | `/storage/emulated/0/Movies` | `photos/pixel-8-pro/Movies` | kept (archive) | 10 per file, forever |
| `pixel-8-pro-storage` | `/storage/emulated/0` (minus the other four and the [ignored paths](#7-syncthing-fork-on-the-phone)) | `phone/pixel-8-pro/storage` | kept (archive) | 10 per file, forever |
| `pixel-8-pro-whatsapp-databases` | `/storage/emulated/0/Android/media/com.whatsapp/WhatsApp/Databases` | `phone/pixel-8-pro/whatsapp-databases` | applied (mirror) | 30 per file, deleted after 30 days |

On the phone the storage folder contains the other four, so its ignore
patterns leave them out: every file is sent by exactly one folder. On the
desktop the five paths are separate (none inside another). The photo folders
keep their existing place in `photos/pixel-8-pro/`, next to the earlier
manual copies there (`WhatsApp/`, `SHA256SUMS`), which Syncthing does not
touch: they are outside every folder path.

- **Twice-weekly window**: `photo-sync.timer` starts Syncthing every Sunday
  and Wednesday at 02:00 (at the next boot if the PC was off then).
  `photo-sync-stop.timer` stops it 6 hours after any start. Syncthing is not
  started at boot. (The unit names still say "photo".)
- **Archive, not mirror** (photos and storage): those desktop folders are
  receive-only with `ignoreDelete`, so deleting files on the phone to free
  space never deletes them here. Files you delete on the desktop are not re-sent unless they change
  on the phone. Anything Syncthing would remove or overwrite on the desktop (a
  photo edited on the phone, a new file reusing an old name such as `1.jpg`, or
  **Revert Local Changes** in the GUI) is first moved into that folder's
  `.stversions/` (simple versioning, up to 10 versions per file, never expired).
  `.stversions/` is never synced. Prune it by hand if it grows.
- **WhatsApp databases are a mirror**: WhatsApp writes an encrypted local
  backup of the chats (`msgstore.db.crypt14`/`.crypt15`) every night, by
  default at about 02:00, and in practice keeps roughly the last week of
  dated copies (`msgstore-YYYY-MM-DD.1.db.crypt1x`), deleting older ones
  itself. Archiving those forever would only pile up near-identical copies,
  so this folder applies the phone's deletions. Anything deleted or replaced
  here is moved into its `.stversions/` and removed from there after 30 days
  (simple versioning, `cleanoutDays = 30`, `keep = 30`; two runs a week make
  at most about 9 versions of a file in 30 days, so `keep` never bites first).
  Trash can versioning also has a 30-day cleanout, but keeps only the newest
  copy per file name, so simple versioning was chosen. Together that is up
  to about five weeks of chat backups on the desktop.
- **Desktop folders are created by Syncthing**: the first time it starts with
  the drive mounted, Syncthing creates any missing folder path (for example
  `phone/pixel-8-pro/storage`) and its `.stfolder` marker as sam-desktop.
  There is deliberately no tmpfiles rule: run while the WD is absent, it would
  create the folders, as root, under the empty `~/Data` mountpoint on `/home`.
  `RequiresMountsFor` keeps Syncthing from starting without the drive.
- **Reachable only through the tunnel**: Syncthing listens on
  `tcp://10.200.0.1:22000` only; global/local discovery, relays and NAT
  traversal are off; the GUI is on `127.0.0.1:8384`.
- **Tunnel is locked down**: `wg-home` is not a trusted interface. The only new
  connection the phone may open is TCP 22000 to `10.200.0.1`; everything else
  arriving on `wg-home` is dropped (before Docker, Tailscale or any other
  allowed port can see it). The phone's tunnel is split: only `10.200.0.1/32`
  goes through it, everything else on the phone is unaffected.
- **Mullvad**: when `services.mullvad-vpn` is on, the `wg-home-mullvad-bypass`
  service adds an nftables table that marks the tunnel's traffic with Mullvad's
  split-tunnel marks (`ct mark 0x00000f41`, `meta mark 0x6d6f6c65`), so the
  Mullvad firewall accepts it and its replies leave via the LAN, not Mullvad.
  The `wg-home` interface also uses `fwmark 0x6d6f6c65` for the same reason.
  The table only exists while `wireguard-wg-home` is running, the outgoing rule
  also requires that fwmark, and UDP 51821 is a reserved local port
  (`net.ipv4.ip_local_reserved_ports`), so no other program's traffic can
  match it and bypass Mullvad.

The desktop's `wg-home` keys are agenix secrets (`devtowerIntelKeys`),
decrypted at activation to `/run/agenix/` (root, 0400):

| Secret | Holds |
|--------|-------|
| `secrets/wireguard-home-devtower-intel-private.age` | desktop `wg-home` private key |
| `secrets/wireguard-home-devtower-intel-phone-psk.age` | PSK shared with the phone |

The phone's own private key never leaves the phone; its public key is set in
`photo-sync.nix`. Until both `.age` files are git-tracked, `wg-home` is left
out and the rebuild warning gives the exact `git add` / `edit-secret`
commands; only the full stage can decrypt (`age.identityPaths`), so the other
stages leave `wg-home` out with a warning. The phone's Syncthing device ID is
set in `photo-sync.nix`; if it is set back to `null`, the folders are not
shared and the rebuild warns about that.

The laptop has its own, separate tunnel (`wg-laptop`, UDP 51822, own keys):
[LAPTOP-TUNNEL.md](LAPTOP-TUNNEL.md). Rotating one never touches the other.

## Setup

Done so far: both `.age` files exist, the phone tunnel is set up and its public
key is in `photo-sync.nix`, the router forwards UDP 51821, and the phone's
Syncthing device ID is set (step 4/6). What is left: `git add` the `.age`
files, rebuild (step 6), the phone steps (5, 7) and the
[first full sync](#first-full-sync).

### 1. Desktop WireGuard keys (agenix)

From the repo root on devtower-intel, in `nix develop`, with the key material
on tmpfs (`TMPDIR` keeps agenix's own cleartext copy there too, as `/tmp` is on
disk; piped input skips the editor):

```bash
d=$(mktemp -d -p "$XDG_RUNTIME_DIR")
(umask 077; wg genkey > "$d/private.key"; wg genpsk > "$d/psk.key")
wg pubkey < "$d/private.key"     # desktop public key, for the phone (step 2)

TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-home-devtower-intel-private < "$d/private.key"
TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-home-devtower-intel-phone-psk < "$d/psk.key"
shred -u "$d"/*.key && rmdir "$d"

git add secrets/wireguard-home-devtower-intel-private.age \
        secrets/wireguard-home-devtower-intel-phone-psk.age
```

Flakes only see tracked files: an untracked `.age` counts as missing.

To read the keys back later (from `secrets/`, where `agenix-rules.nix` keeps
agenix free of warnings):

```bash
cd secrets
# desktop public key (not secret)
agenix -d wireguard-home-devtower-intel-private.age -i ~/.ssh/id_ed25519_agenix | wg pubkey
# the PSK, to type into the phone (secret: do not paste it anywhere else)
agenix -d wireguard-home-devtower-intel-phone-psk.age -i ~/.ssh/id_ed25519_agenix
```

Once the tunnel runs, `sudo wg show wg-home public-key` or
`sudo sh -c 'wg pubkey < /run/agenix/wireguard-home-devtower-intel-private'`
also work (the files are root-only, so the `<` redirect must run as root:
`sudo wg pubkey < file` fails with "permission denied").

### 2. Phone WireGuard tunnel

In the **WireGuard** Android app: **+** → **Create from scratch**.

- **Name**: `home`
- **Interface**
  - **Private key**: tap the generate icon (the key never leaves the phone)
  - **Addresses**: `10.200.0.2/32`
  - **Listen port**, **DNS servers**, **MTU**: leave empty
  - **Applications**: **All applications** (only `10.200.0.1/32` goes through
    the tunnel anyway), or include only Syncthing-Fork
- **Add peer**
  - **Public key**: the desktop public key from step 1
  - **Pre-shared key**: the PSK from step 1. Type it in, or with the phone on
    USB (USB debugging on) and the field focused, type it from the desktop:

    ```bash
    cd secrets
    adb shell input text "$(agenix -d wireguard-home-devtower-intel-phone-psk.age -i ~/.ssh/id_ed25519_agenix)"
    ```

    Caveat: while `adb` runs, the PSK is on its command line, which any local
    user or service account can read from `/proc`. Typing the PSK by hand
    avoids that; `adb` is harmless for the public key. Do not send the PSK
    through a messaging app, clipboard sync or a generic QR-scanner app; those
    can keep a copy.
  - **Persistent keepalive**: `25`
  - **Endpoint**: `<DDNS name>:51821` (or the current public IP, `:51821`)
  - **Allowed IPs**: `10.200.0.1/32` (split tunnel: nothing else goes through it)

Save, then copy the phone's **Public key** shown under Interface into
`peer.publicKey` in `photo-sync.nix` (step 6).

### 3. Router port forward

The router forwards **UDP 51821** (and 51822 for the laptop) to devtower-intel,
`192.168.1.183` on `eno1` (MAC `a8:5e:45:a7:cb:66`, keep its DHCP
reservation). Dynamic DNS is on the router's **DynDNS IPv4** page; use that name
as the phone's endpoint.

**Home Wi-Fi and NAT loopback**: at 02:00 on Sunday or Wednesday the phone is
most likely at home on Wi-Fi, where it will still dial the public IP or DDNS
name. That only works if the router supports NAT loopback (hairpin NAT). Test
it: on home Wi-Fi,
turn the `home` tunnel on and check that `sudo wg show wg-home` shows a recent
handshake. If it does not, either:

- add a local DNS entry on the router that resolves the DDNS name to
  `192.168.1.183` while on the LAN (split DNS), or
- create a second tunnel on the phone (`home-lan`, same keys, endpoint
  `192.168.1.183:51821`) and use that one at home. The WireGuard app has no
  per-network endpoint, so you have to switch between them yourself.

### 4. Phone Syncthing device ID

Install **Syncthing-Fork** (F-Droid or Play Store; package
`com.github.catfriend1.syncthingandroid`) and open it once. Copy its device ID:
menu → **Show device ID**. (Done: it is set in `photo-sync.nix`. A new phone,
or a reinstall of Syncthing-Fork, gets a new ID; set it there and rebuild.)

### 5. Phone always-on requirements

The Sunday and Wednesday windows open without anyone touching the phone, so the
phone has to be ready all the time:

- **Always-on VPN**: Android Settings → Network & internet → VPN → WireGuard
  (gear icon) → **Always-on VPN** on. Leave "Block connections without VPN"
  **off**: the tunnel is split, so other traffic still uses the normal network.
  The WireGuard app must have the `home` tunnel turned on.
- **One VPN at a time**: Android allows only one active VPN app. While `home`
  is always on, you cannot also run the Mullvad app (or any other VPN) on the
  phone. If you do, the tunnel drops and that window's backup is missed
  until the next window (Sunday or Wednesday) or a manual sync.
- **Battery**: Android Settings → Apps → Syncthing-Fork → Battery →
  **Unrestricted**, and do the same for WireGuard. Otherwise Android may stop
  them overnight.
- **Syncthing-Fork run conditions** (Settings → Run conditions): make sure
  they allow syncing at 02:00 on Sunday and Wednesday. If you limit it to
  Wi-Fi and/or
  charging, the phone must be on home Wi-Fi (or charging) then. Check whether
  "run on mobile data" is on if you want uploads while away; it may be off by
  default.

### 6. Syncthing device ID and rebuild

In `hosts/devtower-intel/photo-sync.nix` (already set, together with the
phone's WireGuard `peer.publicKey`):

```nix
photoSync.phoneSyncthingId = "ZIHRVLO-SZC2RIN-HBV2VVG-HTBIKYQ-42VVVFC-2DGYZF2-MBWVADF-TYT73AK";
```

Commit, then rebuild (`just rebuild`, full stage). The warnings about
`wg-home` and the Syncthing device ID should be gone. Check the tunnel side:

```bash
sudo wg show wg-home            # listening port 51821, peer = phone
systemctl status wireguard-wg-home wg-home-mullvad-bypass
```

Once `sudo wg show wg-home` shows a handshake with the agenix keys, the old
plaintext key files from the earlier setup can go:

```bash
sudo shred -u /var/lib/desktop-secrets/home-wg-private.key \
              /var/lib/desktop-secrets/home-wg-phone-psk.key
```

### 7. Syncthing-Fork on the phone

**All files access**: Android Settings → Apps → Special app access → **All
files access** → Syncthing-Fork → **Allow** (Syncthing-Fork also asks for it
on first start). Without it the app cannot read most of internal storage.
Even with it, Android 11 and later hide `Android/data` and `Android/obb` from
every app, which is why they are ignored below.

Then, in Syncthing-Fork:

1. **Settings → Connections**: turn **off** Global discovery, Local discovery,
   Enable relaying and Enable NAT traversal. (Run conditions: see step 5.)
2. **Devices → +**:
   - **Device ID**: the desktop's ID (on the desktop:
     `sudo systemctl start syncthing`, then the GUI at
     <http://127.0.0.1:8384> → Actions → Show ID, or the `myID` field of
     `/rest/system/status` with the `curl` command under [Verify](#verify),
     replacing the URL with `http://127.0.0.1:8384/rest/system/status` and the
     `jq` filter with `.myID`)
   - **Name**: `devtower-intel`
   - **Addresses**: `tcp://10.200.0.1:22000`
3. **Folders → +**, five times. Folder type **Send only** for all five, each
   shared with `devtower-intel`. The IDs must match exactly:

   | Folder label | Folder ID | Directory | Folder type |
   |--------------|-----------|-----------|-------------|
   | Pixel 8 Pro DCIM | `pixel-8-pro-dcim` | `/storage/emulated/0/DCIM` | Send only |
   | Pixel 8 Pro Pictures | `pixel-8-pro-pictures` | `/storage/emulated/0/Pictures` | Send only |
   | Pixel 8 Pro Movies | `pixel-8-pro-movies` | `/storage/emulated/0/Movies` | Send only |
   | Pixel 8 Pro storage | `pixel-8-pro-storage` | `/storage/emulated/0` | Send only |
   | Pixel 8 Pro WhatsApp databases | `pixel-8-pro-whatsapp-databases` | `/storage/emulated/0/Android/media/com.whatsapp/WhatsApp/Databases` | Send only |

   If the folder picker does not offer the root of internal storage or the
   `Android/media/...` path, type the directory in. Syncthing-Fork may warn
   that the storage folder contains other folders; that is expected (the
   ignore patterns below keep them apart).

4. **Ignore patterns** (folder → **Ignore patterns**). Ignore patterns are
   not synced between devices: the desktop has the same lists (as a second
   line of defence), but the phone needs its own copy, or it scans and offers
   everything. Add them **before** the first window, so the phone never scans
   the excluded paths (the desktop is unreachable outside a window anyway).

   DCIM, Pictures, Movies and WhatsApp databases:

   ```
   .thumbnails
   .trashed-*
   .pending-*
   ```

   Storage (`pixel-8-pro-storage`), exactly this (a leading `/` means "at the
   top of internal storage only"; lines starting with `//` are comments):

   ```
   // Sent by their own folders
   /DCIM
   /Pictures
   /Movies
   /Android/media/com.whatsapp/WhatsApp/Databases
   // Unreadable to apps since Android 11; app data is not backed up
   /Android/data
   /Android/obb
   // Other people's WhatsApp statuses (a 24-hour cache)
   /Android/media/com.whatsapp/WhatsApp/Media/.Statuses
   .thumbnails
   .trashed-*
   .pending-*
   ```

   (`.thumbnails`: Android's thumbnail cache; `.trashed-*`: items in the
   Photos/Files bin; `.pending-*`: half-written captures and downloads; these
   three match at any depth.)

The desktop side is fully declarative (`overrideDevices`/`overrideFolders`):
it already knows the phone and the five folders, so there is nothing to accept
in the desktop GUI. Changes made in the desktop GUI are reverted on the next
start.

**Never click "Revert Local Changes"** on these folders in the desktop GUI. On
a receive-only folder it deletes every file the phone does not have, which is
exactly what the archive folders are for. Versioning would move them into
`.stversions/` rather than lose them, but restoring them is tedious.

What to expect in the desktop GUI (this is normal for an archive):

- **Local Additions** before the phone first connects, and afterwards for any
  adb-copied file the phone no longer has. These files stay where they are.
- The folder may stay **Out of Sync**, or the phone may show the desktop below
  100%, once photos are deleted on the phone: `ignoreDelete` deliberately
  leaves those deletions unapplied.
- Files copied with adb that are identical to the phone's are reused without
  re-transfer (Syncthing hashes both sides on the first run). Files whose
  content differs are replaced by the phone's version, with the old copy
  moved into `.stversions/` (or kept as a `.sync-conflict-*` file).

**First start**: the very first time Syncthing starts (no
`~/.config/syncthing/config.xml` yet) it runs with Syncthing's own defaults for
a few seconds until `syncthing-init` applies the settings above. During that
window it listens on all interfaces (reachable only from trusted interfaces
such as `tailscale0`; the firewall still blocks 22000 elsewhere) and may
contact global discovery and relays. Every later start reuses the saved
config. To be on the safe side, do the first start yourself
(`sudo systemctl start syncthing`) and confirm with the GUI (Actions →
Settings → Connections) that discovery and relays are off.

## Manual sync

```bash
sudo systemctl start syncthing.service             # opens a 6-hour window now
sudo systemctl stop syncthing.service              # end it early
```

To keep a manual run going past 6 hours, disarm both timers (see
[First full sync](#first-full-sync) for why stopping only the stop timer is
not enough):

```bash
sudo systemctl stop photo-sync.timer photo-sync-stop.timer
# ... when finished:
sudo systemctl stop syncthing.service
sudo systemctl start photo-sync.timer              # back to Sun/Wed 02:00
```

The phone has to be on the tunnel (WireGuard `home` on) with Syncthing-Fork
running and its run conditions met.

## First full sync

The first run sends all of internal storage (often tens to a few hundred GB),
which will not fit in one 6-hour window. Do it once by hand, at home, with the
phone on Wi-Fi and on the charger, and without the time limit:

```bash
df -h ~/Data                                       # room on the WD?
sudo systemctl start syncthing.service             # also arms photo-sync-stop.timer
sudo systemctl stop photo-sync.timer photo-sync-stop.timer   # no 02:00 tick, no 6-hour stop
systemctl list-timers photo-sync.timer photo-sync-stop.timer # should list nothing now
```

Watch progress in the GUI (<http://127.0.0.1:8384>) or with the `curl` under
[Verify](#verify) for each folder ID (`pixel-8-pro-storage` is the large one).
Keep Syncthing-Fork in the foreground now and then if Android pauses it. When
every folder shows **Up to Date** (or only the expected **Local Additions**):

```bash
sudo systemctl stop syncthing.service
sudo systemctl start photo-sync.timer              # back to Sun/Wed 02:00
```

Notes:

- Anything that restarts `syncthing.service` during the run (a crash and
  `Restart=on-failure`, or a `nixos-rebuild switch` that changes the unit)
  re-arms `photo-sync-stop.timer` for 6 hours (it is `PartOf=` the service).
  Run the `stop photo-sync.timer photo-sync-stop.timer` line again after a
  restart, and check with the `list-timers` line.
- Why `photo-sync.timer` has to be stopped too: a start job for
  `syncthing.service` (the Sunday or Wednesday 02:00 tick, or a missed one
  caught up by `Persistent=true`) also starts the units it `Wants=`, even
  while the service is already running. That re-arms a stopped
  `photo-sync-stop.timer` for a fresh 6 hours, which would end a multi-day
  first sync mid-way.
- A **reboot**, or a `nixos-rebuild switch` that changes `photo-sync.timer`,
  starts `photo-sync.timer` again (it is wanted by `timers.target`). After
  either, run the `stop` line again if the first sync is still going.
- Interrupting is harmless: the next window (or the next manual start)
  carries on where this one stopped.

## Not backed up

Syncthing sees only the files an app with **All files access** can read in
internal shared storage. Not covered, so plan for these separately:

- **Apps themselves** and their **private data** (`/data/data/...`, plus
  `Android/data` and `Android/obb`, which Android 11+ hides from other
  apps): app settings, logins, game saves, offline content. Use Google's
  device backup (Settings → System → Backup) and each app's own export or
  cloud sync.
- **SMS/MMS, call log, contacts, calendar**, unless exported into storage
  (e.g. an SMS backup app writing to `Download/`, or a `.vcf` export).
  Normally these come back from the Google account / Google One backup.
- **Authenticator, banking and other security apps** (2FA seeds, passkeys,
  wallet cards). These are deliberately not exportable as files; use each
  app's own transfer or recovery codes. Keep recovery codes somewhere other
  than the phone (Dashlane).
- **WhatsApp chats as such**: only WhatsApp's own **encrypted local backups**
  (the `Databases` folder) are copied. They can be restored only by WhatsApp,
  on a phone verified with the **same phone number**; if end-to-end encrypted
  backups are turned on, also the **E2E backup password or 64-digit key**
  (keep it in Dashlane). Exactly when WhatsApp offers a local restore (for
  example when a Google Drive backup also exists) is up to WhatsApp and has
  changed between versions; test it before relying on it. WhatsApp media
  (photos, voice notes) is in `Android/media/com.whatsapp/WhatsApp/Media` and
  goes with the storage folder; other people's statuses are skipped.
- **Files whose names Windows does not allow**. The data drive is NTFS,
  mounted with NTFS-3G's `windows_names` (so Windows and VeraCrypt can still
  open everything on it; `hosts/devtower-intel/data-pair.nix`). NTFS-3G then
  refuses to create names that contain any of `: * ? " < > | \`, end in a
  space or a dot, or are a reserved DOS name (`CON`, `PRN`, `AUX`, `NUL`,
  `COM1`–`COM9`, `LPT1`–`LPT9`, in any case, also with an extension, such as
  `con.txt`). Android allows such names, and Syncthing on Linux does not
  rename them, so each one fails to arrive in every window: the folder stays
  **Out of Sync** with failed items, and that file is missing from the
  backup. Check for them after each sync ([Verify](#verify)) and rename them
  on the phone. Do not drop `windows_names` to work around this.
- **The ignored files**: thumbnail caches, binned items (`.trashed-*`),
  half-written files (`.pending-*`).
- **Anything changed since the last window** (up to 3–4 days).
- **SIM/eSIM, Wi-Fi passwords, device settings**: Google device backup.

## Restore onto a new phone

The desktop folders are **receive-only**: they never send anything, so
Syncthing alone cannot copy the backup back. Copy it with `adb` (USB debugging
on; works also where MTP hides `Android/`), or with MTP via a file manager.
Leave out Syncthing's own `.stfolder`, `.stversions` and `.stignore`.

0. On the desktop, make sure Syncthing is stopped
   (`sudo systemctl stop syncthing.service`), then delete the partial
   downloads a window can leave behind when it ends mid-transfer
   (`.syncthing.<name>.tmp`, at any depth; Syncthing itself removes them
   only on a later run), so they are not copied onto the phone:

   ```bash
   find ~/Data/personal/phone/pixel-8-pro ~/Data/personal/photos/pixel-8-pro/{DCIM,Pictures,Movies} \
     -name '.syncthing.*.tmp' -type f -print -delete
   ```

1. Set up the new phone as usual (Google restore for apps, SMS, contacts).
   Do **not** open WhatsApp yet.
2. Install WhatsApp but **do not open it**. Then copy the chat backups into
   place first. From the desktop:

   ```bash
   src=~/Data/personal/phone/pixel-8-pro
   dst=/sdcard/Android/media/com.whatsapp/WhatsApp/Databases
   adb shell mkdir -p "$dst"
   for f in "$src"/whatsapp-databases/*; do adb push "$f" "$dst/"; done
   ```

   (The `*` glob skips the dot-entries `.stfolder` and `.stversions`.) Older
   copies are in `whatsapp-databases/.stversions/` for up to 30 days, if the
   newest one does not restore.
3. Copy the rest of internal storage and the photos, skipping Syncthing's
   files:

   ```bash
   push_dir() {  # push_dir <desktop folder> <phone dir>; top-level entries only
     local f
     for f in "$1"/* "$1"/.[!.]*; do
       [ -e "$f" ] || continue
       case ${f##*/} in .stfolder|.stversions|.stignore) continue ;; esac
       adb push "$f" "$2/"
     done
   }
   push_dir ~/Data/personal/phone/pixel-8-pro/storage /sdcard
   for d in DCIM Pictures Movies; do
     adb shell mkdir -p "/sdcard/$d"
     push_dir ~/Data/personal/photos/pixel-8-pro/$d "/sdcard/$d"
   done
   ```

   `storage/` also contains `Android/media/...` (WhatsApp media and other
   apps' shared media); `adb push` merges it into the existing directories.
   The photo folders are an archive, so they hold photos deleted from the old
   phone too; copy a subset instead if that is too much.
4. Open WhatsApp, verify the same number, and choose to restore from the
   local backup when offered (with the E2E password or key if E2E backups
   were on). Then let it finish restoring media.
5. Set up WireGuard and Syncthing-Fork as in [Setup](#setup) steps 2, 4, 5
   and 7. The new phone has a new Syncthing device ID: set it as
   `photoSync.phoneSyncthingId` in `photo-sync.nix` and rebuild. Its first
   scan then hashes everything again, but files identical to the desktop's
   are not re-sent.

**Alternative, Syncthing only (advanced)**: during one manual window, set each
desktop folder to **Send Only** in the desktop GUI and the matching new-phone
folder to **Receive Only**; the desktop then sends its copy (including the
archive's extra files, not `.stversions/`). Afterwards set the phone folders
to **Send Only**. The desktop's change is undone at the next Syncthing start
(`syncthing-init` re-applies the declared receive-only folders). This is
slower and easy to get wrong (Receive Only on the phone with the old ignore
patterns, or Send Only on both sides by mistake); `adb` is the recommended
route.

## Verify

```bash
systemctl list-timers photo-sync.timer photo-sync-stop.timer   # next: Sun or Wed 02:00
systemctl status syncthing syncthing-init
sudo wg show wg-home                  # "latest handshake" within the last ~2 min
journalctl -u syncthing -b            # "Established secure connection to ..."

# Folder state (completion %, need/inSync bytes):
curl -s -H "X-API-Key: $(grep -oP '(?<=<apikey>)[^<]+' ~/.config/syncthing/config.xml)" \
  'http://127.0.0.1:8384/rest/db/status?folder=pixel-8-pro-dcim' | jq '{state, needFiles, inSyncFiles}'
```

Files that could not be written (for example names the NTFS drive refuses,
see [Not backed up](#not-backed-up)); an empty list means none. Run it for
each folder ID, especially `pixel-8-pro-storage`:

```bash
curl -s -H "X-API-Key: $(grep -oP '(?<=<apikey>)[^<]+' ~/.config/syncthing/config.xml)" \
  'http://127.0.0.1:8384/rest/folder/errors?folder=pixel-8-pro-storage' | jq -r '.errors[]? | "\(.path): \(.error)"'
```

Or open <http://127.0.0.1:8384> while Syncthing runs: the phone should show
**Connected** and new files should arrive in the five folders. The folders
may show **Local Additions** or **Out of Sync** for the reasons in step 7; that
is expected. Do not click **Revert Local Changes**.

Firewall checks:

```bash
sudo iptables -t mangle -S wg-home-pre          # replies, TCP 22000 from 10.200.0.2, then DROP
sudo nft list table inet wg_home_mullvad_bypass  # only with Mullvad enabled
```

## Troubleshooting

- **No handshake**: check the router forward (UDP 51821 → the desktop's current
  LAN IP), the endpoint on the phone, and that both public keys and the PSK
  match. `sudo wg show wg-home` shows the endpoint the phone last used.
- **`wireguard-wg-home` skipped**: a `/run/agenix/wireguard-home-*` file is
  missing (the units have `ConditionPathExists`); check
  `journalctl -b | grep agenix` for a decryption error.
- **Keys rotated**: re-encrypt with step 1's `edit-secret` lines, commit and
  rebuild. The units carry a hash of the `.age` files (`restartTriggers`), so
  the rebuild restarts `wireguard-wg-home`. A new PSK or desktop public key
  must also be entered on the phone.
- **Handshake but Syncthing never connects**: is Syncthing running
  (`systemctl status syncthing`)? Is `~/Data` mounted? Syncthing refuses to
  start without it (`RequiresMountsFor`).
- **Works with Mullvad off, not on**: `systemctl status wg-home-mullvad-bypass`;
  with Mullvad connected, compare `sudo nft list table inet mullvad` (its
  `ct mark 0x00000f41 accept` rules) and `ip rule` (the
  `not fwmark 0x6d6f6c65` rule) with the marks above.
- **Folder shows "Folder marker missing"**: the `.stfolder` marker is gone
  (for example `~/Data` was not mounted). Recreate it with
  `mkdir ~/Data/personal/photos/pixel-8-pro/DCIM/.stfolder` (and likewise
  for the other photo folders, `~/Data/personal/phone/pixel-8-pro/storage`
  and `.../whatsapp-databases`) once the drive is mounted.
- **Storage folder offers DCIM/Pictures/Movies or WhatsApp databases twice,
  or "permission denied" on `Android/data`**: the phone's ignore patterns for
  `pixel-8-pro-storage` are missing or mistyped (step 7). The desktop ignores
  the same paths, so nothing is stored twice, but the phone wastes time
  scanning them.
- **Folder stays "Out of Sync" with failed items** (GUI: the folder's
  **Failed Items** list; or the `rest/folder/errors` check under
  [Verify](#verify)), with errors such as "invalid argument" or "no such
  file or directory" on create: most likely a file name the NTFS drive
  refuses (`:` `?` `*` `"` `<` `>` `|` `\`, a trailing space or dot, or a
  reserved name such as `aux.txt`). Rename the file on the phone; the next
  window picks up the renamed copy. Everything else in the folder is still
  backed up.
- **WhatsApp backup changed during the 02:00 window**: WhatsApp's nightly
  backup also runs around 02:00. Syncthing retries a file that changes while
  it is sent, so this only delays it until later in the window or the next
  one.
