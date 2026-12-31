# NixOS Configuration Management
# Run with: just <command>
# List all commands: just --list

# Repo-level paths (used by sudo commands that lose $HOME)
export NIX_CONFIG_SECRETS_DIR := justfile_directory() / "secrets"

# Default recipe shows help
default:
    @just --list

# Build a Jev request with guided prompts and send it using the Python SDK
[positional-arguments]
jev *ARGS:
    @uv run --script {{quote(justfile_directory() / "scripts/jev.py")}} "$@"

# AWS SSO login: pick a profile from ~/.aws/config (or pass one); opens in Brave
[positional-arguments]
aws *PROFILE:
    @bash {{quote(justfile_directory() / "scripts/aws-sso-login.sh")}} "$@"

# ============================================================================
# Secrets Management (Phase 2)
# ============================================================================

# Verify all secrets are deployed correctly
verify-secrets:
    secrets-verify --test-github

# Edit an encrypted secret
edit-secret SECRET:
    bash {{quote(justfile_directory() / "scripts/edit-secret.sh")}} {{quote(SECRET)}}

# List all secrets and their authorized keys
list-secrets:
    agenix-helper list --verbose

# Rekey the secrets this key can open (after changing recipients); lists the rest.
# Options: --identity KEY (default ~/.ssh/id_ed25519_agenix), --all, --dry-run
rekey-secrets *ARGS:
    python3 {{quote(justfile_directory() / "scripts/rekey-secrets.py")}} {{ARGS}}

# Add a server with per-device SSH keys. BROKEN: never encrypts, discards keys (docs/SECRETS.md)
add-server SERVER:
    agenix-helper add-server {{SERVER}}

# Initialize secrets for a new device
init-device DEVICE:
    agenix-helper init {{DEVICE}}

# Check host keys match secrets.nix
check-keys:
    agenix-helper check-keys

# ============================================================================
# Meetings and D&D sessions (meeting-notes: devtower-intel dev stage and up,
# laptop-intel full config in room mode)
# ============================================================================

# Record a meeting: asks for title, attendees and audio, then records until Ctrl+C
meeting:
    python3 -I {{quote(justfile_directory() / "scripts/meeting.py")}} start

# Record a D&D session: asks for campaign, session and players, then records until Ctrl+C
dnd:
    python3 -I {{quote(justfile_directory() / "scripts/meeting.py")}} dnd

# Stop the current meeting or D&D recording (from another terminal)
meeting-stop:
    python3 -I {{quote(justfile_directory() / "scripts/meeting.py")}} stop

# Transcribe a meeting or D&D recording, confirm speaker names and write the notes
meeting-notes:
    python3 -I {{quote(justfile_directory() / "scripts/meeting.py")}} notes

# ============================================================================
# Encryption Management
# ============================================================================

# The LUKS recipes take DEVICE as the LUKS partition's UUID (blkid -s UUID -o
# value <partition>) or its /dev/disk/by-uuid/ path, never a /dev/sdX or nvme
# name, which can change between boots or when a disk moves to another
# computer. This snippet checks $dev and turns it into the by-uuid path; the
# recipe sets $recipe (for messages) and $dev first.
luks_by_uuid := '''
case "$dev" in
  /dev/disk/by-uuid/*) ;;
  /*) echo "$recipe: give a LUKS UUID or /dev/disk/by-uuid/<uuid>, not '$dev'" >&2; exit 1 ;;
  *) dev="/dev/disk/by-uuid/$dev" ;;
esac
if [[ ! "${dev#/dev/disk/by-uuid/}" =~ ^[0-9A-Fa-f-]+$ ]]; then
  echo "$recipe: '${dev#/dev/disk/by-uuid/}' is not a UUID" >&2; exit 1
fi
if [ ! -e "$dev" ]; then
  echo "$recipe: $dev does not exist (blkid -s UUID -o value <partition>)" >&2; exit 1
fi
'''

# Full TPM2 setup: verify hardware, show LUKS devices, enroll, and confirm (DEVICE: LUKS UUID)
setup-tpm2 DEVICE:
    #!/usr/bin/env bash
    set -euo pipefail
    recipe=setup-tpm2 dev={{quote(DEVICE)}}
    {{luks_by_uuid}}
    echo "=== Step 1: Verify TPM2 hardware ==="
    sudo tpm-manage verify
    echo ""
    echo "=== Step 2: Show LUKS devices ==="
    sudo luks-manage status
    echo ""
    echo "=== Step 3: Enroll TPM2 for auto-unlock ==="
    sudo luks-manage enroll-tpm2 "$dev"
    echo ""
    echo "=== Step 4: Verify enrolment ==="
    sudo tpm-manage enrolled-devices

# Show LUKS device status
luks-status:
    sudo luks-manage status

# Enroll TPM2 for auto-unlock (DEVICE: LUKS UUID or /dev/disk/by-uuid/<uuid>)
enroll-tpm2 DEVICE:
    #!/usr/bin/env bash
    set -euo pipefail
    recipe=enroll-tpm2 dev={{quote(DEVICE)}}
    {{luks_by_uuid}}
    sudo luks-manage enroll-tpm2 "$dev"

# Back up a LUKS header to /var/lib/luks-backups. That lives inside cryptroot,
# so also keep an encrypted copy on USB: just luks-backup-usb
# (docs/BACKUP-AND-DATA-ENCRYPTION.md, finishing step 5).
#
# Back up a LUKS header (DEVICE: LUKS UUID or /dev/disk/by-uuid/<uuid>)
backup-luks-headers DEVICE:
    #!/usr/bin/env bash
    set -euo pipefail
    recipe=backup-luks-headers dev={{quote(DEVICE)}}
    {{luks_by_uuid}}
    sudo luks-manage backup-header "$dev"

# Test LUKS passphrase (DEVICE: LUKS UUID or /dev/disk/by-uuid/<uuid>)
test-luks-passphrase DEVICE:
    #!/usr/bin/env bash
    set -euo pipefail
    recipe=test-luks-passphrase dev={{quote(DEVICE)}}
    {{luks_by_uuid}}
    sudo luks-manage test-unlock "$dev"

# Age-encrypted LUKS header backups on the KEYS stick, one date-stamped file
# per device under KEYS/luks/<host>/ (nothing on the stick is ever deleted).
# Plug in and mount the stick first; asks sudo once, then the age passphrase
# (twice to encrypt, once to check) per device. Run after every TPM
# (re-)enrolment, keyslot change or new drive. See docs/SECURITY-HARDENING.md.
#
# Back up every LUKS header, age-encrypted, to the KEYS stick
luks-backup-usb:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! command -v luks-backup-usb >/dev/null; then
        echo "luks-backup-usb is not installed: set security.luksBackupUsb.enable = true and rebuild" >&2
        exit 1
    fi
    luks-backup-usb

# Non-destructive restore test: decrypts the newest backup per device from the
# KEYS stick and checks it against the live header. --test-passphrase also
# checks that a passphrase opens the backup header. Exit 2 means the live
# header changed since the backup: run just luks-backup-usb.
#
# LUKS header restore test against the KEYS stick (optionally --test-passphrase)
[positional-arguments]
luks-header-verify *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! command -v luks-header-verify >/dev/null; then
        echo "luks-header-verify is not installed: set security.luksBackupUsb.enable = true and rebuild" >&2
        exit 1
    fi
    luks-header-verify "$@"

# Show BTRFS filesystem usage
btrfs-usage:
    sudo btrfs-manage usage /

# List BTRFS snapshots
list-snapshots:
    sudo btrfs-manage list-snapshots

# Create BTRFS snapshot
snapshot SUBVOL NAME="":
    sudo btrfs-manage snapshot {{SUBVOL}} --name {{NAME}}

