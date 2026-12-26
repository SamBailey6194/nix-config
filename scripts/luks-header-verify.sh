# luks-header-verify (root part): the non-destructive LUKS header restore test
# (Phase 3F). Run it as the user with `just luks-header-verify` or
# `luks-header-verify [--test-passphrase]`; the wrapper checks the stick, then
# re-runs this as root through sudo.
#
# For each configured LUKS device it takes the newest backup on the KEYS stick
# and, without writing to any disk:
#   1. decrypts it into a root-only tmpfs folder
#   2. checks it is a readable LUKS header (cryptsetup isLuks / luksDump)
#   3. compares its UUID with the live device, and compares it byte for byte
#      with a fresh luksHeaderBackup of the live device. A difference means the
#      header changed after the backup (a TPM re-enrolment, a new or removed
#      keyslot or token): the old backup still restores the volume, but take a
#      new one so the stick matches.
#   4. with --test-passphrase, asks for a passphrase and checks a keyslot in the
#      backup header opens with it (cryptsetup open --test-passphrase, external
#      token plugins disabled so the TPM cannot answer for you). Nothing is
#      mapped or mounted.
# Then it shreds the decrypted copies. It never runs luksHeaderRestore.

test_pass=0
for arg in "$@"; do
  case "$arg" in
    --test-passphrase) test_pass=1 ;;
    -h | --help)
      echo "usage: luks-header-verify [--test-passphrase]"
      exit 0
      ;;
    *) die "unknown argument '$arg' (only --test-passphrase)" ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  die "the root part was started without root; use luks-header-verify (it asks sudo for you)."
fi

stick=$(find_stick)
need_tty
make_workdir

hostdir="$stick/$LUKS_SUBDIR/$LUKS_HOST"

# Newest backup for a device: the date-stamped files luks-backup-usb writes
# (UTC stamps sort correctly as text), else a hand-made NAME-header.age from
# the documented manual procedure, in the luks folder or at the stick root.
newest_backup() {
  local name=$1 f latest=""
  for f in "$hostdir/$name-header-"[0-9]*.age; do
    [ -f "$f" ] && latest=$f
  done
  if [ -n "$latest" ]; then
    printf '%s\n' "$latest"
    return 0
  fi
  for f in "$hostdir/$name-header.age" "$stick/$LUKS_SUBDIR/$name-header.age" "$stick/$name-header.age"; do
    if [ -f "$f" ]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  return 1
}

# The parts of a LUKS2 dump that describe access to the volume (keyslots,
# tokens, digests), without the salts and digest bytes, which only add noise.
dump_layout() {
  cryptsetup luksDump "$1" | sed -n '/^Keyslots:/,$p' |
    grep -Ev '^[[:space:]]*(Salt|Digest):|^[[:space:]]+([0-9a-f]{2} )+[0-9a-f]{0,2}[[:space:]]*$' || true
}

say "stick: $stick"
echo

ok=0
stale=0
failed=0
missing=0
skipped=0
while IFS=$'\t' read -r -u 3 name dev; do
  [ -n "$name" ] || continue
  echo "== $name ($dev)"
  if ! backup=$(newest_backup "$name"); then
    if [ ! -b "$dev" ]; then
      # Nothing to test either way: a placeholder, or a drive not converted yet.
      warn "$name: $dev is not present and has no backup; skipped."
      skipped=$((skipped + 1))
      echo
      continue
    fi
    warn "$name: no backup on the stick (looked in $hostdir). Take one with: just luks-backup-usb"
    missing=$((missing + 1))
    echo
    continue
  fi
  say "$name: newest backup: $backup"

  plain="$WORK/$name-backup.img"
  live="$WORK/$name-live.img"
  if ! age_decrypt "$stick" "$backup" "$plain"; then
    warn "$name: could not decrypt $backup (wrong passphrase or identity?)."
    failed=$((failed + 1))
    echo
    continue
  fi
  if ! cryptsetup isLuks "$plain" || ! cryptsetup luksDump "$plain" >/dev/null; then
    warn "$name: the decrypted backup is not a readable LUKS header. Do not rely on it; take a new backup."
    failed=$((failed + 1))
    shred -u -- "$plain" 2>/dev/null || true
    echo
    continue
  fi
  backup_uuid=$(cryptsetup luksUUID "$plain")
  say "$name: backup is a valid LUKS header, UUID $backup_uuid"

  if [ ! -b "$dev" ]; then
    warn "$name: $dev is not present, so the backup could only be checked on its own."
    skipped=$((skipped + 1))
    shred -u -- "$plain" 2>/dev/null || true
    echo
    continue
  fi

  live_uuid=$(cryptsetup luksUUID "$dev" || true)
  if [ "$live_uuid" != "$backup_uuid" ]; then
    warn "$name: UUID mismatch: backup $backup_uuid, device ${live_uuid:-unreadable}. This backup belongs to another container; do not restore it here."
    failed=$((failed + 1))
    shred -u -- "$plain" 2>/dev/null || true
    echo
    continue
  fi

  result=ok
  if cryptsetup luksHeaderBackup --header-backup-file "$live" "$dev" && cmp -s -- "$plain" "$live"; then
    say "$name: identical to the live header."
  else
    result=stale
    warn "$name: the live header has changed since this backup (for example a TPM re-enrolment after a firmware update, or a keyslot or token change)."
    echo "   Keyslot/token differences (- backup, + live):"
    diff -u --label backup --label live <(dump_layout "$plain") <(dump_layout "$dev") | sed -n '3,$p' | sed 's/^/   /' || true
    echo "   The backup still restores the volume with the passphrases it holds, but take a new one: just luks-backup-usb"
  fi

  if [ "$test_pass" = 1 ]; then
    say "$name: enter a passphrase for this container to test it against the backup header:"
    if cryptsetup open --test-passphrase --disable-external-tokens --header "$plain" "$dev" </dev/tty; then
      say "$name: the passphrase opens a keyslot in the backup header."
    else
      warn "$name: the passphrase did not open the backup header."
      result=failed
    fi
  fi

  case "$result" in
    ok) ok=$((ok + 1)) ;;
    stale) stale=$((stale + 1)) ;;
    *) failed=$((failed + 1)) ;;
  esac
  shred -u -- "$plain" "$live" 2>/dev/null || true
  echo
done 3< <(each_device)

say "done: $ok current, $stale out of date, $missing missing, $failed failed, $skipped skipped (device or backup absent)."
if [ "$failed" -eq 0 ] && [ "$missing" -eq 0 ] && [ $((ok + stale)) -gt 0 ]; then
  mkdir -p -- "$LUKS_STATE_DIR"
  # umask 022 in a subshell: make_workdir set 077, and the reminder reads
  # this stamp as the user.
  (umask 022; date -u +%Y-%m-%dT%H:%M:%SZ >"$LUKS_STATE_DIR/last-verify")
fi
if [ "$failed" -gt 0 ] || [ "$missing" -gt 0 ]; then
  exit 1
fi
if [ "$stale" -gt 0 ]; then
  exit 2
fi
if [ "$ok" -eq 0 ]; then
  die "nothing could be compared with a live device."
fi
