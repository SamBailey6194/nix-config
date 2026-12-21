# usb-remote: the desktop half of usb-share (docs/LAPTOP-TUNNEL.md, "USB
# devices from the laptop (USB/IP)").
#
# Set by pkgs/usb-share.nix ahead of this file:
#   USBIP   kernel-matched usbip binary (absolute, so sudo runs exactly it)

VHCI_STATE=/var/run/vhci_hcd
# Absolute, so that sudo runs this cat whatever sudo's secure_path is.
CAT=$(command -v cat)

# `|| true`: after a hang-up stderr is a dead terminal, and a failed write
# must not abort (errexit) the cleanup that is printing it.
die() { echo "usb-remote: $*" >&2 || true; exit 1; }
say() { echo "usb-remote: $*" >&2 || true; }

usage() {
  cat <<'EOF'
usage: usb-remote [list]           devices attached over USB/IP, and their disks
       usb-remote detach PORT      unmount that port's disks, sync and detach it
                                   (PORT from list); other ports are left alone
       usb-remote detach all       the same for every USB/IP disk and port
       usb-remote attach FWDPORT BUSID [-- COMMAND...]
                                   used by the laptop's usb-share over ssh -R
EOF
}

# vhci ports in use (the PORT of `usbip detach -p`) with the local busid
# each device got on this machine, from sysfs. Not from `usbip port`: the
# remote side of each port is recorded in /var/run/vhci_hcd, which only root
# can read, while the status files are world-readable.
# Columns: hub port sta spd dev sockfd local_busid; sta 6 = VDEV_ST_USED.
used() {
  local f
  for f in /sys/devices/platform/vhci_hcd.*/status*; do
    [ -r "$f" ] && awk 'NR > 1 && $3 + 0 == 6 { print $2 + 0, $7 }' "$f"
  done
  return 0
}

ports() { used | cut -d' ' -f1; }

in_use() { ports | grep -qx "$1"; }

# Block devices that sit behind vhci_hcd, i.e. arrived over USB/IP.
vhci_disks() {
  local blk
  for blk in /sys/block/*; do
    case "$(readlink -f "$blk")" in
      */vhci_hcd*) echo "/dev/${blk##*/}" ;;
    esac
  done
  return 0
}

# Block devices behind one vhci port only: the status file's local_busid
# (e.g. 3-1) is the USB device's own sysfs directory under vhci_hcd, so a
# disk whose sysfs path runs through it belongs to that port and no other.
port_disks() {
  local lb blk
  lb=$(used | awk -v p="$1" '$1 == p { print $2 }')
  [ -n "$lb" ] || return 0
  for blk in /sys/block/*; do
    case "$(readlink -f "$blk")" in
      */vhci_hcd*/"$lb"/*) echo "/dev/${blk##*/}" ;;
    esac
  done
  return 0
}

# The remote side of a port as usbip attach recorded it: "host tcpport busid"
# in root-only /var/run/vhci_hcd/port<N>. $1 = port, then the sudo to use
# (sudo -n where no password prompt is possible). Prints nothing if unreadable.
port_record() {
  local p=$1
  shift
  "$@" "$CAT" "$VHCI_STATE/port$p" 2>/dev/null || true
}

list() {
  local disks p d
  if [ -z "$(ports)" ]; then
    echo "No USB devices attached over USB/IP."
    return 0
  fi
  # Unprivileged, `usbip port` shows each port and device but not where it
  # came from ("unknown host"): everything here comes from the laptop.
  echo "Attached over USB/IP from the laptop (ports: $(ports | paste -sd ' '))"
  { "$USBIP" port 2>/dev/null || true; } | grep -v -e '^Imported USB devices' -e '^====' -e 'unknown host' -e '^$' || true
  disks=$(vhci_disks)
  if [ -n "$disks" ]; then
    echo
    for p in $(ports); do
      d=$(port_disks "$p" | paste -sd ' ')
      echo "port $p: ${d:-(no disk)}"
    done
    # shellcheck disable=SC2086 # one word per disk
    lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS $disks
  fi
  echo
  echo "Detach safely with: usb-remote detach PORT (only that device; or: usb-remote detach all)"
}