# Cleanup old snapshots (keep last 7)
cleanup-snapshots KEEP="7":
    sudo btrfs-manage cleanup --keep {{KEEP}}

# Optional MCP servers for a repository (default: here): what each agent would load and why
mcp-project DIR=".":
    @ai-mcp-project show {{quote(DIR)}}

# Write every agent's per-project MCP config for a repository now (the agent wrappers do this at start)
mcp-project-apply DIR=".":
    @ai-mcp-project apply {{quote(DIR)}}

# USB drives: what is plugged in and where it is mounted (/mnt/usb/<label>)
usb-list:
    @lsblk -o NAME,TRAN,LABEL,SIZE,FSTYPE,MOUNTPOINTS | awk 'NR==1 || /usb/ {p=1} NR==1 {print; next} /^[a-z]/ {p = ($2 == "usb")} p'

# Unmount a USB drive and power it off, ready to unplug (NAME: its folder in /mnt/usb; optional with one drive)
[positional-arguments]
usb-eject NAME="":
    #!/usr/bin/env bash
    set -euo pipefail
    base="/run/media/$USER"
    mapfile -t drives < <(find "$base" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
    if [ -n "${1:-}" ]; then
      target="$base/${1#/mnt/usb/}"
    elif [ "${#drives[@]}" -eq 1 ]; then
      target="${drives[0]}"
    elif [ "${#drives[@]}" -eq 0 ]; then
      echo "No USB drive is mounted in /mnt/usb."; exit 1
    else
      echo "Several drives are mounted; name one: just usb-eject NAME"
      printf '  %s\n' "${drives[@]##*/}"; exit 1
    fi
    if ! mountpoint -q "$target"; then echo "$target is not mounted."; exit 1; fi
    echo "Flushing writes to ${target##*/}..."
    sync -f "$target"
    # Unmount, lock (if it is a LUKS volume), then power the drive off.
    udiskie-umount --detach --lock "$target"
    echo "${target##*/} is unmounted and powered off: safe to unplug."

# Health of every drive: SMART (SATA, NVMe) and btrfs error counters; sleeping drives are not woken
[positional-arguments]
disk-health *DEVICES:
    sudo disk-health "$@"

# Start a SMART self-test: DEVICE (e.g. /dev/nvme0) and short (minutes) or long (hours, HDDs many)
disk-test DEVICE TYPE="short":
    sudo smartctl -t {{quote(TYPE)}} {{quote(DEVICE)}}

# Full SMART detail for one drive (attributes, logs, self-test history)
disk-detail DEVICE:
    sudo smartctl -x {{quote(DEVICE)}}

# Run BTRFS scrub (data integrity check)
scrub PATH="/":
    sudo btrfs-manage scrub {{PATH}}

# Show TPM2 status
tpm-status:
    sudo tpm-manage status

# List TPM2-enrolled devices
tpm-enrolled:
    sudo tpm-manage enrolled-devices

# Verify TPM2 is working
tpm-verify:
    sudo tpm-manage verify

# Create encrypted vault
create-vault NAME:
    vault-manage create {{NAME}}

# Mount encrypted vault
mount-vault NAME:
    vault-manage mount {{NAME}}

# Unmount encrypted vault
unmount-vault NAME:
    vault-manage unmount {{NAME}}

# List all vaults
list-vaults:
    vault-manage list

# Show mounted vaults
vault-status:
    vault-manage status

# ============================================================================
# NixOS System Management
# ============================================================================

# Rebuild current system configuration ("just rebuild" switches live; "just rebuild --boot" applies on next boot)
rebuild *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    action="switch"
    for a in {{ARGS}}; do
      case "$a" in
        --boot|boot) action="boot" ;;
        *) echo "rebuild: unknown argument '$a' (only --boot is supported)" >&2; exit 1 ;;
      esac
    done
    sudo nixos-rebuild "$action" --flake .

# Rebuild specific host ("just rebuild-host laptop-intel --boot" to apply on next boot)
rebuild-host HOST *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    action="switch"
    for a in {{ARGS}}; do
      case "$a" in
        --boot|boot) action="boot" ;;
        *) echo "rebuild-host: unknown argument '$a' (only --boot is supported)" >&2; exit 1 ;;
      esac
    done
    sudo nixos-rebuild "$action" --flake .#{{HOST}}

# Rebuild the work Mac (run on the Mac; docs/MACOS.md)
rebuild-mac:
    sudo darwin-rebuild switch --flake .#work-mac

# Check the work Mac configuration evaluates (works from Linux, builds nothing)
check-mac:
    nix eval --raw .#darwinConfigurations.work-mac.system.drvPath

# Deploy a client server from the client servers' Nix store on @clients
# (/srv/clients/nix-root, never the system /nix), as
# docs/BACKUP-AND-DATA-ENCRYPTION.md#client-servers-nix-store-clients describes.
# NAME is both nixosConfigurations.<NAME> and the server's profile in the client
# store; HOST is what `ssh root@HOST` reaches. Run as sam-desktop (the owner of
# nix-root), not with sudo.
#
# The build is signed for the servers' trusted-public-keys with --key FILE, or
# ~/.config/nix/client-store-signing.key when that exists. Without a key the
# deploy stops, unless --no-check-sigs is given: then the copy skips signature
# checks, which the server accepts only because the copy runs as root there.
#
# Activation runs on the server under systemd-run, as nixos-rebuild does, so a
# dropped SSH connection (activation may restart networking, the firewall or
# sshd) doesn't kill it part-way. The client-store profile is switched only once
# the server has activated the new system, so a deploy that fails part-way
# leaves that profile on the previous generation (the server itself may already
# be on the new one). The shared lock keeps the weekly clean-up out from build
# to switch.
#
# Deploy a client server from the client store (--key FILE | --no-check-sigs)
[positional-arguments]
deploy-client NAME HOST *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    name=$1 host=$2
    shift 2
    key="" no_check_sigs=0
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --key) [ "$#" -ge 2 ] || { echo "deploy-client: --key needs a file" >&2; exit 1; }; key=$2; shift 2 ;;
        --key=*) key=${1#--key=}; shift ;;
        --no-check-sigs) no_check_sigs=1; shift ;;
        *) echo "deploy-client: unknown argument '$1' (only --key FILE and --no-check-sigs)" >&2; exit 1 ;;
      esac
    done
    if [[ ! "$name" =~ ^[A-Za-z0-9_-]+$ ]]; then
      echo "deploy-client: '$name' is not a plain configuration name" >&2; exit 1
    fi
    if [ -z "$host" ] || [[ "$host" == -* ]]; then
      echo "deploy-client: '$host' is not a host name" >&2; exit 1
    fi

    # Decide on signing before building anything
    if [ -n "$key" ] && [ "$no_check_sigs" = 1 ]; then
      echo "deploy-client: give --key or --no-check-sigs, not both" >&2; exit 1
    fi
    if [ -z "$key" ] && [ "$no_check_sigs" = 0 ]; then
      key="$HOME/.config/nix/client-store-signing.key"
      if [ ! -e "$key" ]; then
        echo "deploy-client: no signing key ($key), so the server would refuse the" >&2
        echo "  unsigned paths. Pass --key FILE, or --no-check-sigs to copy them unsigned as root." >&2
        exit 1
      fi
    fi
    if [ -n "$key" ] && [ ! -r "$key" ]; then
      echo "deploy-client: cannot read signing key $key" >&2; exit 1
    fi

    # Same checks as the weekly clean-up (hosts/devtower-intel/client-store.nix),
    # except nix/var/nix/db: the first deploy creates the store
    if ! command -v client-store-guard >/dev/null; then
      echo "deploy-client: client-store-guard not found; it comes with the full stage once" >&2
      echo "  dataDrives.store in hosts/devtower-intel/disks.nix is filled in" >&2
      exit 1
    fi
    client-store-guard --no-db
    S=/srv/clients/nix-root
    owner=$(stat -c %U "$S")
    if [ "$owner" != "$(id -un)" ]; then
      echo "deploy-client: run this as $owner, who owns $S, not as $(id -un)" >&2; exit 1
    fi

    # @clients' top level belongs to root; the clean-up creates the lock too
    lock=/srv/clients/.client-store.lock
    if [ ! -e "$lock" ]; then
      echo "Creating the shared lock $lock (needs sudo)"
      sudo install -m 0644 -o "$owner" -g users /dev/null "$lock"
    fi
    exec 9<"$lock"
    if ! flock -n 9; then
      echo "Waiting for the client-store clean-up to finish..."
      flock 9
    fi

    # 1. Build with a pending GC root, so a clean-up can't collect the result
    pending="$S/nix/var/nix/gcroots/clients-pending/$name"
    profile="$S/nix/var/nix/profiles/clients/$name"
    mkdir -p "$S/nix/var/nix/gcroots/clients-pending" "$S/nix/var/nix/profiles/clients"
    nix build --store "$S" --out-link "$pending" \
      ".#nixosConfigurations.$name.config.system.build.toplevel"
    P=$(readlink "$pending")
    case "$P" in
      /nix/store/?*) ;;
      *) echo "deploy-client: unexpected build result '$P'" >&2; exit 1 ;;
    esac

    # 2. Copy it to the server and activate it there
    copy_flags=()
    if [ -n "$key" ]; then
      nix store sign --store "$S" -k "$key" -r "$P"
    else
      copy_flags=(--no-check-sigs)
    fi
    nix copy "${copy_flags[@]}" --from "$S" --to "ssh://root@$host" "$P"
    ssh "root@$host" nix-env -p /nix/var/nix/profiles/system --set "$P"
    # Detached from the SSH session; plain command only without systemd-run
    ssh "root@$host" "if command -v systemd-run >/dev/null; then
        exec systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect \\
          --no-ask-password --pipe --quiet --service-type=exec \\
          --unit=deploy-client-switch-to-configuration $P/bin/switch-to-configuration switch
      else
        exec $P/bin/switch-to-configuration switch
      fi"

    # 3. Only on success, record the generation (by its physical path, never
    #    /nix/var/nix/profiles) and drop the pending root
    nix-env --store "$S" -p "$profile" --set "$P"
    rm "$pending"
    echo "Deployed $name to $host: $P"

