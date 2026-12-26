# aide-integrity: AIDE file integrity checks on NixOS (modules/security/aide.nix).
#
# The Nix wrapper exports AIDE_MANAGED_CONF, AIDE_PROTECTED_CONF,
# AIDE_STATE_DIR, AIDE_NOTIFY_DESKTOP and AIDE_NOTIFY_WALL before this text,
# and writeShellApplication adds errexit, nounset and pipefail.
#
# Two databases, because a NixOS rebuild legitimately rewrites part of what is
# watched and nothing else:
#   managed    /etc (minus the protected files), /usr, /bin, the ESP and the
#              Home Manager symlinks in each home. A new system generation
#              re-baselines this one automatically (the report of what was
#              accepted goes to the journal).
#   protected  SSH host keys, authorized keys, machine-id, sudoers,
#              /etc/nixos and the real files in each home (shell rc files,
#              autostart entries, user systemd units, ~/.ssh). Never accepted
#              automatically: only `aide-integrity accept` changes it.
#
# Commands:
#   check [--no-notify]   initialise missing databases, accept a new
#                         generation into managed, then check both
#   rebuild               wait for a running switch to finish, then accept a
#                         new generation into managed (the path unit's job)
#   accept [managed|protected|all]
#                         take the current state as the new baseline
#   init                  rebuild both baselines from scratch
#   status                last result and the summary of each report
#   report                the full reports of the last check
#   config-check          parse both configs (aide --config-check)

state="$AIDE_STATE_DIR"
scopes=(managed protected)

die() {
  echo "aide-integrity: $*" >&2
  exit 1
}

conf_for() {
  case "$1" in
    managed) echo "$AIDE_MANAGED_CONF" ;;
    protected) echo "$AIDE_PROTECTED_CONF" ;;
    *) die "unknown scope '$1' (managed, protected or all)" ;;
  esac
}

db_for() { echo "$state/$1.db.gz"; }
newdb_for() { echo "$state/$1.db.new.gz"; }

need_root() {
  [ "$(id -u)" -eq 0 ] || die "needs root (the databases and most watched files are root-only): sudo aide-integrity $*"
}

# One run at a time: the daily check, the post-rebuild job and a manual
# accept would otherwise race on the same database files.
take_lock() {
  mkdir -p "$state"
  chmod 0700 "$state"
  exec 9>"$state/lock"
  flock -w 3600 9 || die "another aide-integrity run still holds $state/lock"
}

# The system generation: the running system and the profile the bootloader
# will boot next. Either changing means a rebuild (switch, boot or a
# rollback) rewrote the managed paths.
generation() {
  printf '%s %s\n' \
    "$(readlink -f /run/current-system 2>/dev/null || echo none)" \
    "$(readlink -f /nix/var/nix/profiles/system 2>/dev/null || echo none)"
}

# Checking while switch-to-configuration is still rewriting /etc, the ESP
# and the home symlinks would report half-applied state, so wait for it
# (at most 45 minutes; a hung switch must not hang this forever).
wait_for_switch() {
  local waited=0
  while pgrep -f 'bin/switch-to-configuration' >/dev/null 2>&1 \
    || pgrep -f 'nixos-rebuild' >/dev/null 2>&1; do
    if [ "$waited" -ge 2700 ]; then
      echo "A system switch is still running after 45 minutes; carrying on."
      return 0
    fi
    sleep 10
    waited=$((waited + 10))
  done
}

# Runs aide with the scope's config; prints its report and returns its exit
# status without tripping errexit (1-7 only mean differences were found).
run_aide() {
  local scope="$1"
  shift
  local rc=0
  aide --config="$(conf_for "$scope")" --no-progress --no-color "$@" || rc=$?
  return "$rc"
}

init_scope() {
  local scope="$1" rc=0
  echo "Creating the $scope baseline."
  # A database left half-written by an interrupted run is never reused.
  rm -f "$(newdb_for "$scope")"
  run_aide "$scope" --init >"$state/last-$scope.report" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    cat "$state/last-$scope.report"
    die "aide --init ($scope) failed with exit status $rc"
  fi
  mv -f "$(newdb_for "$scope")" "$(db_for "$scope")"
  chmod 0600 "$(db_for "$scope")"
}

