# Laptop Tunnel (laptop-intel → devtower-intel)

A private WireGuard tunnel from laptop-intel to devtower-intel, so the laptop
can work as a thin client from anywhere: kitty + neovim over `ssh devtower`,
with the heavy apps and storage drives on the desktop, whose `~/Data` also
appears on the laptop at `~/devtower` (sshfs, mounted on first access).

It is a separate tunnel from the phone's `wg-home`
([PHONE-PHOTO-SYNC.md](PHONE-PHOTO-SYNC.md)): its own interface, UDP port,
subnet, desktop private key and PSK. If either device is compromised, only
that tunnel's keys need rotating.

| Piece | Where | What it does |
|-------|-------|--------------|
| `modules/network/wireguard-home.nix` | module (desktop) | One WireGuard server per `tunnels.<name>`, firewall, Mullvad exclusion |
| `hosts/devtower-intel/laptop-tunnel.nix` | host (desktop) | `tunnels.laptop`: `wg-laptop`, UDP 51822, `10.201.0.1/24` |
| `hosts/devtower-intel/laptop-tunnel.nix` | host (desktop) | Also authorises the laptop's two SSH public keys for `sam-desktop`, and the sshfs key's SFTP jail (port 2222) |
| `modules/network/wireguard-devtower.nix` | module (laptop) | `wg-devtower` client, split tunnel, `ssh devtower` alias, SSH keys, `~/devtower` sshfs automount |
| `hosts/laptop-intel/configuration-full.nix` | host (laptop) | Enables the client and the mount; the desktop's public key goes here, the endpoint comes from an agenix secret |

```
laptop-intel                                   devtower-intel
wg-devtower 10.201.0.2 ── WireGuard, UDP 51822 ──► wg-laptop 10.201.0.1
  (split tunnel: 10.201.0.1/32 only)               TCP 22 (SSH), TCP 2222 (SFTP jail),
                                                   TCP 22000 (Syncthing)
                         via router port forward   everything else dropped
```

- **Locked down on the desktop**: `wg-laptop` is not a trusted interface. The
  only new connections the laptop may open are TCP 22, 2222 and 22000 to
  `10.201.0.1`; everything else arriving on `wg-laptop` is dropped in mangle
  PREROUTING, before Docker, Tailscale or any other open port sees it.
- **Outbound only on the laptop**: new inbound connections on `wg-devtower` are
  dropped, so the desktop cannot open anything on the laptop through it.
- **Split tunnel**: only `10.201.0.1/32` goes through it. No DNS is set.
- **Mullvad**: on the desktop, `wg-laptop-mullvad-bypass` marks the tunnel's
  traffic as excluded from Mullvad (the same as `wg-home`), and UDP 51822 is a
  reserved local port. On the laptop, the tunnel's own UDP to the endpoint gets
  an `ip rule to <endpoint IP> ipproto udp dport 51822 lookup main priority 50`
  so the handshake does not go through `mullvad0` (other traffic to the home
  IP still does). It is added before the peer gets its endpoint, so before
  the first handshake, and moved when the address changes. With the kill
  switch on, one `OUTPUT` ACCEPT for UDP to port 51822 (`endpointPort`; the
  address is not known when the firewall is built) is inserted ahead of its
  final REJECT.