# Build without switching (test configuration)
build:
    sudo nixos-rebuild build --flake .

# Test configuration syntax without building ("just check laptop-intel-dev" for
# some configurations only).
#
# Not `nix flake check`: that evaluates all 24 configurations in one process,
# which once reached 23 GB and was OOM-killed on the 32 GB desktop, taking the
# whole GNOME session with it. Here each configuration is evaluated in its own
# process (about 2 GB), one after another, each capped at 12 GB in a systemd
# user scope so that a runaway evaluation is killed on its own.
check *HOSTS:
    #!/usr/bin/env bash
    set -euo pipefail
    cap=()
    if systemctl --user show-environment >/dev/null 2>&1; then
      cap=(systemd-run --user --scope -q -p MemoryMax=12G -p MemorySwapMax=0 --)
    else
      echo "check: no systemd user manager; evaluating uncapped (still one configuration per process)" >&2
    fi
    hosts="{{HOSTS}}"
    if [ -z "$hosts" ]; then
      hosts=$("${cap[@]}" nix eval --json .#nixosConfigurations --apply builtins.attrNames | jq -r '.[]')
    fi
    err=$(mktemp)
    trap 'rm -f "$err"' EXIT
    failed=()
    for host in $hosts; do
      printf '%-32s ' "$host"
      if "${cap[@]}" nix eval --raw ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath" >/dev/null 2>"$err"; then
        echo ok
        # Whole warnings: Nix indents a multi-line warning's continuation
        # lines, which a plain grep for "warning" would cut off (losing the
        # "missing:" list and what to do).
        awk 'tolower($0) ~ /warning/ { w = 1; print "    " $0; next }
             w && /^[[:space:]]/ { print "    " $0; next }
             { w = 0 }' "$err"
      else
        echo FAILED
        tail -n 20 "$err" | sed 's/^/    /'
        failed+=("$host")
      fi
    done
    # The rest of what `nix flake check` covered: packages and the dev shell
    if [ -z "{{HOSTS}}" ]; then
      for out in packages devShells; do
        printf '%-32s ' "$out"
        if "${cap[@]}" nix eval --json ".#$out.x86_64-linux" --apply 'builtins.mapAttrs (_: p: p.drvPath)' >/dev/null 2>"$err"; then
          echo ok
        else
          echo FAILED
          tail -n 20 "$err" | sed 's/^/    /'
          failed+=("$out")
        fi
      done
    fi
    if [ "${#failed[@]}" -gt 0 ]; then
      echo "check: failed: ${failed[*]}" >&2
      exit 1
    fi

# Update flake inputs (nixpkgs, home-manager, etc.)
update:
    nix flake update

# Pin the ArtCraft Craft apps (PhotoCraft, VectorCraft, ...) to their latest
# GitHub releases: rewrites pkgs/craft-apps/sources.json with the AppImage URL
# and the hash from the release API, cross-checked against SHA256SUMS.txt.
# Not part of `just update` (the apps are not flake inputs). Set GITHUB_TOKEN
# to avoid the API rate limit. "just update-craft --check" only reports.
#
# Update the ArtCraft Craft apps' pinned releases ("--check" to only report)
update-craft *args:
    python3 -I scripts/update-craft-apps.py {{args}}

# Check for available updates WITHOUT changing anything (the `apt update` +
# `apt list --upgradable` equivalent for a flake config).
#
# There is no package index on NixOS: flake.lock IS the pinned snapshot of the
# whole package set, so "are there updates?" means "have the inputs moved
# upstream?". This queries each direct input's remote and compares it to the
# lock. Nothing is written — flake.lock and the system are left untouched.
#
# Flake inputs are compared by commit date; `flake = false` source inputs are
# compared by `git ls-remote` rev, since a non-flake has no metadata to read.
#
# Check for available updates (read-only; the `apt update` equivalent)
check-updates:
    #!/usr/bin/env bash
    set -euo pipefail
    meta=$(nix flake metadata . --json)
    printf '%-24s %-12s %-12s %s\n' INPUT PINNED UPSTREAM STATUS
    printf '%-24s %-12s %-12s %s\n' ------------------------ ------------ ------------ ------
    stale=0
    while IFS=$'\t' read -r name node; do
      pinned=$(jq -r --arg n "$node" '.locks.nodes[$n].locked.lastModified // empty' <<<"$meta")
      [ -n "$pinned" ] || continue
      pinned_date=$(date -u -d "@$pinned" +%F)
      # NB: jq's `//` treats `false` as empty, so `.flake // true` would always
      # yield true here. Test for the literal false instead.
      isflake=$(jq -r --arg n "$node" 'if .locks.nodes[$n].flake == false then "false" else "true" end' <<<"$meta")
      orig=$(jq -r --arg n "$node" '.locks.nodes[$n].original' <<<"$meta")

      if [ "$isflake" = "false" ]; then
        # Non-flake source tree: compare revs via git ls-remote.
        url=$(jq -r '.url // empty' <<<"$orig")
        lockrev=$(jq -r --arg n "$node" '.locks.nodes[$n].locked.rev // empty' <<<"$meta")
        remote=$(timeout 60 git ls-remote "$url" HEAD 2>/dev/null | awk 'NR==1{print $1}' || true)
        if [ -z "$remote" ]; then
          printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "?" "unreachable (auth/network?)"
        elif [ "$remote" != "$lockrev" ]; then
          stale=$((stale + 1))
          printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "${remote:0:7}" "UPDATE AVAILABLE (new rev)"
        else
          printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "${remote:0:7}" "up to date"
        fi
        continue
      fi

      url=$(jq -r '
        if .type == "github" then "github:\(.owner)/\(.repo)" + (if .ref then "/\(.ref)" else "" end)
        elif .type == "gitlab" then "gitlab:\(.owner)/\(.repo)" + (if .ref then "/\(.ref)" else "" end)
        elif .type == "git" then "git+\(.url)" + (if .ref then "?ref=\(.ref)" else "" end)
        else (.url // empty) end' <<<"$orig")
      if [ -z "$url" ]; then
        printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "?" "unknown input type"
        continue
      fi
      up=$(timeout 90 nix flake metadata "$url" --json --refresh --no-write-lock-file 2>/dev/null \
             | jq -r '.lastModified // empty' || true)
      if [ -z "$up" ]; then
        printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "?" "unreachable (auth/network?)"
      elif [ "$up" -gt "$pinned" ]; then
        stale=$((stale + 1))
        printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "$(date -u -d "@$up" +%F)" \
          "UPDATE AVAILABLE ($(( (up - pinned) / 86400 ))d newer)"
      else
        printf '%-24s %-12s %-12s %s\n' "$name" "$pinned_date" "$(date -u -d "@$up" +%F)" "up to date"
      fi
    done < <(jq -r '.locks.nodes.root.inputs | to_entries[] | "\(.key)\t\(.value)"' <<<"$meta" | sort)
    echo
    if [ "$stale" -gt 0 ]; then
      echo "$stale input(s) behind upstream. To see which PACKAGES would actually change:"
      echo "    just preview-update     # updates flake.lock, builds, diffs, nothing activated"
    else
      echo "All inputs are at their upstream tips."
    fi

# Show what a `just update` would actually change, package by package, without
# activating it (the real `apt list --upgradable`). Rewrites flake.lock and
# builds the new closure into ./result, but never switches the running system.
# Abort cleanly at any point with:  git checkout flake.lock
#
# Show which packages a `just update` would change (the `apt list --upgradable`)
preview-update:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! git diff --quiet flake.lock 2>/dev/null; then
      echo "flake.lock already has uncommitted changes — commit or stash first." >&2
      exit 1
    fi
    nice -n19 nix flake update
    echo
    echo "=== flake.lock changes ==="
    git --no-pager diff --stat flake.lock
    echo
    echo "=== building new closure (running system untouched) ==="
    # Lowest CPU priority so a long preview doesn't starve the desktop. Note:
    # this covers evaluation and local work; derivation builds run inside
    # nix-daemon and follow its own scheduling policy.
    nice -n19 nixos-rebuild build --flake .
    echo
    echo "=== package changes vs the running system ==="
    nix store diff-closures /run/current-system ./result
    echo
    echo "Apply with:   just rebuild"
    echo "Discard with: git checkout flake.lock"

# Scan the RUNNING system's runtime closure for known CVEs (the security half of
# "do I need to update?"). Advisory only: vulnix matches package names and
# versions against the NVD, so checked false positives are whitelisted in
# config/vulnix/whitelist.toml. --closure scans what the system ships, not the
# compilers and jars used to build it (`--system` does both). Exit code 2 means
# unwhitelisted findings, not a broken recipe. Extra arguments go to vulnix,
# e.g. `just audit-cves --show-whitelisted` or `--json`.
#
# Scan the running system's runtime closure for known CVEs
audit-cves *args:
    nix run nixpkgs#vulnix -- --closure /run/current-system --whitelist "{{justfile_directory()}}/config/vulnix/whitelist.toml" {{args}}

# Run the scheduled vulnerability scans now (security.vulnScan,
# modules/security/vuln-scan.nix). vulnix is the same scan as `just audit-cves`
# but writes a report to /var/lib/vuln-scan and diffs it with the last one;
# grype scans an sbomnix SBOM of the system (CPE matching, advisory). Starts in
# the background at idle priority: follow with `journalctl -fu vuln-scan-vulnix`.
#
# Start a vulnerability scan now (vulnix, grype or all)
vuln-scan scanner="vulnix":
    #!/usr/bin/env bash
    set -euo pipefail
    case {{quote(scanner)}} in
      vulnix|grype) units=("vuln-scan-{{scanner}}.service") ;;
      all) units=(vuln-scan-vulnix.service vuln-scan-grype.service) ;;
      *) echo "usage: just vuln-scan [vulnix|grype|all]" >&2; exit 2 ;;
    esac
    sudo systemctl start --no-block "${units[@]}"
    echo "Started ${units[*]}; follow with: journalctl -fu ${units[0]}"

