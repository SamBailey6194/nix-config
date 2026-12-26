# luks-backup-usb (root part): fresh, age-encrypted LUKS header backups on the
# KEYS recovery stick, following docs/BACKUP-AND-DATA-ENCRYPTION.md (finishing
# step 5). Run it as the user with `just luks-backup-usb` or `luks-backup-usb`;
# the wrapper checks the stick first, then re-runs this as root through sudo.
#
# For each configured LUKS device:
#   1. cryptsetup luksHeaderBackup into a root-only tmpfs folder
#   2. age-encrypt it to <stick>/<subdir>/<host>/.NAME-header-STAMP.age.partial
#   3. decrypt that copy back from the stick and cmp it with the header
#   4. only then rename it to NAME-header-STAMP.age, and shred the plaintext
#
# Nothing on the stick is ever deleted or overwritten (except the optional
# NAME-header-latest.age copy): every run adds date-stamped files, so older
# header generations stay available. A header taken before a TPM re-enrolment
# still restores the volume; it just lacks the newer token.

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      echo "usage: luks-backup-usb    (with the $LUKS_STICK_LABEL stick plugged in and mounted)"
      exit 0
      ;;
    *) die "takes no arguments (got '$arg')" ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  die "the root part was started without root; use luks-backup-usb (it asks sudo for you)."
fi

stick=$(find_stick)
if [ -z "$LUKS_RECIPIENTS_FILE" ]; then
  need_tty
fi
make_workdir

dest="$stick/$LUKS_SUBDIR/$LUKS_HOST"
stamp=$(date -u +%Y%m%dT%H%M%SZ)

# Hand the files to whoever owns the stick's agenix/ folder (the user, as
# udiskie mounts it), so `ls` on the stick works without sudo. Failure is only
# a warning: a FAT stick cannot change ownership and that is fine.
owner=$(stat -c '%u:%g' -- "$stick/agenix")
give_to_owner() {
  chown -- "$owner" "$@" 2>/dev/null || warn "could not chown $* to $owner (FAT stick?); left as root"
}

if [ ! -d "$dest" ]; then
  mkdir -p -- "$dest"
  chmod 0700 -- "$dest" 2>/dev/null || true
  give_to_owner "$dest" "$stick/$LUKS_SUBDIR"
fi

say "stick: $stick"
say "writing to: $dest (nothing there is deleted)"
if [ -n "$LUKS_RECIPIENTS_FILE" ]; then
  say "encrypting to the configured age recipients; the check step decrypts with $stick/$LUKS_IDENTITY"
else
  say "encrypting with a passphrase (age -p): per device, type it twice to encrypt and once more to check."
  say "Use the passphrase you keep for these headers; an empty one makes age generate and show one."
fi
echo

ok=0
failed=0
skipped=0
while IFS=$'\t' read -r -u 3 name dev; do
  [ -n "$name" ] || continue
  echo "== $name ($dev)"
  if [ ! -b "$dev" ]; then
    case "$dev" in
      *REPLACE-WITH*) warn "$name: the device path is still a placeholder in the host configuration; skipped." ;;
      *) warn "$name: $dev is not present (drive unplugged or not converted yet); skipped." ;;
    esac
    skipped=$((skipped + 1))
    continue
  fi
  if ! cryptsetup isLuks "$dev"; then
    warn "$name: $dev is not a LUKS device; skipped."
    skipped=$((skipped + 1))
    continue
  fi

  hdr="$WORK/$name-header.img"
  check="$WORK/$name-check.img"
  final="$dest/$name-header-$stamp.age"
  partial="$dest/.$name-header-$stamp.age.partial"
  if [ -e "$final" ] || [ -e "$partial" ]; then
    warn "$name: $final already exists; not overwriting."
    failed=$((failed + 1))
    continue
  fi

  if ! cryptsetup luksHeaderBackup --header-backup-file "$hdr" "$dev"; then
    warn "$name: cryptsetup luksHeaderBackup failed."
    failed=$((failed + 1))
    continue
  fi

  if [ -n "$LUKS_RECIPIENTS_FILE" ]; then
    enc=(age -e -R "$LUKS_RECIPIENTS_FILE")
  else
    say "$name: passphrase to encrypt the header:"
    enc=(age -e -p)
  fi
  if ! "${enc[@]}" -o "$partial" -- "$hdr"; then
    warn "$name: age encryption failed."
    rm -f -- "$partial"
    failed=$((failed + 1))
    continue
  fi
  # Make sure the bytes are on the stick before reading them back.
  sync -f -- "$partial"

  say "$name: checking the copy on the stick decrypts to the same header:"
  if age_decrypt "$stick" "$partial" "$check" && cmp -s -- "$hdr" "$check"; then
    # -n: never replace an existing file; its exit status differs between
    # coreutils versions, so check the result instead.
    mv -n -- "$partial" "$final" || true
    if [ -e "$partial" ]; then
      warn "$name: could not rename $partial to $final."
      failed=$((failed + 1))
      continue
    fi
    chmod 0600 -- "$final" 2>/dev/null || true
    give_to_owner "$final"
    if [ "$LUKS_LATEST" = 1 ]; then
      cp -- "$final" "$dest/$name-header-latest.age" || warn "$name: could not write $name-header-latest.age"
      chmod 0600 -- "$dest/$name-header-latest.age" 2>/dev/null || true
      give_to_owner "$dest/$name-header-latest.age"
    fi
    say "$name: OK -> $final"
    ok=$((ok + 1))
  else
    # Our own half-written file, never anything that was there before.
    rm -f -- "$partial"
    warn "$name: the encrypted copy did not decrypt to the same header (wrong passphrase at the check, or a bad stick); nothing kept for this device."
    failed=$((failed + 1))
  fi
  shred -u -- "$hdr" "$check" 2>/dev/null || true
  echo
done 3< <(each_device)

sync -f -- "$dest" 2>/dev/null || sync

mkdir -p -- "$LUKS_STATE_DIR"
if [ "$failed" -eq 0 ] && [ "$ok" -gt 0 ]; then
  # umask 022 in a subshell: make_workdir set 077, and the reminder reads
  # this stamp as the user.
  (umask 022; date -u +%Y-%m-%dT%H:%M:%SZ >"$LUKS_STATE_DIR/last-backup")
fi

say "done: $ok backed up, $failed failed, $skipped skipped."
if [ "$failed" -gt 0 ]; then
  exit 1
fi
if [ "$ok" -eq 0 ]; then
  die "no header was backed up (no configured LUKS device is present). Nothing written."
fi
say "Keep the stick somewhere safe, then eject it (just usb-eject). Check the backups later with: just luks-header-verify"
