# usb-share: lend a USB device plugged into this laptop to devtower-intel
# over USB/IP, for the length of one `ssh devtower` session
# (docs/LAPTOP-TUNNEL.md, "USB devices from the laptop (USB/IP)").
#
# Set by pkgs/usb-share.nix ahead of this file:
#   USBIP           kernel-matched usbip binary (absolute, so sudo runs exactly it)
#   USBIPD_PORT     where usbipd listens on this laptop's loopback
#   FORWARD_PORT    first loopback port tried on the desktop for the reverse forward
#   SSH_HOST        ssh alias of the desktop
#   SYSTEMCTL       systemctl of the running system
#
# Transport: usbipd listens here (loopback only: IPAddressDeny on its unit),
# `ssh -R 127.0.0.1:<port>:127.0.0.1:<usbipd>` makes it reachable on the
# desktop's loopback, and usb-remote there attaches through that. No firewall
# port is opened on either machine; everything rides on SSH (TCP 22) inside
# the wg-devtower tunnel.

DRIVER=/sys/bus/usb/drivers/usbip-host
busid_re='^[0-9]+-[0-9]+(\.[0-9]+)*$'

# Where cleanup that could not finish leaves a note (see cleanup).
STATE_DIR=${XDG_STATE_HOME:-$HOME/.local/state}/usb-share
STALE=$STATE_DIR/needs-stop

# sudo as the cleanup trap may run it: plain sudo by default, sudo -n once
# there is no terminal to ask for a password on (see cleanup).
SUDO=(sudo)

# `|| true`: after a hang-up stderr is a dead terminal, and a failed write
# must not abort (errexit) the cleanup that is printing it.
die() { echo "usb-share: $*" >&2 || true; exit 1; }
say() { echo "usb-share: $*" >&2 || true; }

usage() {
  cat <<EOF
usage: usb-share [--host HOST] [--yes] [BUSID] [-- COMMAND...]
       usb-share --list
       usb-share --stop [BUSID]

Lends one USB device on this laptop to ${SSH_HOST} over USB/IP while an SSH
session is open. Without BUSID, shows a menu. Without COMMAND you get your
normal login shell on ${SSH_HOST}; the device stays attached until you leave
it (exit, Ctrl-D, or the connection drops), then it comes back here.

  --list        local USB devices (busid, name) and which are being shared
  --stop        clean up after a dropped connection or a closed terminal:
                unbind BUSID (or every shared device) and stop usbipd
  --host HOST   ssh alias of the desktop (default: ${SSH_HOST})
  --yes         do not ask before sharing
EOF
}

# Devices bound to usbip-host, i.e. currently exported by this laptop.
bound() {
  local d
  [ -d "$DRIVER" ] || return 0
  for d in "$DRIVER"/*; do
    d=${d##*/}
    [[ $d =~ $busid_re ]] && echo "$d"
  done
  return 0
}

# "busid<TAB>vid:pid<TAB>name" for each local device usbip can export (it
# already leaves hubs out and names devices from usb.ids).
devices() {
  { "$USBIP" list -l 2>/dev/null || true; } | awk '
    /^ - busid / { busid = $3; id = $4; gsub(/[()]/, "", id); getline; sub(/^ +/, ""); print busid "\t" id "\t" $0 }'
}

list() {
  local b devs
  devs=$(devices)
  echo "USB devices on this laptop (usbip list -l):"
  [ -z "$devs" ] || while IFS=$'\t' read -r b id name; do
    if [ -e "$DRIVER/$b" ]; then
      printf '  %-8s %-10s %s  [shared]\n' "$b" "$id" "$name"
    else
      printf '  %-8s %-10s %s\n' "$b" "$id" "$name"
    fi
  done <<<"$devs"
  # Bound devices vanish from `usbip list -l`'s names on some kernels; show them anyway.
  for b in $(bound); do
    grep -q "^$b"$'\t' <<<"$devs" || printf '  %-8s %-10s %s  [shared]\n' "$b" "?" "(bound to usbip-host)"
  done
  echo
  if "$SYSTEMCTL" is-active --quiet usbipd.service; then
    echo "usbipd: running (127.0.0.1:${USBIPD_PORT} only)"
  else
    echo "usbipd: stopped"
  fi
  if [ -e "$STALE" ]; then
    echo
    echo "An earlier share could not clean up (see $STALE): run usb-share --stop"
  fi
}