# Latest report of each scanner; `just vuln-report grype` for one scanner,
# `just vuln-report --list` for every kept report. No sudo needed.
#
# Show the latest vulnerability scan report(s)
[positional-arguments]
vuln-report *args:
    vuln-scan-report "$@"

# File integrity (AIDE, modules/security/aide.nix, docs/SECURITY-HARDENING.md):
# runs a check in the hardened aide-check service, then shows the result.
# Changes found also raise a desktop notification and a wall line.
#
# Run an AIDE file integrity check now and show the result
aide-check:
    -sudo systemctl start aide-check.service
    sudo aide-integrity status

# Last AIDE result, the baseline vs current generation, and one line per
# added/removed/changed entry in each database (managed, protected).
#
# Show the last AIDE result
aide-status:
    sudo aide-integrity status

# Full AIDE reports of the last check, with old | new attribute values
aide-report:
    sudo aide-integrity report

# After reviewing `just aide-status`: take the current state as the new
# baseline. SCOPE: all, managed (/etc, ESP, /usr, /bin, Home Manager links)
# or protected (SSH keys, machine-id, sudoers, real rc/autostart files).
#
# Accept the current state as the AIDE baseline (all, managed or protected)
aide-accept SCOPE="all":
    sudo aide-integrity accept {{quote(SCOPE)}}

# Malware scanner (modules/security/malware-scanner.nix): monitor and boot-scan
# timer state, then this boot's boot-scan log.
#
# Show malware scanner status and this boot's boot-scan result
malware-status:
    -systemctl status malware-monitor malware-scan-boot.timer --no-pager
    -journalctl -u malware-scan-boot -b --no-pager | tail -30

# Compare the running system against a built ./result with nvd (friendlier
# output than `nix store diff-closures`). Run `just build` first.
#
# Diff running system vs ./result using nvd (run `just build` first)
diff-nvd:
    nix run nixpkgs#nvd -- diff /run/current-system ./result


# Show system configuration changes (diff)
diff:
    sudo nixos-rebuild build --flake .
    nix store diff-closures /run/current-system ./result

# ============================================================================
# Development
# ============================================================================

# Build Rust tools
# Run via `nix develop` so the C deps reqwest needs (openssl + pkg-config) are
# present — a bare `cargo build` outside the dev shell fails on openssl-sys.
build-rust:
    nix develop -c bash -c 'cd rust && cargo build --release'

# Test Rust tools
test-rust:
    nix develop -c bash -c 'cd rust && cargo test'

# Lint Rust code
lint-rust:
    nix develop -c bash -c 'cd rust && cargo clippy'

# Format Rust code
format-rust:
    nix develop -c bash -c 'cd rust && cargo fmt'

# Enter nix dev shell with Rust tools
dev:
    nix develop

