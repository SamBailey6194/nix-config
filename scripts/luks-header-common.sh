# Shared helpers for luks-backup-usb and luks-header-verify
# (modules/security/luks-backup-usb.nix). Not run on its own: the module
# prepends a block that sets the LUKS_* variables below, then this file, then
# the tool's own script, and builds the result with writeShellApplication, so
# every command comes from the Nix store (PATH is not inherited).
#
# Expected variables (set by the module):
#   LUKS_TOOL          name used in messages (luks-backup-usb / luks-header-verify)
#   LUKS_HOST          this machine's host name; backups live under <subdir>/<host>
#   LUKS_STICK_LABEL   filesystem label of the recovery stick (KEYS)
#   LUKS_SUBDIR        folder on the stick for headers (luks)
#   LUKS_DEVICES_FILE  "name<TAB>device" per line, derived from the configuration
#   LUKS_RECIPIENTS_FILE  age recipients file, or empty for passphrase mode (age -p)
#   LUKS_IDENTITY      identity path relative to the stick, for recipient mode
#   LUKS_STATE_DIR     root-owned state (last successful run stamps)

die() {
  echo "$LUKS_TOOL: $*" >&2
  exit 1
}

warn() {
  echo "$LUKS_TOOL: warning: $*" >&2
}

say() {
  echo "$LUKS_TOOL: $*"
}

# Print the mount point of the recovery stick, or explain why there is none and
# fail. The stick is normally unplugged, so this is the common failure and must
# never look like success: the old module exited 0 here and nobody noticed.
find_stick() {
  local target
  # -S LABEL=... matches by source; the first line is enough, as a label is
  # meant to be unique. udiskie mounts it at /run/media/<user>/KEYS.
  target=$(findmnt -rno TARGET -S "LABEL=$LUKS_STICK_LABEL" 2>/dev/null | head -n 1 || true)
  # findmnt -r escapes spaces and other odd characters as \x20 and so on.
  target=$(printf '%b' "$target")
  if [ -z "$target" ]; then
    die "the $LUKS_STICK_LABEL stick is not mounted. Plug it in, let udiskie mount it (or 'udisksctl mount -b /dev/disk/by-label/$LUKS_STICK_LABEL'), then run this again."
  fi
  if ! mountpoint -q "$target"; then
    die "$target is not a mount point; refusing to write to the underlying directory."
  fi
  # The KEYS stick always carries the agenix recovery key. Checking for it
  # avoids writing headers to some other stick that happens to share the label.
  if [ ! -d "$target/agenix" ]; then
    die "$target has no agenix/ folder, so it does not look like the $LUKS_STICK_LABEL recovery stick. Nothing written."
  fi
  printf '%s\n' "$target"
}

# Passphrase mode reads from the terminal (age opens /dev/tty itself), so fail
# early with a clear message instead of halfway through the first device.
need_tty() {
  if ! { : </dev/tty; } 2>/dev/null; then
    die "needs a terminal for the passphrase prompts; run it from a terminal (just $LUKS_TOOL)."
  fi
}

# Root-only scratch space on tmpfs (/run), so decrypted headers never touch a
# disk. Everything in it is shredded on exit, whatever the exit path.
WORK=""
make_workdir() {
  umask 077
  WORK=$(mktemp -d "/run/$LUKS_TOOL.XXXXXX")
  trap cleanup_workdir EXIT
  trap 'exit 130' INT TERM HUP
}

cleanup_workdir() {
  if [ -n "$WORK" ] && [ -d "$WORK" ]; then
    find "$WORK" -type f -exec shred -u -- {} + 2>/dev/null || true
    rm -rf -- "$WORK"
  fi
}

# age decryption of a backup made by luks-backup-usb. Passphrase-encrypted
# files are detected by age itself; recipient mode needs the identity on the
# stick (the sam-keys-recovery key, which may ask for its own passphrase).
age_decrypt() {
  local stick=$1 in=$2 out=$3
  if [ -n "$LUKS_RECIPIENTS_FILE" ] && ! age_is_passphrase "$in"; then
    age -d -i "$stick/$LUKS_IDENTITY" -o "$out" -- "$in"
  else
    age -d -o "$out" -- "$in"
  fi
}

# An age file made with -p has a single scrypt stanza in its plain-text header.
age_is_passphrase() {
  head -c 512 -- "$1" | grep -aq '^-> scrypt '
}

# The configured devices, one "name<TAB>device" per line.
each_device() {
  grep -v '^[[:space:]]*$' "$LUKS_DEVICES_FILE" || true
}