# aide --update: reports the differences and writes the current state as the
# new database. Exit statuses 0-7 are success (with or without differences).
update_scope() {
  local scope="$1" why="$2" rc=0
  rm -f "$(newdb_for "$scope")"
  run_aide "$scope" --update >"$state/accept-$scope.report" 2>&1 || rc=$?
  if [ "$rc" -gt 7 ]; then
    cat "$state/accept-$scope.report"
    die "aide --update ($scope) failed with exit status $rc"
  fi
  mv -f "$(newdb_for "$scope")" "$(db_for "$scope")"
  chmod 0600 "$(db_for "$scope")"
  # What was accepted stays in the journal (and accept-SCOPE.report) for
  # later review.
  echo "Accepted the current state into the $scope baseline ($why). Differences accepted:"
  cat "$state/accept-$scope.report"
}

ensure_baselines() {
  local scope
  for scope in "${scopes[@]}"; do
    if [ ! -s "$(db_for "$scope")" ]; then
      init_scope "$scope"
      # A fresh managed baseline already matches this generation.
      if [ "$scope" = managed ]; then
        generation >"$state/generation"
      fi
    fi
  done
}

accept_new_generation() {
  local current recorded
  current="$(generation)"
  recorded="$(cat "$state/generation" 2>/dev/null || true)"
  if [ "$current" != "$recorded" ]; then
    update_scope managed "new system generation: $current"
    echo "$current" >"$state/generation"
  fi
}

# Count of added/removed/changed entries from an AIDE plain-text report.
count_entries() {
  local kind="$1" file="$2"
  awk -v k="$kind" '$1 == k && $2 == "entries:" { print $3; found = 1; exit } END { if (!found) print 0 }' "$file"
}

alert() {
  local title="$1" body="$2"
  echo "$title: $body"
  if [ "${AIDE_NOTIFY_DESKTOP:-0}" = 1 ] && [ "${notify:-1}" = 1 ]; then
    # systembus-notify (enabled by the module) forwards this system-bus
    # signal to each graphical session's notification daemon, the same
    # route smartd's disk alerts take (modules/storage/disk-health.nix).
    dbus-send --system / net.nuetzlich.SystemNotifications.Notify \
      "string:$title" "string:$body" 2>/dev/null || true
  fi
  if [ "${AIDE_NOTIFY_WALL:-0}" = 1 ] && [ "${notify:-1}" = 1 ]; then
    echo "$title: $body" | wall 2>/dev/null || true
  fi
}