# `uv`/`uvx` are wrapped (pkgs/uv-manylinux.nix) to point PLAYWRIGHT_BROWSERS_PATH at
# pkgs.playwright-driver.browsers, merged with the extra Chromium revisions
# patchright needs while it runs a line behind, and Playwright pins an exact
# Chromium *revision* per release. A project whose lockfile resolves a different
# release fails at launch with "Executable doesn't exist at
# .../chromium_headless_shell-<rev>". Run this after `just update` to see whether
# the required pin has moved, and whether patchright has caught up so the extra
# revisions (the nixpkgs-playwright-1-64 flake input) can be dropped. Reading
# patchright's revisions fetches its wheel from PyPI once, into uv's cache.

# List the repository's and every Rust crate's version, with commits since each
versions:
    @python3 scripts/versions.py

# Fail when a version disagrees with its changelog, Cargo.lock or document header
check-versions:
    @python3 scripts/versions.py --check

# Report which Python playwright release matches the nixpkgs browser bundle
check-playwright:
    #!/usr/bin/env bash
    set -euo pipefail
    host=laptop-intel
    browsers=$(nix eval --raw ".#nixosConfigurations.$host.pkgs.playwright-driver.browsers")
    driver=$(nix eval --raw ".#nixosConfigurations.$host.pkgs.playwright-driver.version")
    # nixpkgs bumps playwright-driver and python3Packages.playwright in one
    # update-script run, so this attribute is the PyPI release whose Chromium
    # revision the bundle above actually ships. Reading it beats hand-deriving it:
    # there is no PyPI 1.61.1 to match driver 1.61.1.
    wheel=$(nix eval --raw ".#nixosConfigurations.$host.pkgs.python3Packages.playwright.version")
    echo "playwright-driver (npm) version : $driver"
    echo "required PyPI playwright pin    : $wheel"
    echo "browsers bundle                 : $browsers"
    echo "revisions shipped               :"
    ls -1 "$browsers" | sed 's/^/  /'
    echo
    echo "Pin consuming projects to playwright==$wheel. In a uv project that means"
    echo "constraining the transitive dep without adding an edge:"
    echo
    echo "  [tool.uv]"
    echo "  constraint-dependencies = [\"playwright==$wheel\"]"
    echo
    # patchright: a hand-maintained literal, not derived from nixpkgs (see
    # pkgs/uv-manylinux.nix), so read it from there, then ask the wheel itself
    # which revisions it wants. The wrapper and its browsers directory are
    # built from the flake source (git-backed, like `.`), exactly as the host
    # gets them.
    pin=$(sed -n 's/^  patchrightVersion = "\(.*\)";$/\1/p' pkgs/uv-manylinux.nix)
    [ -n "$pin" ] || { echo "no patchrightVersion in pkgs/uv-manylinux.nix" >&2; exit 1; }
    build() {
        nix build --no-link --print-out-paths --impure --expr "
          let
            f = builtins.getFlake \"git+file://$PWD\";
            uv = f.nixosConfigurations.$host.pkgs.callPackage \"\${f}/pkgs/uv-manylinux.nix\" { };
          in $1"
    }
    uv=$(build uv)
    merged=$(build uv.playwrightBrowsers)
    echo "patchright pin (uv-manylinux)   : $pin"
    echo "uv browsers directory           : $merged"
    # One "<dir> <installByDefault>" line per browser, dir as Playwright names it.
    wanted=$("$uv/bin/uvx" --quiet --from "patchright==$pin" python -I -c '
    import json, pathlib, patchright
    f = pathlib.Path(patchright.__file__).parent / "driver/package/browsers.json"
    for b in json.loads(f.read_text())["browsers"]:
        print(b["name"].replace("-", "_") + "-" + b["revision"], b["installByDefault"])
    ')
    echo "patchright revisions            :"
    chromium_ok=1 bundle_ok=1
    while read -r dir default; do
        [ "$default" = True ] || continue  # winldd, android: not on Linux
        case "$dir" in
            chromium*|ffmpeg*) needed=1 ;;
            *) needed=0 ;;  # Scrapling never launches patchright Firefox or WebKit
        esac
        if [ -d "$merged/$dir" ]; then state=present; else state=MISSING; fi
        [ "$needed" = 1 ] && [ "$state" = MISSING ] && chromium_ok=0
        [ "$needed" = 1 ] && [ ! -d "$browsers/$dir" ] && bundle_ok=0
        if [ "$needed" = 1 ]; then note=""; else note=" (not carried; Scrapling drives Chromium only)"; fi
        printf '  %-32s %s%s\n' "$dir" "$state" "$note"
    done <<< "$wanted"
    echo
    if [ "$chromium_ok" = 0 ]; then
        echo "patchright $pin's Chromium revisions are MISSING from $merged:"
        echo "StealthyFetcher and Scrapling's MCP browser tools will fail to launch."
        exit 1
    elif [ "$bundle_ok" = 1 ]; then
        echo "The plain bundle already ships patchright $pin's Chromium revisions: drop the"
        echo "nixpkgs-playwright-1-64 flake input and the overlay in"
        echo "modules/software/development.nix."
    else
        echo "patchright $pin's Chromium revisions come from the extra set (the"
        echo "nixpkgs-playwright-1-64 input). Check PyPI for a patchright on the"
        echo "playwright==$wheel line; once its revisions match the bundle, move the pin."
    fi

# Replit publishes Linux releases through an electron-updater manifest
# (latest-linux.yml), and the app refuses to run once Replit raises its minimum
# version. This reads the manifest (a few hundred bytes, no .deb download) and
# compares it with pkgs/replit-desktop.nix; it changes nothing.

# Report whether Replit's Linux release has moved past the packaged version
replit-check:
    #!/usr/bin/env bash
    set -euo pipefail
    pkg=pkgs/replit-desktop.nix
    manifest=https://desktop-updates.replit.com/desktop-app/updates/stable/linux/x64/latest-linux.yml
    pinned=$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$pkg")
    [ -n "$pinned" ] || { echo "no version found in $pkg" >&2; exit 1; }
    yml=$(curl -fsSL --max-time 30 "$manifest")
    latest=$(printf '%s\n' "$yml" | sed -n 's/^version: *//p' | head -1)
    path=$(printf '%s\n' "$yml" | sed -n 's/^path: *//p' | head -1)
    sha512=$(printf '%s\n' "$yml" | sed -n 's/^sha512: *//p' | head -1)
    [ -n "$latest" ] && [ -n "$path" ] && [ -n "$sha512" ] \
        || { echo "could not read version, path and sha512 from $manifest" >&2; exit 1; }
    echo "packaged : $pinned"
    echo "published: $latest"
    if [ "$latest" = "$pinned" ]; then
        echo "Up to date."
    elif [ "$(printf '%s\n%s\n' "$pinned" "$latest" | sort -V | tail -1)" = "$latest" ]; then
        # path is artifacts/<version>/<buildId>/replit_<version>_amd64.deb
        build_id=$(printf '%s\n' "$path" | cut -d/ -f3)
        echo
        echo "Replit $latest is out. In $pkg set:"
        echo "  version = \"$latest\";"
        echo "  buildId = \"$build_id\";"
        echo "  hash = \"sha512-$sha512\";"
        echo "then check the .deb's bundled Electron (usr/lib/replit/version) and run:"
        echo "  just rebuild"
    else
        echo "The published version is older than the pin; nothing to do."
    fi