# Stop usbipd once nothing is exported any more, so it is not left listening.
stop_usbipd_if_idle() {
  if [ -z "$(bound)" ] && "$SYSTEMCTL" is-active --quiet usbipd.service; then
    "${SUDO[@]}" "$SYSTEMCTL" stop usbipd.service || { say "could not stop usbipd.service"; return 1; }
  fi
  return 0
}

unbind() {
  local b=$1
  if [ -e "$DRIVER/$b" ]; then
    # usbip unbind also hands the device back to its normal driver
    # (usb-storage etc.), so it reappears on this laptop.
    "${SUDO[@]}" "$USBIP" unbind -b "$b" >/dev/null || { say "could not unbind $b (still shared?): usb-share --stop $b"; return 1; }
  fi
  return 0
}

stop() {
  local b
  if [ $# -gt 0 ]; then
    [[ $1 =~ $busid_re ]] || die "not a busid: $1"
    unbind "$1" || true
  else
    for b in $(bound); do unbind "$b" || true; done
  fi
  stop_usbipd_if_idle || true
  [ -n "$(bound)" ] || rm -f "$STALE"
  say "done. If ${SSH_HOST} still lists the device (usb-remote), the kernel there drops it"
  say "when its TCP connection closes; usb-remote detach clears anything left."
}

# Refuse a device this laptop is still using: binding it to usbip-host
# yanks it from its driver, which for a mounted stick is like pulling it out.
check_not_mounted() {
  local b=$1 blk path mounted=""
  for blk in /sys/block/*; do
    path=$(readlink -f "$blk")
    case "$path" in
      */"$b"/*)
        mounted+=$(lsblk -nro MOUNTPOINTS "/dev/${blk##*/}" 2>/dev/null | grep -v '^$' || true)
        ;;
    esac
  done
  [ -z "$mounted" ] || die "$b is mounted here (${mounted//$'\n'/, }); unmount it first"
}

pick() {
  local -a ids names
  local b id name i
  while IFS=$'\t' read -r b id name; do
    ids+=("$b")
    names+=("$b  $id  $name")
  done < <(devices)
  [ ${#ids[@]} -gt 0 ] || die "no exportable USB devices found (usbip list -l)"
  [ -t 0 ] || die "no BUSID given and no terminal to ask on"
  echo "Which device should ${SSH_HOST} get?" >&2
  for i in "${!names[@]}"; do printf '  %d) %s\n' "$((i + 1))" "${names[$i]}" >&2; done
  read -rp "number: " i
  [[ $i =~ ^[0-9]+$ ]] && [ "$i" -ge 1 ] && [ "$i" -le ${#ids[@]} ] || die "no such entry"
  echo "${ids[$((i - 1))]}"
}

warn_writes() {
  cat >&2 <<'EOF'
usb-share: NOTE: USB/IP over SSH is slow, and a dropped connection mid-write can
  corrupt the stick. Read files over it freely, but do dd/Ventoy/flashing jobs
  locally on this laptop. Unmount (or sync) on the desktop before leaving.
EOF
}

# ---------------------------------------------------------------------------

host=$SSH_HOST
yes=0
busid=""
cmd=()
mode=share
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help) usage; exit 0 ;;
    --list | -l) mode=list ;;
    --stop) mode=stop ;;
    --host) [ $# -ge 2 ] || die "--host needs a value"; host=$2; shift ;;
    --yes | -y) yes=1 ;;
    --) shift; cmd=("$@"); break ;;
    -*) die "unknown option $1 (see --help)" ;;
    *) [ -z "$busid" ] || die "one BUSID at a time"; busid=$1 ;;
  esac
  shift
done

case "$mode" in
  list) list; exit 0 ;;
  stop) if [ -n "$busid" ]; then stop "$busid"; else stop; fi; exit 0 ;;
esac

[ -n "$busid" ] || busid=$(pick)
[[ $busid =~ $busid_re ]] || die "not a busid: $busid (see usb-share --list)"
[ -e "/sys/bus/usb/devices/$busid" ] || die "no USB device $busid here (see usb-share --list)"
name=$(devices | awk -F'\t' -v b="$busid" '$1 == b { print $3 }')
check_not_mounted "$busid"