cmd_check() {
  notify=1
  if [ "${1:-}" = "--no-notify" ]; then notify=0; fi
  need_root check
  wait_for_switch
  take_lock
  ensure_baselines
  accept_new_generation

  local scope rc found=0 failed=0 summary="" added removed changed
  for scope in "${scopes[@]}"; do
    rc=0
    run_aide "$scope" --check >"$state/last-$scope.report" 2>&1 || rc=$?
    cat "$state/last-$scope.report"
    if [ "$rc" -ge 1 ] && [ "$rc" -le 7 ]; then
      found=1
      added="$(count_entries Added "$state/last-$scope.report")"
      removed="$(count_entries Removed "$state/last-$scope.report")"
      changed="$(count_entries Changed "$state/last-$scope.report")"
      summary="$summary $scope: $added added, $removed removed, $changed changed;"
    elif [ "$rc" -gt 7 ]; then
      failed=1
      summary="$summary $scope: aide failed (exit status $rc);"
    fi
  done
  chmod 0600 "$state"/*.report 2>/dev/null || true

  local host result
  host="$(uname -n)"
  if [ "$failed" -eq 1 ]; then
    result="error:${summary}"
  elif [ "$found" -eq 1 ]; then
    result="changes:${summary}"
  else
    result="clean"
  fi
  printf '%s %s\n' "$(date --iso-8601=seconds)" "$result" >"$state/status"

  if [ "$found" -eq 1 ]; then
    alert "File integrity: changes on $host" \
      "${summary# } Review with 'just aide-status'; if expected, 'just aide-accept'."
  fi
  if [ "$failed" -eq 1 ]; then
    alert "File integrity: check failed on $host" "${summary# } See 'journalctl -u aide-check'."
    exit 1
  fi
}

cmd_rebuild() {
  need_root rebuild
  # The profile link changes a moment before switch-to-configuration starts.
  sleep 20
  wait_for_switch
  take_lock
  # Without baselines there is nothing to accept; the next check creates them.
  local scope
  for scope in "${scopes[@]}"; do
    [ -s "$(db_for "$scope")" ] || {
      echo "No $scope baseline yet; the next check creates it."
      return 0
    }
  done
  accept_new_generation
}

cmd_accept() {
  local which="${1:-all}" scope
  need_root accept
  take_lock
  case "$which" in
    all) set -- "${scopes[@]}" ;;
    managed | protected) set -- "$which" ;;
    *) die "accept takes managed, protected or all" ;;
  esac
  for scope in "$@"; do
    if [ -s "$(db_for "$scope")" ]; then
      update_scope "$scope" "accepted by ${SUDO_USER:-root}"
    else
      init_scope "$scope"
    fi
  done
  if [ "$which" != protected ]; then
    generation >"$state/generation"
  fi
  printf '%s accepted:%s\n' "$(date --iso-8601=seconds)" "$which" >"$state/status"
}

cmd_init() {
  need_root init
  take_lock
  local scope
  for scope in "${scopes[@]}"; do
    init_scope "$scope"
  done
  generation >"$state/generation"
  printf '%s initialised\n' "$(date --iso-8601=seconds)" >"$state/status"
}

cmd_status() {
  need_root status
  if [ -f "$state/status" ]; then
    echo "Last result: $(cat "$state/status")"
  else
    echo "No check has run yet."
  fi
  echo "Baseline generation: $(cat "$state/generation" 2>/dev/null || echo none)"
  echo "Current generation:  $(generation)"
  local scope
  for scope in "${scopes[@]}"; do
    echo
    echo "== $scope =="
    if [ -f "$state/last-$scope.report" ]; then
      grep -m1 '^AIDE' "$state/last-$scope.report" || true
      sed -n '/^Summary:/,/^$/p' "$state/last-$scope.report"
      # One line per added, removed or changed entry (file type plus the
      # 16-character change summary), without the detailed attribute dump.
      grep -E '^[a-z!?].{16}: /' "$state/last-$scope.report" || true
    else
      echo "(no report yet)"
    fi
  done
  echo
  systemctl list-timers aide-check.timer --no-pager 2>/dev/null || true
}

cmd_report() {
  need_root report
  local scope
  for scope in "${scopes[@]}"; do
    echo "== $scope =="
    cat "$state/last-$scope.report" 2>/dev/null || echo "(no report yet)"
  done
}

cmd_config_check() {
  local scope rc=0
  for scope in "${scopes[@]}"; do
    echo "Checking the $scope config: $(conf_for "$scope")"
    run_aide "$scope" --config-check || rc=$?
  done
  return "$rc"
}

usage() {
  cat <<'USAGE'
Usage: aide-integrity [command]
  check [--no-notify]   initialise missing baselines, accept a new system
                        generation into the managed baseline, check both
  rebuild               wait for a running switch, then accept a new
                        generation into the managed baseline
  accept [managed|protected|all]
                        take the current state as the new baseline
  init                  recreate both baselines from scratch
  status                last result and the entries each check reported
  report                full reports of the last check
  config-check          parse both configs (aide --config-check)
USAGE
}

case "${1:-check}" in
  check) shift || true; cmd_check "$@" ;;
  rebuild) cmd_rebuild ;;
  accept) shift; cmd_accept "$@" ;;
  init) cmd_init ;;
  status) cmd_status ;;
  report) cmd_report ;;
  config-check) cmd_config_check ;;
  -h | --help | help) usage ;;
  *) die "unknown command '$1' (check, rebuild, accept, init, status, report, config-check)" ;;
esac