# Trust this machine's DDEV CA: create mkcert's CA if missing, copy its public cert to certs/mkcert/<host>.pem
ddev-ca:
    #!/usr/bin/env bash
    set -euo pipefail
    # One CA per machine signs every DDEV project, so this runs once per
    # machine (and again only if the CA is recreated), never per project.
    host=$(hostname)
    caroot=$(mkcert -CAROOT)
    if [ ! -s "$caroot/rootCA.pem" ]; then
        # Creates the CA without installing it anywhere: the NixOS system
        # bundle is read-only, and the nix config trusts it everywhere instead.
        TRUST_STORES=none mkcert -install
    fi
    pem="certs/mkcert/$host.pem"
    mkdir -p certs/mkcert
    # Re-encoded by openssl, so only the certificate is written: never the
    # private key (rootCA-key.pem), even if a PEM bundle carried one.
    openssl x509 -in "$caroot/rootCA.pem" -out "$pem.tmp"
    if grep -q "PRIVATE KEY" "$pem.tmp"; then rm -f "$pem.tmp"; echo "refusing: private key in output" >&2; exit 1; fi
    mv "$pem.tmp" "$pem"
    chmod 0644 "$pem"
    openssl x509 -in "$pem" -noout -subject -enddate -fingerprint -sha256
    echo
    echo "Wrote $pem (public certificate only)."
    if ! git ls-files --error-unmatch "$pem" >/dev/null 2>&1; then
        echo "Untracked: flake evaluation ignores it until you run: git add $pem"
    elif ! git diff --quiet -- "$pem"; then
        echo "Changed: the CA differs from the committed one; commit $pem."
    fi
    echo "Then: just rebuild, and restart DDEV so its router re-issues"
    echo "certificates from this CA: ddev poweroff && ddev start (per project)."

# List the project slugs that get /etc/hosts names for story worktrees (modules/software/dev-hosts.nix)
dev-hosts:
    @python3 -I scripts/dev-hosts.py list

# Add a project slug: 127.0.0.N [api.]dev-usNNN.<slug>.localhost [api.]test-usNNN.<slug>.localhost for stories 1-253
dev-host-add SLUG:
    @python3 -I scripts/dev-hosts.py add {{quote(SLUG)}}

# Remove a project slug's /etc/hosts names
dev-host-remove SLUG:
    @python3 -I scripts/dev-hosts.py remove {{quote(SLUG)}}

# ============================================================================
# Fuzzing (Security Testing)
# ============================================================================

# Run all fuzz targets (quick 1-minute test)
fuzz-quick:
    cd rust/fuzz && \
    for target in fuzz_targets/*.rs; do \
        name=$(basename "$target" .rs); \
        echo "Fuzzing $name..."; \
        cargo +nightly fuzz run "$name" -- -max_total_time=60 || exit 1; \
    done

# Run specific fuzz target
fuzz TARGET TIME="300":
    cd rust/fuzz && cargo +nightly fuzz run {{TARGET}} -- -max_total_time={{TIME}}

# Run fuzzing with AddressSanitizer
fuzz-asan TARGET TIME="300":
    cd rust/fuzz && cargo +nightly fuzz run {{TARGET}} --sanitizer address -- -max_total_time={{TIME}}

# Run fuzzing with MemorySanitizer
fuzz-msan TARGET TIME="300":
    cd rust/fuzz && cargo +nightly fuzz run {{TARGET}} --sanitizer memory -- -max_total_time={{TIME}}

# Run fuzzing with UndefinedBehaviorSanitizer
fuzz-ubsan TARGET TIME="300":
    cd rust/fuzz && cargo +nightly fuzz run {{TARGET}} --sanitizer undefined -- -max_total_time={{TIME}}

# Minimize corpus for all targets
fuzz-cmin:
    cd rust/fuzz && \
    for target in fuzz_targets/*.rs; do \
        name=$(basename "$target" .rs); \
        echo "Minimizing corpus for $name..."; \
        cargo +nightly fuzz cmin "$name"; \
    done

# List all fuzz targets
fuzz-list:
    @ls rust/fuzz/fuzz_targets/*.rs | xargs -n1 basename -s .rs

# Check for fuzzing crashes
fuzz-check:
    #!/usr/bin/env bash
    set -euo pipefail
    crashes=$(find rust/fuzz/artifacts -type f 2>/dev/null | wc -l)
    if [ "$crashes" -gt 0 ]; then
        echo "⚠️  Fuzzing crashes found:"
        find rust/fuzz/artifacts -type f -exec echo "  - {}" \;
        exit 1
    else
        echo "✅ No fuzzing crashes found"
    fi

# Clean fuzzing artifacts (crashes and corpus)
fuzz-clean:
    rm -rf rust/fuzz/artifacts
    rm -rf rust/fuzz/target

# ============================================================================
# Linting and Formatting
# ============================================================================

# Run all linters
lint: lint-rust lint-nix

# Lint Nix files
lint-nix:
    @echo "Checking Nix syntax..."
    @find . -name "*.nix" -not -path "*/.*" -exec nix-instantiate --parse {} \; > /dev/null

# Format all code
format: format-rust format-nix

# Format Nix files
format-nix:
    @echo "Formatting Nix files..."
    @find . -name "*.nix" -not -path "*/.*" -exec nixpkgs-fmt {} \;

# ============================================================================
# Git and Version Control
# ============================================================================

# Commit with conventional commit message
commit MESSAGE:
    git add -A
    git commit -m "{{MESSAGE}}"

# Create a new feature branch
branch NAME:
    git checkout -b {{NAME}}

# Push current branch to origin
push:
    git push origin $(git branch --show-current)

# Pull latest changes
pull:
    git pull origin $(git branch --show-current)

# ============================================================================
# Cleanup
# ============================================================================

# Clean up old generations (keep last 3)
clean-generations:
    sudo nix-collect-garbage --delete-older-than 30d
    sudo nixos-rebuild boot

# Clean up Rust build artifacts
clean-rust:
    cd rust && cargo clean

# Full cleanup (generations + Rust)
clean-all: clean-rust clean-generations

# ============================================================================
# Network
# ============================================================================

# Internet speed test, compared across tools (docs/SPEEDTEST.md). Default: all three.
# Options: --go, --cf, --libre (combine freely), --download-only, --upload-only, --json
[positional-arguments]
speedtest *ARGS:
    speedtest "$@"

# Pick a saved Wi-Fi profile and connect to it
wifi:
    #!/usr/bin/env bash
    set -euo pipefail

    # Exists mainly for the profiles that deliberately do not autoconnect -
    # see modules/network/wifi-profiles.nix, where PCC-Public is manual-only
    # because every guest shares its PSK. Joining is meant to be a deliberate
    # act, so this makes that act cheap rather than encouraging autoconnect.
    #
    # Profile names are read one per line and unescaped rather than split on
    # ":", because nmcli's terse mode escapes colons inside SSIDs and an
    # `awk -F:` split would silently mangle such a name.

    if ! nmcli -t -f RUNNING general 2>/dev/null | grep -q running; then
        echo "NetworkManager is not running." >&2
        exit 1
    fi

    # Refresh the scan so the "in range" column means something. Harmless if
    # it fails (radio off, rate limited) - the column just goes blank.
    nmcli device wifi rescan >/dev/null 2>&1 || true

    unescape() { sed 's/\\:/:/g'; }

    mapfile -t in_range < <(nmcli -g SSID device wifi list 2>/dev/null | unescape | sed '/^$/d' | sort -u)
    mapfile -t active   < <(nmcli -g NAME connection show --active 2>/dev/null | unescape)

    has() { local n=$1; shift; printf '%s\n' "$@" | grep -qxF "$n"; }

    rows=()
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        [ "$(nmcli -g connection.type connection show "$name" 2>/dev/null)" = "802-11-wireless" ] || continue

        mark=" "
        if [ "${#active[@]}" -gt 0 ] && has "$name" "${active[@]}"; then mark="*"; fi

        range=""
        if [ "${#in_range[@]}" -gt 0 ] && has "$name" "${in_range[@]}"; then range="in range"; fi

        rows+=("$(printf '%s\t%s %-30s %s' "$name" "$mark" "$name" "$range")")
    done < <(nmcli -g NAME connection show | unescape)

    if [ "${#rows[@]}" -eq 0 ]; then
        echo "No saved Wi-Fi profiles. Add one in modules/network/wifi-profiles.nix." >&2
        exit 1
    fi

    if command -v fzf >/dev/null 2>&1; then
        sel=$(printf '%s\n' "${rows[@]}" \
            | fzf -d $'\t' --with-nth=2 --height=40% --reverse \
                  --prompt='Wi-Fi > ' --header='* = connected. ENTER to connect, ESC to cancel.') || exit 0
    else
        # fzf lives in home/stages/dev.nix; fall back so this still works
        # from a shell that does not have the user profile on PATH.
        printf '%s\n' "${rows[@]}" | cut -f2 | nl -w2 -s') ' >&2
        read -rp "Number (blank to cancel): " n
        [ -n "$n" ] || exit 0
        sel=$(printf '%s\n' "${rows[@]}" | sed -n "${n}p")
        [ -n "$sel" ] || { echo "No such entry." >&2; exit 1; }
    fi

    name=${sel%%$'\t'*}
    echo "Connecting to $name..."
    nmcli connection up "$name"