say "sharing $busid ${name:+($name) }with $host"
warn_writes
if [ "$yes" = 0 ] && [ -t 0 ]; then
  read -rp "Continue? [Y/n] " ans
  case "$ans" in [nN]*) exit 1 ;; esac
fi

# Connect to the alias's resolved HostName, user, port and keys, not to the
# alias itself: the alias carries LocalForward lines (dev servers), which
# would clash with an `ssh devtower` already open and so trip
# ExitOnForwardFailure, which the reverse forward needs (without it ssh
# carries on without the forward and the attach fails confusingly).
declare -A g=()
idfiles=()
while read -r k v; do
  case "$k" in
    identityfile) idfiles+=("$v") ;;
    *) g[$k]=$v ;;
  esac
done < <(ssh -G "$host")
sshopts=(
  -p "${g[port]:-22}"
  -o IdentitiesOnly="${g[identitiesonly]:-no}"
  -o AddKeysToAgent="${g[addkeystoagent]:-no}"
  -o ExitOnForwardFailure=yes
  # Notice a dead link within ~45 s rather than waiting for TCP to give up:
  # until then the desktop still thinks the device is attached.
  -o ServerAliveInterval=15
  -o ServerAliveCountMax=3
)
for f in "${idfiles[@]}"; do
  f=${f/#\~/$HOME}
  [ -r "$f" ] && sshopts+=(-i "$f")
done
target="${g[user]:+${g[user]}@}${g[hostname]:-$host}"

# Give the device back on every way out. After a hang-up (terminal closed)
# or without a terminal at all, sudo cannot ask for a password, so it runs
# as sudo -n: that works while sudo's timestamp is still fresh, and when it
# is not, the device stays bound and usbipd running (loopback only, so not
# exposed) and a note goes to the journal and $STALE saying `usb-share
# --stop` is needed, rather than failing silently.
hup=0
errf=""
# shellcheck disable=SC2329 # run by the EXIT trap
cleanup() {
  trap - EXIT INT TERM HUP
  local ok=1 msg
  [ -z "$errf" ] || rm -f "$errf"
  if [ "$hup" = 1 ] || ! [ -t 0 ]; then SUDO=(sudo -n); fi
  unbind "$busid" || ok=0
  stop_usbipd_if_idle || ok=0
  if [ "$ok" = 1 ]; then
    say "$busid is back on this laptop"
    return 0
  fi
  msg="could not give $busid back (no terminal for sudo's password): run usb-share --stop"
  say "$msg"
  logger -t usb-share -p user.warning "$msg" 2>/dev/null || true
  { mkdir -p "$STATE_DIR" && echo "$(date -Is) $msg" >>"$STALE"; } 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# A hung-up terminal still passes -t 0, but nobody can answer a prompt.
trap 'hup=1; exit 129' HUP

sudo "$SYSTEMCTL" start usbipd.service
if [ -e "$DRIVER/$busid" ]; then
  say "$busid is already bound to usbip-host (a previous share?); reusing it"
else
  sudo "$USBIP" bind -b "$busid" >/dev/null
fi

# The remote command, quoted for the desktop's login shell (printf %q output
# is valid for both bash and zsh).
cmdq=""
if [ ${#cmd[@]} -gt 0 ]; then
  cmdq="-- $(printf '%q ' "${cmd[@]}")"
fi

# A second usb-share (another device) already holds the first port on the
# desktop: ssh then fails with "remote port forwarding failed"; try the next
# few. Its own stderr is copied to a file to tell that apart from other
# failures (both exit 255).
errf=$(mktemp)
rc=255
for port in $(seq "$FORWARD_PORT" $((FORWARD_PORT + 9))); do
  remote="$(printf '%q ' usb-remote attach "$port" "$busid")$cmdq"
  : >"$errf"
  set +e
  ssh -t "${sshopts[@]}" -R "127.0.0.1:${port}:127.0.0.1:${USBIPD_PORT}" "$target" "$remote" 2> >(tee "$errf" >&2)
  rc=$?
  set -e
  wait # for tee to flush
  if [ "$rc" = 255 ] && grep -q "remote port forwarding failed" "$errf"; then
    say "port $port is taken on $host, trying $((port + 1))"
    continue
  fi
  break
done
rm -f "$errf"
exit "$rc"