# Unmount the given disks (and their partitions), as detaching with a
# mounted, dirty filesystem is the same as pulling the stick out. Only the
# disks named: another share's disks stay mounted. $1 = 1 for sudo -n (no
# terminal to ask on), then the disks.
unmount_disks() {
  local mp sudo=(sudo)
  [ "$1" = 1 ] && sudo=(sudo -n)
  shift
  sync
  [ $# -gt 0 ] || return 0
  while read -r mp; do
    [ -n "$mp" ] || continue
    say "unmounting $mp"
    "${sudo[@]}" umount "$mp" || { say "could not unmount $mp (busy? close files there, then usb-remote detach)"; return 1; }
  done < <(lsblk -nro MOUNTPOINTS "$@" 2>/dev/null | grep -v '^$' || true)
  return 0
}

detach_port() {
  sudo "$USBIP" detach -p "$1" >/dev/null && say "detached port $1"
}

detach() {
  local p disks
  [ $# -eq 1 ] || die "usage: usb-remote detach PORT|all"
  if [ "$1" = all ]; then
    mapfile -t disks < <(vhci_disks)
    unmount_disks 0 "${disks[@]}" || exit 1
    for p in $(ports); do detach_port "$p"; done
  else
    p=$1
    [[ $p =~ ^[0-9]+$ ]] || die "not a port number: $p (see usb-remote list)"
    p=$((10#$p))
    in_use "$p" || die "port $p is not in use (see usb-remote list)"
    # Only this port's disks: the other ports may be other shares in use.
    mapfile -t disks < <(port_disks "$p")
    unmount_disks 0 "${disks[@]}" || exit 1
    detach_port "$p"
  fi
}

attach() {
  [ $# -ge 2 ] || die "usage: usb-remote attach FWDPORT BUSID [-- COMMAND...]"
  local fport=$1 busid=$2 before_ports disk shell rc=0 p mine
  shift 2
  [[ $fport =~ ^[0-9]+$ ]] || die "not a port: $fport"
  [[ $busid =~ ^[0-9]+-[0-9]+(\.[0-9]+)*$ ]] || die "not a busid: $busid"
  if [ $# -gt 0 ]; then
    [ "$1" = -- ] || die "unexpected argument: $1"
    shift
  fi

  [ -d /sys/devices/platform/vhci_hcd.0 ] ||
    die "vhci-hcd is not loaded here (services.usbipShare.client.enable; or: sudo modprobe vhci-hcd)"

  # What identifies this share's port. Each live share has its own forward
  # port (ssh -R binds it exclusively), and usbip attach records
  # "127.0.0.1 <fport> <busid>" for the port it took, so that record names
  # exactly one port even with other shares attaching and leaving meanwhile.
  mine="127.0.0.1 $fport $busid"
  before_ports=$(ports)
  vport="" how="" vlb="" hup=0
  new=()

  # Is $vport still this share's? $1 = 1 for sudo -n. A port is only reused
  # by another share once ours has been released, so this guards cleanup
  # after a drop; anything that cannot be confirmed is left alone.
  # shellcheck disable=SC2329 # called from cleanup, run by the EXIT trap
  still_mine() {
    in_use "$vport" || return 1
    case "$how" in
      record)
        if [ "$1" = 1 ]; then
          [ "$(port_record "$vport" sudo -n)" = "$mine" ]
        else
          [ "$(port_record "$vport" sudo)" = "$mine" ]
        fi
        ;;
      diff)
        # No record to go by: only while ours is still the one port that
        # was not in use before the attach, on the same local device.
        [ "$(ports | grep -vxF -f <(printf '%s\n' "$before_ports") | paste -sd ' ')" = "$vport" ] &&
          [ "$(used | awk -v p="$vport" '$1 == p { print $2 }')" = "$vlb" ]
        ;;
      *) return 1 ;;
    esac
  }

  # Detach on every way out once attached: the kernel holds the forwarded TCP
  # connection, and ssh does not end the session while that channel is open,
  # so a device left attached would also leave usb-share hanging. Only this
  # share's port, and only the disks behind it: other usb-shares may be
  # attached at the same time, with their disks mounted.
  # shellcheck disable=SC2329 # run by the EXIT trap
  cleanup() {
    trap - EXIT HUP INT TERM
    local nonint=0 disks=()
    [ -n "$vport" ] || return 0
    # No terminal (a dropped connection, or run from a script): sudo -n, as
    # no password prompt is possible; a port that then cannot be confirmed
    # as ours is left alone (it goes away with the connection anyway).
    if [ "$hup" = 1 ] || ! [ -t 0 ]; then nonint=1; fi
    if ! in_use "$vport"; then
      # The kernel lets go when the connection closes, or it was detached
      # by hand (usb-remote detach).
      say "$busid (port $vport) is already detached"
      return 0
    fi
    if ! still_mine "$nonint"; then
      say "port $vport is no longer $busid from this share (or cannot be checked without sudo); leaving it. usb-remote list"
      return 0
    fi
    sync
    mapfile -t disks < <(port_disks "$vport")
    unmount_disks "$nonint" "${disks[@]}" || say "unmount failed; detaching anyway (data was synced)"
    if [ "$nonint" = 1 ]; then
      sudo -n "$USBIP" detach -p "$vport" >/dev/null 2>&1 || { say "could not detach port $vport without a password: usb-remote detach $vport"; return 0; }
    else
      sudo "$USBIP" detach -p "$vport" >/dev/null || { say "could not detach port $vport: usb-remote detach $vport"; return 0; }
    fi
    say "detached $busid (port $vport)"
  }
  trap cleanup EXIT
  # A hung-up terminal still passes -t 0, but nobody can answer a prompt.
  trap 'hup=1; exit 129' HUP
  trap 'exit 143' TERM

  # The laptop's usbipd, reached through ssh's reverse forward on loopback.
  sudo "$USBIP" --tcp-port "$fport" attach -r 127.0.0.1 -b "$busid" ||
    die "attach failed (usbip versions differ? busid not bound on the laptop?)"

  # usbip has written the record by the time attach returns; the short retry
  # only covers a slow sysfs status update. Only ports that were free before
  # this attach count: a port the kernel released when an earlier connection
  # dropped keeps its old record, which can read exactly like ours (same
  # forward port, same busid) while another share is already on that port.
  # More than one match means a stale record is still in the way; retry
  # rather than guess, as it is overwritten once that port's new owner writes
  # its own record.
  local matches
  for _ in $(seq 1 10); do
    matches=()
    for p in $(ports | grep -vxF -f <(printf '%s\n' "$before_ports") || true); do
      [ "$(port_record "$p" sudo)" = "$mine" ] && matches+=("$p")
    done
    if [ ${#matches[@]} -eq 1 ]; then
      vport=${matches[0]} how=record
      break
    fi
    sleep 0.5
  done
  [ -n "$vport" ] || [ ${#matches[@]} -le 1 ] ||
    die "attached, but ports ${matches[*]} all claim $busid (a stale usbip record): usb-remote list; usb-remote detach PORT"
  if [ -z "$vport" ]; then
    # Last resort (no readable record): the snapshot difference, but only
    # if it is a single port, as with concurrent shares a new port may be
    # another share's.
    p=$(ports | grep -vxF -f <(printf '%s\n' "$before_ports") || true)
    if [ -n "$p" ] && [ "$(wc -l <<<"$p")" = 1 ]; then
      vport=$p how=diff
      vlb=$(used | awk -v p="$vport" '$1 == p { print $2 }')
      say "no usbip record for $busid; taking the one new port, $vport"
    else
      die "attached, but cannot tell which vhci port is $busid (see usb-remote list; usb-remote detach PORT)"
    fi
  fi

  # Wait for udev to create the device nodes, then report this port's disks.
  command -v udevadm >/dev/null && udevadm settle --timeout=10 2>/dev/null || true
  for _ in $(seq 1 20); do
    mapfile -t new < <(port_disks "$vport")
    [ ${#new[@]} -gt 0 ] && break
    sleep 0.5
  done
  for disk in "${new[@]}"; do [ -b "$disk" ] || say "$disk has no device node yet"; done

  echo
  say "attached $busid from the laptop as USB/IP port $vport"
  { "$USBIP" port 2>/dev/null || true; } | awk -v p="$(printf 'Port %02d:' "$vport")" '
    index($0, p) == 1 { on = 1; next } /^Port / { on = 0 } on && NF && !/unknown host/ { sub(/^ +/, "  "); print }'
  if [ ${#new[@]} -gt 0 ]; then
    lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "${new[@]}"
  else
    say "no block device behind port $vport (not a storage device, or still settling: usb-remote list)"
  fi
  cat >&2 <<'EOF2'
usb-remote: NOTE: USB/IP over SSH is slow, and a dropped connection mid-write can
  corrupt the stick. Do dd/Ventoy/flashing jobs locally on the laptop.
  Unmount before leaving; on exit this shell unmounts what it can and detaches.
EOF2
  echo

  # For scripts (and the shell's own use): this port's disks and the port.
  USB_REMOTE_DEVICES="${new[*]}"
  USB_REMOTE_PORT=$vport
  export USB_REMOTE_DEVICES USB_REMOTE_PORT

  # A handler (not ''): ignored signals stay ignored in children, so Ctrl-C
  # would no longer stop a command. This way Ctrl-C reaches the command (or
  # the interactive shell's own job) and this script carries on to clean up.
  trap ':' INT
  if [ $# -gt 0 ]; then
    "$@" || rc=$?
  else
    shell=$(getent passwd "$(id -un)" | cut -d: -f7)
    [ -x "${shell:-}" ] || shell=${SHELL:-/bin/sh}
    say "opening $shell on $(hostname); exit it to give the device back"
    "$shell" -l || true
  fi
  exit "$rc"
}

case "${1:-list}" in
  list) list ;;
  detach) shift; detach "$@" ;;
  attach) shift; attach "$@" ;;
  -h | --help | help) usage ;;
  *) usage >&2; exit 1 ;;
esac