# ============================================================================
# Session Control
# ============================================================================
#
# All three require the password again on the way back in. `sleep` locks
# before it suspends and aborts rather than suspending an unlocked session -
# see the lock-and-suspend wrapper in home/modules/hyprland.nix.
#
# Keybind equivalents: SUPER + CTRL + L / S / Q.

# Lock the screen (session keeps running, windows stay open)
lock:
    loginctl lock-session

# Lock, confirm the lock is up, then suspend
sleep:
    lock-and-suspend

# Log out of Hyprland, back to the tuigreet login prompt
logout:
    hyprctl dispatch "hl.dsp.exit()"

# ============================================================================
# Information
# ============================================================================

# Show current system generation
show-generation:
    sudo nix-env --list-generations --profile /nix/var/nix/profiles/system

# Show installed packages
show-packages:
    nix-env -q

# Show system info
info:
    @echo "Hostname: $(hostname)"
    @echo "NixOS Version: $(nixos-version)"
    @echo "Kernel: $(uname -r)"
    @echo "Flake: $(nix flake metadata . --json | jq -r '.url')"

# Show flake inputs
show-inputs:
    nix flake metadata . --json | jq '.locks.nodes'

# ============================================================================
# Hardware Testing
# ============================================================================

# Stress-test CPU and GPU together with live monitors and a summary (docs/STRESS-TEST.md).
# Options: --cpu (stress-ng only), --gpu (glmark2 then vkmark), --duration D (default 10m)
[positional-arguments]
stresstest *ARGS:
    stresstest "$@"