- **Endpoint (secret)**: the home address is not in this public repo. It is
  the agenix secret `wireguard-devtower-endpoint-laptop-intel.age`, one line
  `<WAN IPv4 or DDNS name>:51822` ([step 3](#3-router-and-endpoint-secret)).
  wg-quick cannot take an endpoint from a file, so the peer is set up
  without one; `postUp` reads `/run/agenix/wireguard-devtower-endpoint`,
  checks it (one `host:port`, IPv4 or a DNS name, port 51822; anything else
  fails the start with the reason in `journalctl -u wg-quick-wg-devtower`),
  resolves a name to IPv4, adds the `ip rule` and then runs `wg set
  wg-devtower peer … endpoint <IP>:51822 persistent-keepalive 25`.
  `wg-devtower-endpoint.timer` re-checks the file (and re-resolves a name)
  every 5 minutes while the tunnel is up; if the address changed it moves the
  `ip rule` and the peer's endpoint. Re-encrypting the file and rebuilding
  restarts the tunnel (`restartTriggers`). `wg-quick-wg-devtower` retries
  every 30 s if it fails to start (DNS not working yet at boot, a malformed
  file) instead of staying failed.
- **SSH**: the desktop's sshd (full stage) listens on port 22. Only keys
  can log in, and the firewall accepts port 22 only from the WireGuard tunnels,
  not from the LAN or Tailscale.
  The laptop pins the desktop's host key (the `devtower-intel` recipient in
  `secrets/secrets.nix`) in `/etc/ssh/ssh_known_hosts` for both `devtower`
  and `10.201.0.1`. Two laptop keys are authorised for `sam-desktop`, see
  [SSH keys and the ~/devtower mount](#ssh-keys-and-the-devtower-mount).
- **Syncthing**: only the port is open. The desktop's Syncthing is the phone
  backup window: it listens on `10.200.0.1` and knows only the phone.
  Syncing with the laptop needs follow-up work.

Keys and the laptop's endpoint are agenix secrets (`secrets/secrets.nix`),
decrypted at activation to `/run/agenix/` (root, 0400). Until a `.age` file
is git-tracked, both rebuilds still work: the tunnel is left out on that side
and the rebuild warning says exactly what to run. On the
desktop only the full stage can decrypt (`age.identityPaths`); the other
stages leave `wg-laptop` out with a warning.

| Secret | Recipients | Holds |
|--------|------------|-------|
| `wireguard-laptop-devtower-intel-private.age` | `devtowerIntelKeys` | desktop `wg-laptop` private key |
| `wireguard-laptop-devtower-intel-psk.age` | `devtowerIntelKeys` | PSK, desktop copy |
| `wireguard-devtower-laptop-intel-private.age` | `laptopIntelKeys` | laptop `wg-devtower` private key |
| `wireguard-devtower-laptop-intel-psk.age` | `laptopIntelKeys` | the same PSK, laptop copy |
| `wireguard-devtower-endpoint-laptop-intel.age` | `laptopIntelKeys` | the desktop's endpoint, one line `<WAN IPv4 or DDNS name>:51822` |
| `ssh-devtower-login-laptop-intel.age` | `laptopIntelKeys` | laptop login key for `sam-desktop` (itself passphrase-protected) |
| `ssh-devtower-sshfs-laptop-intel.age` | `laptopIntelKeys` | laptop sshfs key for `sam-desktop` (no passphrase; SFTP jail on port 2222, the data drive only) |

## Setup

Done so far: the four key and PSK `.age` files exist, both public keys are
set (`peer.publicKey` in `hosts/devtower-intel/laptop-tunnel.nix`,
`serverPublicKey` in `hosts/laptop-intel/configuration-full.nix`), and the
router forwards UDP 51822. What is left, in this order: create the endpoint
secret (step 3), `git add` all five `.age` files, commit, then rebuild both
(step 4).

### 1. Keys (agenix)

From the repo root on devtower-intel, in `nix develop`, with all key material
on tmpfs (`$XDG_RUNTIME_DIR`; `TMPDIR` keeps agenix's own cleartext copy there
too, as `/tmp` is on disk). `just edit-secret` encrypts with
`-i ~/.ssh/id_ed25519_agenix` and copies piped stdin without opening an editor.
The PSK is generated once and encrypted twice, once per device:

```bash
d=$(mktemp -d -p "$XDG_RUNTIME_DIR")
(umask 077
  wg genkey > "$d/desktop.key"
  wg genkey > "$d/laptop.key"
  wg genpsk > "$d/psk.key")

wg pubkey < "$d/desktop.key"   # serverPublicKey on the laptop (step 2)
wg pubkey < "$d/laptop.key"    # peer.publicKey on the desktop (step 2)

TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-laptop-devtower-intel-private < "$d/desktop.key"
TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-laptop-devtower-intel-psk < "$d/psk.key"
TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-devtower-laptop-intel-private < "$d/laptop.key"
TMPDIR=$XDG_RUNTIME_DIR just edit-secret wireguard-devtower-laptop-intel-psk < "$d/psk.key"
shred -u "$d"/*.key && rmdir "$d"

git add secrets/wireguard-laptop-devtower-intel-{private,psk}.age \
        secrets/wireguard-devtower-laptop-intel-{private,psk}.age
```

Flakes only see tracked files: an untracked `.age` counts as missing.

A public key can be read back later without touching the plaintext on disk
(from `secrets/`; `secrets/agenix-rules.nix` keeps agenix quiet there):

```bash
cd secrets
agenix -d wireguard-laptop-devtower-intel-private.age -i ~/.ssh/id_ed25519_agenix | wg pubkey
# or, on a running desktop (the key file is root-only, so redirect as root):
sudo sh -c 'wg pubkey < /run/agenix/wireguard-laptop-devtower-intel-private'
sudo wg show wg-laptop public-key
```

### 2. Public keys

Both are set (not secret):

- desktop, `hosts/devtower-intel/laptop-tunnel.nix`: `peer.publicKey` = the
  laptop's public key
- laptop, `hosts/laptop-intel/configuration-full.nix`: `serverPublicKey` = the
  desktop's `wg-laptop` public key

### 3. Router and endpoint secret

The router forwards **UDP 51822** (and 51821 for the phone) to devtower-intel,
`192.168.1.183` (MAC `a8:5e:45:a7:cb:66`, keep its DHCP reservation). Dynamic
DNS is set up on the router's **DynDNS IPv4** page.

The laptop reads the endpoint from
`secrets/wireguard-devtower-endpoint-laptop-intel.age`
(`networking.wireguard-devtower.endpointFromSecret = true;`, the default
while `endpoint` is null): one line `<host>:51822`, where `<host>` is the
router's WAN IPv4 address or, later, its DDNS name. Surrounding whitespace
and the trailing newline are ignored; the port must be 51822
(`endpointPort`), which the laptop's kill-switch exception is built from.

Create it **before** rebuilding either machine (step 4), on devtower-intel
at home, from the repo root in `nix develop`. Mullvad must not be connected,
or `curl` must run under `mullvad-exclude`, otherwise ifconfig.me reports
the Mullvad exit address instead of the router's:

```bash
cd secrets
ip=$(curl -4 -fsS https://ifconfig.me) && echo "$ip"   # compare with the router's WAN IPv4
printf '%s:51822\n' "$ip" | TMPDIR=$XDG_RUNTIME_DIR agenix -e wireguard-devtower-endpoint-laptop-intel.age
git add wireguard-devtower-endpoint-laptop-intel.age
cd ..
```

This is the same as the one-liner
`cd secrets && printf '%s:51822\n' "$(curl -4 -s https://ifconfig.me)" | TMPDIR=$XDG_RUNTIME_DIR agenix -e wireguard-devtower-endpoint-laptop-intel.age && git add wireguard-devtower-endpoint-laptop-intel.age`,
except that a failed `curl` stops it instead of encrypting `:51822` (which
the laptop would reject at runtime). Why it works without `-i`: agenix finds
`agenix-rules.nix` in `secrets/` (which imports `secrets.nix`, where the
file's recipients are `laptopIntelKeys`), and when stdin is not a terminal
it encrypts stdin as the new contents without decrypting the old file, so no
identity is needed. `TMPDIR` keeps agenix's temporary cleartext copy on
tmpfs. The address only ever reaches your terminal, the encrypted file and,
on the laptop, root-only `/run/agenix/wireguard-devtower-endpoint`.

**Changing it later** (the DDNS name instead of the IP, or a new WAN IP):
re-encrypt the same file and rebuild the laptop only; the rebuild restarts
`wg-quick-wg-devtower` with the new endpoint.

```bash
cd secrets
printf '%s:51822\n' '<ddns-host>' | TMPDIR=$XDG_RUNTIME_DIR agenix -e wireguard-devtower-endpoint-laptop-intel.age
git add wireguard-devtower-endpoint-laptop-intel.age && cd ..
```

With the WAN IP in the file, a changed home IP breaks the tunnel until the
file is updated; a DDNS name is re-resolved every 5 minutes, so it is the
better long-term value.

**On the home LAN**: the public endpoint only works from inside the house if
the router supports NAT loopback (hairpin NAT). If it does not, either add a
split-DNS entry on the router resolving the DDNS name to `192.168.1.183`, or
encrypt `192.168.1.183:51822` into the same file while at home (rebuild to
switch, and back again before leaving).

**Advanced alternative, not recommended**: `endpointFromSecret = false;`
with a literal `networking.wireguard-devtower.endpoint = "<host>:51822";`
also works (setting both is an evaluation error), but `configuration-full.nix` is in
this **public** repository and the value also lands in the world-readable
Nix store. Never put the home IP there; at most a DDNS name you are happy to
publish.

### 4. Rebuild both

```bash
# devtower-intel (full stage)
just rebuild

# laptop-intel (after pulling the commit with the five .age files)
just rebuild
```

The `wg-laptop` and `wg-devtower` warnings should be gone. The SSH key
warnings remain until step 5.

### 5. SSH keys and the ~/devtower mount

See [SSH keys and the ~/devtower mount](#ssh-keys-and-the-devtower-mount).

## SSH keys and the ~/devtower mount

The laptop has two ed25519 keys of its own for `sam-desktop` on the desktop:

| Key | Secret (laptop) | On the laptop | On the desktop (`authorized_keys`) | Used by |
|-----|-----------------|---------------|-------------------------------------|---------|
| Login | `ssh-devtower-login-laptop-intel.age` | `~sam-laptop/.ssh/ssh-devtower-login-laptop-intel` (sam-laptop, 0600, passphrase-protected) | `from="10.201.0.2"` | `ssh devtower` (kitty, neovim) |
| sshfs | `ssh-devtower-sshfs-laptop-intel.age` | `/run/agenix/ssh-devtower-sshfs` (root, 0400, no passphrase) | `/etc/ssh/laptop-sftp-authorized-keys/sam-desktop`, port 2222 only: `restrict,from="10.201.0.2",command="internal-sftp"`, chrooted | the `~/devtower` mount (run by root) |

- **Login key passphrase: Dashlane only.** Unlike the server keys
  (`modules/core/server-ssh-keys.nix`, which escrow the passphrase in a
  second `.age` file), there is deliberately no passphrase secret: it would be
  decryptable on the same laptop as the key, so anyone who could take the key
  from the laptop could take the passphrase too. Lose the passphrase and you
  generate a new key (below); until then, log in at the desktop itself
  (password login over SSH is off).
  `AddKeysToAgent yes` on the `devtower` alias caches it in a running
  ssh-agent after the first use.
- **Tunnel only** (`from="10.201.0.2"`, the laptop's tunnel address, for both
  keys). The `devtower` alias always connects to `10.201.0.1` through
  `wg-devtower`, at home too (with a home-LAN endpoint, step 3), so a LAN
  entry would never be used; leaving it out means a copied key, even with its
  passphrase, is also useless without the laptop's WireGuard key. Without the
  tunnel, there is no SSH fallback: log in at the desktop itself.
- **sshfs key: the data drive only, in a jail.** It needs no passphrase
  because root mounts it unattended (readable only by root on the laptop),
  so it is confined on the desktop by more than the key line:
  - It is not in `sam-desktop`'s normal `authorized_keys`. sshd reads it only
    for connections to **port 2222** (a `Match LocalPort 2222` block,
    `AuthorizedKeysFile /etc/ssh/laptop-sftp-authorized-keys/%u`), so on
    port 22 the key is simply refused. Port 2222 is open only on `wg-laptop`
    (a mangle `PREROUTING` rule drops it everywhere else, including
    `tailscale0` and `lo`) and accepts only public keys (no
    password), only for `sam-desktop`.
  - On port 2222 sshd chroots the session into `/srv/laptop-sftp` and forces
    `internal-sftp`. The jail holds just `Data/`, an automounted bind of
    `/mnt/data` (the encrypted WD, `~/Data`). `restrict` and
    `command="internal-sftp"` on the key line additionally refuse PTYs,
    forwarding and any shell or command ("This service allows sftp
    connections only.").
  - Why the jail matters: a forced SFTP command alone does not confine the
    *files*. Unjailed SFTP as `sam-desktop` can write
    `~/.ssh/authorized_keys` (adding a key that gets a shell), `~/.zshrc`,
    `~/.config/systemd/user/` or Hyprland autostart files, so whoever holds
    the sshfs key would effectively have a shell.
  - What it still allows: reading, changing and deleting anything on the
    data drive, as `sam-desktop`. Treat a leaked sshfs key (it needs the
    laptop's WireGuard key too, `from="10.201.0.2"`) as a risk to that drive,
    and revoke it (below).
- **Mount**: `/home/sam-laptop/devtower` ← `sam-desktop@10.201.0.1:/Data`, port
  2222 (the jail's `/Data`: the same as `/mnt/data` and `~/Data` on the
  desktop, the encrypted WD). systemd automount: mounted on
  first access, unmounted after 10 idle minutes, never part of boot (`noauto`,
  `nofail`); accessing it starts `wg-quick-wg-devtower` if it is down, and
  stopping the tunnel unmounts it first. sshfs reconnects after drops
  (`ServerAliveInterval=15`, `ServerAliveCountMax=3`). Files show as
  sam-laptop's (`uid`/`gid` options, default uid 1000: check `id -u
  sam-laptop` and set `networking.wireguard-devtower.sshfs.uid` if it
  differs); `allow_other` + `default_permissions` + `umask=0077` let only
  sam-laptop and root in (so every entry shows as `rwx------`: the desktop's
  NTFS drive has no meaningful Unix modes anyway).
  `sam-laptop` declares no fixed uid, so NixOS assigned one at first boot
  (1000 for the first normal user); check it once on the laptop, see
  [Verify](#verify). Host key checking uses
  only the pinned `/etc/ssh/ssh_known_hosts` (`StrictHostKeyChecking=yes`;
  the same host key is listed for `devtower`, `10.201.0.1` and, because ssh
  looks a non-22 port up that way, `[10.201.0.1]:2222`; root's own
  `known_hosts` is not used), with `BatchMode=yes` so a mount never waits for
  a prompt.

Both keys are left out on the laptop (with a rebuild warning) until their
`.age` files are git-tracked and the tunnel itself is configured; the desktop
leaves each public key out (with a warning) while it is `null`. The jail
needs the data drive to be configured on the desktop (`dataPair.data` in
`hosts/devtower-intel/disks.nix`); without it the desktop warns and leaves
port 2222 out.

### Generate the keys (on devtower-intel)

From the repo root on devtower-intel, in `nix develop`, with all key material
on tmpfs. Make the passphrase first with Dashlane's password generator and
save it there (or `openssl rand -base64 24`, then save that in Dashlane):

```bash
d=$(mktemp -d -p "$XDG_RUNTIME_DIR")
(umask 077
  # login key: ssh-keygen asks for the Dashlane passphrase twice
  ssh-keygen -t ed25519 -a 100 -C "sam-laptop@laptop-intel -> devtower" -f "$d/login"
  # sshfs key: no passphrase
  ssh-keygen -t ed25519 -a 100 -N "" -C "root@laptop-intel sshfs -> devtower" -f "$d/sshfs")

ssh-keygen -y -f "$d/login" >/dev/null && echo "passphrase OK"   # checks the Dashlane entry

TMPDIR=$XDG_RUNTIME_DIR just edit-secret ssh-devtower-login-laptop-intel < "$d/login"
TMPDIR=$XDG_RUNTIME_DIR just edit-secret ssh-devtower-sshfs-laptop-intel < "$d/sshfs"

cat "$d/login.pub"   # -> laptopTunnel.sshLoginPublicKey
cat "$d/sshfs.pub"   # -> laptopTunnel.sshfsPublicKey

shred -u "$d/login" "$d/sshfs" && rm -f "$d"/*.pub && rmdir "$d"
git add secrets/ssh-devtower-login-laptop-intel.age \
        secrets/ssh-devtower-sshfs-laptop-intel.age
```

`just edit-secret` encrypts to the recipients in `secrets/secrets.nix`
(`laptopIntelKeys`) and copies piped stdin without opening an editor. Only
the public lines are needed on the desktop. Note who can decrypt the files:
the laptop (host key and `sam-laptop`'s editing key) and the master and
recovery editing keys (`allUsers`), so your master editing key on this PC can
read both keys back, as it can every secret. The desktop's *host* key is not a
recipient, so its running system (root, agenix) cannot. The login key stays
protected by its Dashlane passphrase either way; the sshfs key does not.

Paste the two public lines into `hosts/devtower-intel/laptop-tunnel.nix`:

```nix
laptopTunnel = {
  sshLoginPublicKey = "ssh-ed25519 AAAA... sam-laptop@laptop-intel -> devtower";
  sshfsPublicKey = "ssh-ed25519 AAAA... root@laptop-intel sshfs -> devtower";
};
```

Commit, rebuild the desktop (full stage), pull and rebuild the laptop. The SSH
key warnings on both sides should be gone.

**Rotating or revoking**: generate a new pair the same way (re-run
`edit-secret` with the new file, paste the new public line, rebuild both).
To revoke at once, set the public key back to `null` on the desktop and
rebuild it.

### Use

```bash
ssh devtower          # asks for the Dashlane passphrase (once per ssh-agent session)
ls ~/devtower         # mounts the desktop's data drive (~/Data there) on first access
```

## USB devices from the laptop (USB/IP)

A USB device plugged into the laptop (a stick, a card reader, a hardware
key) can be used on the desktop while you work through `ssh devtower`.
`usb-share` on the laptop lends it to the desktop for the length of one SSH
session; leaving that session gives it back.

| Piece | Where | What it does |
|-------|-------|--------------|
| `modules/hardware/usbip.nix` | module (both) | `services.usbipShare.server` (laptop): `usbip-host`, the on-demand `usbipd.service`; `.client` (desktop): `vhci-hcd`. Both: the kernel-matched `usbip` tool |
| `pkgs/usb-share.nix` (`usb-share.sh`, `usb-remote.sh`) | package (both) | `usb-share` (laptop), `usb-remote` (desktop) |
| `hosts/laptop-intel/configuration-full.nix` | host (laptop) | `services.usbipShare.server.enable` (full config, with `wg-devtower`) |
| `hosts/devtower-intel/laptop-tunnel.nix` | host (desktop) | `services.usbipShare.client.enable` (every stage) |
| `tests/usbip.nix` | VM test | `nix build .#checks.x86_64-linux.usbip -L` |

### How it works

```
laptop-intel                                         devtower-intel
usbip bind -b 1-2   (usbip-host takes the stick)
usbipd 127.0.0.1:3240 <── ssh -R 127.0.0.1:33240:127.0.0.1:3240 ── 127.0.0.1:33240
                         (SSH, TCP 22, inside wg-devtower)          usbip attach (vhci-hcd)
                                                                    -> /dev/sdX
```

- **No new firewall port, anywhere.** Everything rides on the SSH connection
  (TCP 22 inside the tunnel). The desktop's sshd binds the reverse forward
  to its loopback only (`GatewayPorts no`, asserted by the module; remote
  forwarding is OpenSSH's default `AllowTcpForwarding yes` on port 22, while
  the sshfs jail on port 2222 keeps it off). The desktop's `wg-laptop`
  firewall and the laptop's outbound-only `wg-devtower` rules are unchanged.
- **usbipd on the laptop: loopback only, and only while sharing.** It has no
  listen-address option and binds every interface, and loopback (plus
  `tailscale0`, if the tailnet allow-list is off) is accepted ahead of any
  per-port rule, so its unit has
  `IPAddressDeny=any` + `IPAddressAllow=localhost`: only loopback peers reach
  it, whatever the interface. TCP 3240 is not in `networking.firewall`
  (asserted). `usb-share` starts it and stops it again once nothing is shared;
  it is never started at boot.
- **One device per `usb-share`.** Its own SSH connection (not your other
  `ssh devtower` sessions), to the alias's resolved host, user and key, but
  without the alias's `LocalForward` lines: those would clash with an open
  `ssh devtower` and trip `ExitOnForwardFailure`, which the reverse forward
  needs. The forward uses desktop port 33240; a second `usb-share` (another
  device) moves on to 33241 and so on, up to 33249. Shares open at once are
  independent: each `usb-remote` finds its own vhci port by the record usbip
  keeps for it (forward port and busid, in root-only `/var/run/vhci_hcd`)
  and, when it ends, unmounts and detaches only that port, never another
  share's.
- **sudo on both ends** (`usbip bind`/`unbind` and `systemctl start/stop
  usbipd` on the laptop, `usbip attach`/`detach` on the desktop), asking for
  each machine's password on the `ssh -t` terminal. No passwordless sudo rule
  is added.
- **Who else can reach it while shared**: between bind and attach, any local
  process on the laptop or the desktop could connect to its loopback port
  and import the device first; once attached, usbipd refuses it to anyone
  else. Both machines are single-user, so this window (a second or two) is
  accepted.

### Use

On the laptop, with the device plugged in:

```bash
usb-share --list        # busid, vid:pid and name of each device; [shared] marks one lent out
usb-share               # menu; or: usb-share 1-2   (just usb-share 1-2)
```

`usb-share` checks the device is not mounted on the laptop, binds it, starts
`usbipd` and opens `ssh -t devtower` (sudo asks for the laptop's password,
then ssh for the key passphrase if the agent does not have it, then sudo on
the desktop for its password). On the desktop, `usb-remote attach` attaches
it, prints what it became, for example:

```
usb-remote: attached 1-2 from the laptop as USB/IP port 8
  SanDisk Corp. : Cruzer Blade (0781:5567)
  -> remote bus/dev 001/004
NAME   SIZE FSTYPE LABEL  MOUNTPOINTS
sdb   14.3G vfat   STICK
└─sdb1 14.3G vfat  STICK
```

and opens your normal login shell (zsh) there, with `$USB_REMOTE_DEVICES`
(this device's disks) and `$USB_REMOTE_PORT` set. Mount it as usual
(`udisksctl mount -b /dev/sdb1`, or the file manager). Exit the shell (or
Ctrl-D) when done: it syncs, unmounts what is still mounted from this device
(only), detaches its port, and the laptop unbinds the device (back to its normal driver) and stops `usbipd` once
nothing else is shared. Ctrl-C and a dropped connection clean up the same
way on the laptop (traps). Closing the laptop's terminal instead (a hang-up)
leaves nobody to type a sudo password: the cleanup then uses `sudo -n`, which
only works while sudo's timestamp is fresh; otherwise the device stays bound
and `usbipd` running (loopback only), and a note goes to the journal
(`journalctl -t usb-share`) and `~/.local/state/usb-share/needs-stop` (shown
by `usb-share --list`): run `usb-share --stop`.

To run one command instead of a shell: `usb-share 1-2 -- rsync -a
/run/media/sam-desktop/STICK/photos/ ~/Data/photos/`.

On the desktop, in any shell:

```bash
usb-remote              # attached devices, which disks are behind each port   (just usb-remote)
usb-remote detach 8     # unmount port 8's disks, sync, detach port 8   (just usb-remote-detach 8)
usb-remote detach all   # the same for every USB/IP disk and port       (just usb-remote-detach all)
```

`detach PORT` touches only that port: its disks are found through sysfs
(the port's local USB device, then the block devices below it), so another
share's mounted stick stays mounted and attached. The share whose port was
detached notices on exit and leaves the rest alone.

Port numbers are vhci's own (SuperSpeed devices start at 8). `sudo usbip
port` also shows where each came from (`usbip://127.0.0.1:33240/<busid>`);
without root that line is left out, as usbip keeps it in root-only
`/var/run/vhci_hcd`.

After a dropped connection, or after closing the laptop's terminal while
sharing, on the laptop: `usb-share --stop` (or `usb-share --stop 1-2`,
`just usb-share-stop`) unbinds anything still bound and stops `usbipd`.

### Safety

- **Slow writes, and a drop mid-write can corrupt the stick.** USB/IP over
  SSH over WireGuard adds latency to every USB request; reading files is fine,
  bulk writing is slow, and if the link drops while the desktop has unwritten
  data the filesystem on the stick is left inconsistent. **Do `dd`, Ventoy
  and other flashing jobs locally on the laptop**, and unmount (or `sync`) on
  the desktop before leaving the shell. Both tools print this warning.
- The laptop loses the device while it is shared (usbip-host takes it from
  its normal driver), so `usb-share` refuses a device that is mounted on the
  laptop. Unmount it first.

### Troubleshooting

- **`attach failed`, or "usbip: error: ... version"**: both ends must run the
  same usbip protocol. The tool is built from each machine's own kernel
  (`config.boot.kernelPackages.usbip`); the protocol rarely changes, but if
  the two kernels are far apart, rebuild both. Also check the busid is bound
  on the laptop (`usb-share --list` shows `[shared]`).
- **`vhci-hcd is not loaded here`**: the desktop is on a stage without
  `services.usbipShare.client` or has not been rebuilt; `sudo modprobe
  vhci-hcd` works for now.
- **`usbip: error: ... device busy` / bind fails**: another program on the
  laptop holds it (mounted, or a daemon such as a smart-card service);
  unmount or stop it. A busid already bound from a previous share is reused.
- **`remote port forwarding failed` for every port 33240-33249**: stale
  forwards from dead sessions on the desktop. sshd drops them when it notices
  the dead connection; `ss -ltnp 'sport >= :33240'` on the desktop shows who
  holds them.
- **Stale bind after a drop or a closed terminal** (the laptop does not see
  the stick again): `usb-share --stop`. If `usb-share` itself was killed the
  trap did not run; after a closed terminal it ran but sudo could not ask
  for a password (`journalctl -t usb-share`).
- **The desktop still lists the device after a drop**: the kernel lets go
  when its TCP connection closes, which after a silent drop (Wi-Fi gone, no
  FIN) is when the desktop's sshd notices the session is dead. `usb-remote
  detach all` clears it at once; a filesystem left mounted on the vanished
  disk needs `sudo umount -l <mountpoint>`.
- **`usbipd.service` fails to start**: `journalctl -u usbipd`; is
  `usbip-host` loaded (`lsmod | grep usbip`)?

## Verify

Desktop:

```bash
sudo wg show wg-laptop                     # listening port 51822, peer = laptop
systemctl status wireguard-wg-laptop wg-laptop-mullvad-bypass
sudo iptables -t mangle -S wg-laptop-pre   # replies, TCP 22, 2222 and 22000 from 10.201.0.2, then DROP
sudo iptables -t mangle -S PREROUTING | grep 2222   # -p tcp --dport 2222 ! -i wg-laptop -j DROP
cat /proc/sys/net/ipv4/ip_local_reserved_ports   # includes 51821 and 51822
```

Laptop:

```bash
sudo wg show wg-devtower                   # "latest handshake" within ~2 min
ip rule | grep 'dport 51822'               # endpoint rule, priority 50
journalctl -u wg-quick-wg-devtower -g endpoint   # "wg-devtower endpoint: <IP>:51822", or why the file was refused
systemctl list-timers wg-devtower-endpoint.timer   # endpoint re-check, every 5 min while up
id -u sam-laptop                           # 1000 = the sshfs uid default; else set sshfs.uid
ssh devtower                               # sam-desktop@10.201.0.1
ssh -G devtower | grep -iE '^(hostname|user|identityfile|identitiesonly|addkeystoagent) '
grep 10.201.0.1 /etc/ssh/ssh_known_hosts   # pinned desktop host key (devtower,10.201.0.1,[10.201.0.1]:2222)
ls ~/devtower && findmnt ~/devtower        # fuse.sshfs sam-desktop@10.201.0.1:/Data
systemctl status 'home-sam\x2dlaptop-devtower.automount' 'home-sam\x2dlaptop-devtower.mount'
```

Desktop, SSH keys:

```bash
cat /etc/ssh/authorized_keys.d/sam-desktop               # login key only: from="10.201.0.2" ssh-ed25519 ...
cat /etc/ssh/laptop-sftp-authorized-keys/sam-desktop     # sshfs key only: restrict,from="10.201.0.2",command="internal-sftp" ...
sudo sshd -T -C user=sam-desktop,addr=10.201.0.2,host=laptop,laddr=10.201.0.1,lport=2222 \
  | grep -iE '^(chrootdirectory|forcecommand|authorizedkeysfile|passwordauthentication|allowusers) '
ls -ld / /srv /srv/laptop-sftp              # all root-owned, not group/world-writable (sshd checks)
systemctl status 'srv-laptop\x2dsftp-Data.automount'   # the jail's Data (systemd-escape -p)
journalctl -u sshd -g 'Accepted publickey'   # which key logged in, from 10.201.0.2 (port 22 or 2222)
```

## Rotation (this tunnel only)

Rotating never touches `wg-home` or the phone. Rewrite the `.age` files with
step 1's `edit-secret` lines, commit, and rebuild: each side's units carry a
hash of their `.age` files (`restartTriggers`), so a rebuild after
re-encrypting restarts `wireguard-wg-laptop` (and its peer unit) on the
desktop and `wg-quick-wg-devtower` on the laptop.

- **Laptop lost or compromised**: on the desktop, set `peer.publicKey = null;`
  in `laptop-tunnel.nix` and rebuild; `wg-laptop` is removed at once. The
  laptop held the PSK, so redo all of step 1 (new desktop key, laptop key and
  PSK), set both public keys again (step 2), and rebuild both. It also held
  the endpoint secret, so treat the home address (or DDNS name) as known.
- **Desktop tunnel key compromised**: new desktop key and PSK (the
  `desktop.key` and `psk.key` lines of step 1, all three PSK/desktop
  `edit-secret` lines), set the new `serverPublicKey` on the laptop, commit,
  rebuild both. The laptop key pair, and so `peer.publicKey`, stays.
- **PSK only**: `wg genpsk` into `$d/psk.key`, re-encrypt both PSK files,
  commit, rebuild both.

## Troubleshooting

- **No handshake**: router forward (UDP 51822 → `192.168.1.183`), endpoint
  (`sudo wg show wg-devtower endpoints`; is the WAN IP in the secret still
  current?), NAT loopback when at home, and that both public keys and the PSK
  match (both PSK files must come from the same `psk.key`).
- **`wg-devtower endpoint (...): malformed` / `port ... differs` / `missing`**
  in `journalctl -u wg-quick-wg-devtower`: re-encrypt
  `wireguard-devtower-endpoint-laptop-intel.age` with one `<host>:51822`
  line ([step 3](#3-router-and-endpoint-secret)), `git add`, rebuild.
  "missing" means agenix did not decrypt it: `journalctl -b | grep agenix`.
- **`wireguard-wg-laptop` skipped**: a `/run/agenix/wireguard-laptop-*` file is
  missing (`ConditionPathExists`); check `journalctl -b | grep agenix` for a
  decryption error.
- **`wg-quick-wg-devtower` keeps restarting**: `journalctl -u
  wg-quick-wg-devtower` (DNS or a missing key); it retries every 30 s.
- **Home IP changed, no handshake for a while**: with the WAN IP in the
  endpoint secret, re-encrypt it ([step 3](#3-router-and-endpoint-secret))
  and rebuild the laptop. With a DDNS name, `journalctl -u
  wg-devtower-endpoint` shows each re-check; `sudo systemctl start
  wg-devtower-endpoint` runs one now.
- **Handshake but `ssh devtower` hangs**: is sshd running on the desktop
  (`systemctl status sshd`, full stage only)? `sudo iptables -t mangle -S
  wg-laptop-pre` should list port 22.
- **`ls ~/devtower` hangs or fails**: `journalctl -u
  'home-sam\x2dlaptop-devtower.mount'` (the unit names need the quotes; from
  `systemd-escape -p --suffix=mount /home/sam-laptop/devtower`). Is the tunnel
  up (`sudo wg show wg-devtower`)? Try the same connection by hand as root:
  `sudo sftp -P 2222 -i /run/agenix/ssh-devtower-sshfs -o IdentitiesOnly=yes
  -o BatchMode=yes sam-desktop@10.201.0.1` should connect and `ls` should
  show `Data` (and `ls Data` the drive). "Permission denied (publickey)" means
  the desktop has no or a different `sshfsPublicKey` (or port 2222 is not
  configured there: see the desktop's rebuild warnings); "Connection
  refused" or a hang means sshd is not listening on 2222 or the `wg-laptop`
  firewall lacks it; "Host key verification failed" means the desktop's host
  key changed (update `serverHostKey`). On the desktop, `journalctl -u sshd`
  shows "bad ownership or modes for chroot directory" if the jail's
  directories are not root-owned 0755, and an empty `Data` means the WD is
  not mounted (`systemctl status mnt-data.mount`). After fixing: `sudo systemctl restart
  'home-sam\x2dlaptop-devtower.automount'`.
- **Stuck mount after a network change**: `sudo umount -l ~/devtower`; the
  automount mounts it afresh on the next access.
- **`ssh devtower` asks for the password instead of the key passphrase**:
  `ls -l ~/.ssh/ssh-devtower-login-laptop-intel` (link into `/run/agenix/`)
  and `ssh -v devtower` ("Offering public key"); is `sshLoginPublicKey` set
  on the desktop?
- **Laptop kill switch on, no handshake**: `sudo iptables -S OUTPUT | grep
  51822` should show the endpoint ACCEPT above the REJECT. Firewall reloads
  re-insert it.