# Build the bootable stress-test and rescue ISO (hosts/stresstest-iso) and print
# its path and sha256 for Ventoy or dd (docs/STRESS-TEST.md)
build-stresstest-iso:
    #!/usr/bin/env bash
    set -euo pipefail
    # Lowest CPU priority: squashing the store takes a while and the desktop
    # should stay usable meanwhile
    out=$(nice -n19 nix build .#stresstest-iso --no-link --print-out-paths)
    iso=$(echo "$out"/iso/*.iso)
    echo "ISO:    $iso"
    echo "Size:   $(du -h --apparent-size "$iso" | cut -f1)"
    echo "sha256: $(sha256sum "$iso" | cut -d' ' -f1)"

# ============================================================================
# VPN Management (Phase 6: Wireguard + Mullvad)
# ============================================================================

# Initialize WireGuard for a device
vpn-init DEVICE:
    sudo NIX_CONFIG_SECRETS_DIR="{{justfile_directory()}}/secrets" wireguard-helper init {{DEVICE}}

# Rotate Mullvad multi-hop servers (entry → UK exit). Keys are never rotated.
# Device addresses are read from /etc/wireguard/device-addresses (written by NixOS module).
vpn-rotate DEVICE="laptop-intel":
    #!/usr/bin/env bash
    set -euo pipefail
    if [ ! -f /etc/wireguard/device-addresses ]; then
        echo "ERROR: /etc/wireguard/device-addresses not found."
        echo "Ensure networking.wireguard-mullvad.deviceAddress is set in your NixOS config and rebuild."
        exit 1
    fi
    source /etc/wireguard/device-addresses
    sudo NIX_CONFIG_SECRETS_DIR="{{justfile_directory()}}/secrets" \
        wireguard-helper rotate {{DEVICE}} \
        --address "$DEVICE_ADDRESS" \
        --address6 "$DEVICE_ADDRESS6"
    echo "Run 'just rebuild && just vpn-restart' to apply new configuration"

# Verify VPN connection and exit location
vpn-verify:
    wireguard-helper verify

# Show VPN status
vpn-status:
    wireguard-helper status

# View VPN metrics
vpn-metrics:
    wireguard-helper metrics --tail --lines 20

# Start VPN
vpn-up:
    sudo systemctl start wg-quick-mullvad0

# Stop VPN
vpn-down:
    sudo systemctl stop wg-quick-mullvad0

# Restart VPN
vpn-restart:
    sudo systemctl restart wg-quick-mullvad0

# Kill VPN completely (stop tunnel + disable kill switch firewall)
vpn-kill:
    sudo systemctl stop wg-quick-mullvad0 || true
    sudo systemctl stop firewall || true
    @echo "VPN tunnel stopped and kill switch firewall disabled"

# Launch app through VPN (via cgroup routing)
vpn-app COMMAND:
    wireguard-helper vpn-app {{COMMAND}}

# ============================================================================
# Malware Scanner (Phase 7)
# ============================================================================

# Scan a file or directory for malware
scan PATH:
    sudo malware-scanner scan {{PATH}}

# Scan with auto-quarantine
scan-quarantine PATH:
    sudo malware-scanner scan {{PATH}} --quarantine

# Run EICAR test to verify scanner is working
test-scanner:
    malware-scanner test

# Perform manual boot scan
boot-scan:
    sudo malware-scanner boot-scan

# Show malware scanner statistics
scanner-stats:
    malware-scanner stats

# List quarantined files
quarantine-list:
    malware-scanner quarantine list

# Show quarantine size
quarantine-size:
    malware-scanner quarantine size

# Restore file from quarantine
quarantine-restore ID PATH:
    malware-scanner quarantine restore {{ID}} {{PATH}}

# Delete quarantined file permanently
quarantine-delete ID:
    malware-scanner quarantine delete {{ID}}

# Cleanup old quarantine entries
quarantine-cleanup:
    malware-scanner quarantine cleanup

# Show recent threat detections
threats-recent:
    malware-scanner database recent --limit 20

# Update malware signatures
update-signatures:
    sudo malware-scanner update

# View real-time monitor logs
scanner-logs:
    journalctl -fu malware-monitor

# Restart real-time monitor
scanner-restart:
    sudo systemctl restart malware-monitor

# ============================================================================
# Storage Management (Phase 8)
# ============================================================================

# Restic Backup Management
# ----------------------------------------------------------------------------

# Add a Restic backup repository
restic-add-repo NAME TYPE PATH:
    restic-manage add-repo {{NAME}} {{TYPE}} {{PATH}}

# Remove a Restic repository
restic-remove-repo NAME:
    restic-manage remove-repo {{NAME}}

# List all Restic repositories
restic-list-repos:
    restic-manage list-repos --verbose

# Add a backup job
restic-add-backup NAME PATHS REPO:
    restic-manage add-backup {{NAME}} --paths {{PATHS}} --repository {{REPO}}

# Remove a backup job
restic-remove-backup NAME:
    restic-manage remove-backup {{NAME}}

# List all backup jobs
restic-list-backups:
    restic-manage list-backups --verbose

# Initialize a repository
restic-init NAME:
    restic-manage init-repo {{NAME}}

# Test repository connection
restic-test NAME:
    restic-manage test-repo {{NAME}}

# Generate systemd services for backups
restic-generate:
    restic-manage generate-services

# Run a backup immediately
backup-now NAME:
    restic-backup-now {{NAME}}

# Show backup status
backup-status:
    restic-status

# List snapshots in a repository
restic-snapshots REPO:
    restic-repo {{REPO}} snapshots

# Restore from backup
restic-restore REPO SNAPSHOT TARGET:
    restic-repo {{REPO}} restore {{SNAPSHOT}} --target {{TARGET}}

# Check repository integrity
restic-check REPO:
    restic-repo {{REPO}} check

# Prune old snapshots
restic-prune REPO:
    restic-repo {{REPO}} forget --keep-daily 7 --keep-weekly 5 --keep-monthly 12 --keep-yearly 7 --prune

# ZFS Management
# ----------------------------------------------------------------------------

# Create a ZFS pool
zfs-pool NAME TYPE DEVICES:
    zfs-manage create-pool {{NAME}} {{TYPE}} {{DEVICES}}

# Create a ZFS dataset
zfs-dataset PATH:
    zfs-manage create-dataset {{PATH}}

# Setup automatic snapshots
zfs-snapshots DATASET FREQ:
    zfs-manage setup-snapshots {{DATASET}} --frequency {{FREQ}}

# List snapshot schedules
zfs-list-schedules:
    zfs-manage list-schedules

# Show ZFS status
zfs-status:
    zfs-status

# Check ZFS health
zfs-health:
    zfs-manage health

# List all datasets
zfs-list:
    zfs-manage list

# Take manual snapshot
zfs-snap DATASET:
    zfs-manage snapshot {{DATASET}}

# Show ARC statistics
zfs-arc:
    zfs-manage arc-stats

# RAID Management
# ----------------------------------------------------------------------------

# Create a RAID array
raid-create LEVEL DEVICE DEVICES:
    raid-manage create {{LEVEL}} {{DEVICE}} {{DEVICES}}

# Show RAID status
raid-status:
    raid-status

# Check RAID health
raid-health:
    raid-manage health

# Show /proc/mdstat
raid-mdstat:
    raid-manage mdstat

# Add disk to array
raid-add ARRAY DEVICE:
    raid-manage add {{ARRAY}} {{DEVICE}}

# Mark disk as failed
raid-fail ARRAY DEVICE:
    raid-manage fail {{ARRAY}} {{DEVICE}}

# Remove disk from array
raid-remove ARRAY DEVICE:
    raid-manage remove {{ARRAY}} {{DEVICE}}

# Show rebuild progress
raid-progress:
    raid-manage progress

# Update mdadm.conf
raid-update-config:
    raid-manage update-config

# Enable RAID monitoring
raid-monitor-enable:
    raid-manage monitor --enable

# Disable RAID monitoring
raid-monitor-disable:
    raid-manage monitor --disable

# ============================================================================
# Installation (Phase 1)
# ============================================================================

# Install NixOS on a new device
install-nixos DEVICE:
    @echo "Installing NixOS with configuration: {{DEVICE}}"
    @echo "Make sure you've partitioned and mounted filesystems first!"
    sudo nixos-install --flake .#{{DEVICE}}

# Generate hardware configuration for current device
gen-hardware:
    sudo nixos-generate-config --show-hardware-config > hardware-configuration.nix
    @echo "Hardware configuration saved to hardware-configuration.nix"
    @echo "Review and move to hosts/<hostname>/hardware-configuration.nix"

# ============================================================================
# Local llama.cpp models (NixOS development stage and above)
# ============================================================================

# Show model IDs, names and full native context sizes
llama-models:
    @local-llm-control models

# Select/load one model; append llama.cpp tuning flags (same OpenCode endpoint)
[positional-arguments]
llama-start MODEL="qwen3.6-35b-a3b" *FLAGS:
    @local-llm-control start "$@"

# Inspect the model's complete command without starting or downloading anything
[positional-arguments]
llama-plan MODEL="qwen3.6-35b-a3b" *FLAGS:
    @local-llm-control plan "$@"

# Download a model's pinned files, checking size and sha256 (the only way models enter the cache)
llama-fetch MODEL:
    @local-llm-control fetch {{quote(MODEL)}}

# Re-hash cached model files against their pins (default: every fetched model)
llama-verify MODEL="all":
    @local-llm-control verify {{quote(MODEL)}}

# Stop the router and its model, clearing runtime tuning
llama-stop:
    @local-llm-control stop

# Restore the declarative catalogue and automatic on-demand switching
llama-auto:
    @local-llm-control auto

# Show service status and currently loaded models
llama-status:
    @local-llm-control status

# Follow llama.cpp/model-router logs
llama-logs:
    @sudo journalctl -u llama-swap -f

# Show the flags supported by the installed CUDA/OpenBLAS build
llama-flags:
    @llama-server --help

# Token use and speed per model through llama-swap: start [NAME] | report [SESSION] | stop | list | compare A B
[positional-arguments]
llm-session *ARGS:
    @local-llm-stats session "$@"

# llama-bench a catalogue model (CUDA build, compute.slice): MODEL [--as-served] [--force] [FLAGS] | --list | --compare [MODEL]
[positional-arguments]
llm-bench *ARGS:
    @local-llm-stats bench "$@"

# ============================================================================
# Download automation (ClamAV + deterministic rules + SQLite)
# ============================================================================

# Preview scan/name/routing decisions without changing any files
downloads-preview:
    @download-sorter --dry-run

# Preview filename changes without routing to another folder
downloads-preview-names:
    @download-sorter --rename-only --dry-run

# Show the last 50 scan, rename, move and human-choice events
downloads-history:
    @download-sorter --history

# Show download issues requiring attention
downloads-issues:
    @download-sorter --issues

# Scan and rename settled downloads now; routing stays disabled
downloads-check:
    @download-sorter --rename-only

# Retry ClamAV scans after resolving a scanner or signature problem
downloads-retry:
    @download-sorter --rename-only --retry

# Record where you manually filed a scanned download; quote globs and paths
[positional-arguments]
downloads-record-choice PATTERN FILE:
    @download-sorter --pattern "$1" --record-choice "$2"

# Release a held download (scanned in part, too large or unscannable) by SHA-256
[positional-arguments]
approve-download FILE:
    @download-sorter --approve "$1"

# Restore a quarantined false positive to ~/Downloads/Restored by SHA-256
[positional-arguments]
restore-download FILE:
    @download-sorter --approve "$1" --force

# ============================================================================
# USB/IP (laptop -> devtower): a USB device plugged into laptop-intel, used on
# devtower-intel through `ssh devtower` (docs/LAPTOP-TUNNEL.md, "USB devices
# from the laptop (USB/IP)")
# ============================================================================

# laptop-intel: share a USB device with devtower over ssh (menu without BUSID)
[positional-arguments]
usb-share *ARGS:
    @usb-share "$@"

# laptop-intel: list USB devices and which are being shared
usb-share-list:
    @usb-share --list

# laptop-intel: clean up after a dropped connection (unbind, stop usbipd)
[positional-arguments]
usb-share-stop *BUSID:
    @usb-share --stop "$@"

# devtower-intel: devices attached from the laptop, and their disks
usb-remote:
    @usb-remote list

# devtower-intel: unmount that port's disks, sync and detach it (PORT from
# usb-remote; other ports are left alone), or "all" for every port. No
# default, so detaching every share takes an explicit "all".
[positional-arguments]
usb-remote-detach PORT:
    @usb-remote detach "$1"
