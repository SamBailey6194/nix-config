# stresstest: CPU and GPU stress test with live monitors and a summary.
# Packaged by pkgs/stresstest.nix (writeShellApplication adds errexit,
# nounset and pipefail, and puts the pinned tools first on PATH). Usage and
# how to read the summary: docs/STRESS-TEST.md.

usage() {
  cat <<'EOF'
Usage: stresstest [--cpu | --gpu] [--duration D] [--no-tmux]

  (no mode)      CPU and GPU together: stress-ng on every CPU while glmark2
                 and vkmark loop on the GPU, for thermals and the PSU
  --cpu          CPU only: stress-ng --cpu 0 -t 10m
  --gpu          GPU only: glmark2, then vkmark
  --duration D   Length of the load instead of 10m (e.g. 20s, 5m, 1h). With
                 --gpu the benchmarks shorten each scene to fit roughly in D;
                 without it they run their full default suites.
  --no-tmux      Do not open the tmux monitor layout, even in a terminal
  -h, --help     Show this help

In a terminal the load runs in a tmux session beside s-tui (CPU load,
clocks, temperatures, power) and nvtop (GPU). A sampler records
temperatures and clocks throughout and a summary is printed at the end.
Exit status is non-zero if stress-ng reported failures or a GPU benchmark
crashed or could not start.
EOF
}

die() {
  echo "stresstest: $*" >&2
  exit 2
}

# ---------------------------------------------------------------------------
# Arguments. The internal --_run form is how the tmux pane re-enters this
# script: the outer process only arranges the panes and prints the summary.
# ---------------------------------------------------------------------------
mode=combined
duration=""
use_tmux=1
run_dir=""
while (($#)); do
  case "$1" in
    --cpu) [ "$mode" = gpu ] && die "--cpu and --gpu exclude each other; give neither to test both together"; mode=cpu ;;
    --gpu) [ "$mode" = cpu ] && die "--cpu and --gpu exclude each other; give neither to test both together"; mode=gpu ;;
    --duration)
      (($# >= 2)) || die "--duration needs a value"
      duration=$2
      shift
      ;;
    --duration=*) duration=${1#--duration=} ;;
    --no-tmux) use_tmux=0 ;;
    --_run)
      (($# >= 2)) || die "--_run needs a directory"
      run_dir=$2
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "unknown argument '$1' (see --help)" ;;
  esac
  shift
done

# stress-ng takes the duration string as given, so --cpu keeps exactly
# `stress-ng --cpu 0 -t 10m`; seconds are only needed for the GPU timings.
duration_secs=""
if [[ -n $duration ]]; then
  [[ $duration =~ ^([0-9]+)([smh]?)$ ]] || die "--duration must look like 20s, 5m or 1h"
  n=${BASH_REMATCH[1]}
  case "${BASH_REMATCH[2]}" in
    m) duration_secs=$((n * 60)) ;;
    h) duration_secs=$((n * 3600)) ;;
    *) duration_secs=$n ;;
  esac
  ((duration_secs >= 5)) || die "--duration must be at least 5s"
fi
cpu_duration=${duration:-10m}
if [[ $mode == combined && -z $duration_secs ]]; then
  duration_secs=600
fi

# ---------------------------------------------------------------------------
# Sampling helpers
# ---------------------------------------------------------------------------

# Hottest temperature among lm_sensors chips whose name matches $1. No
# sensors.conf is needed: libsensors reads the kernel's hwmon devices.
sensors_json() {
  # With no sensors at all (VMs, odd boards) `sensors -j` prints `{}` and
  # still exits 1, so a plain `|| echo '{}'` gave two documents, two lines
  # from every jq query and shifted samples.tsv columns. Merge whatever came
  # out into exactly one object.
  { sensors -j 2>/dev/null || true; } | jq -cs 'map(objects) | add // {}' 2>/dev/null || echo '{}'
}
hottest() {
  jq -r --arg re "$1" '
    [ to_entries[] | select(.key | test($re)) | .value
      | to_entries[] | select(.value | type == "object") | .value
      | to_entries[] | select(.key | test("^temp[0-9]+_input$")) | .value
      | select(. > -50) ]
    | if length == 0 then "-" else (max * 10 | round / 10 | tostring) end'
}
cpu_chips='^(coretemp|k10temp|zenpower)-'
gpu_chips='^(amdgpu|radeon|nouveau|i915|xe)-'

# Average, lowest and highest current CPU clock in MHz. VMs and some
# firmware have no cpufreq, so /proc/cpuinfo is the fallback.
cpu_clocks() {
  local files=(/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq)
  if [[ -r ${files[0]} ]]; then
    cat "${files[@]}" 2>/dev/null | awk '
      { v = $1 / 1000; s += v; n++; if (n == 1 || v < lo) lo = v; if (v > hi) hi = v }
      END { if (n) printf "%d\t%d\t%d\n", s / n, lo, hi; else print "-\t-\t-" }'
  else
    awk -F: '/^cpu MHz/ { v = $2 + 0; s += v; n++; if (n == 1 || v < lo) lo = v; if (v > hi) hi = v }
      END { if (n) printf "%d\t%d\t%d\n", s / n, lo, hi; else print "-\t-\t-" }' /proc/cpuinfo
  fi
}

# The nominal (base) clock in MHz, where the cpufreq driver exposes one;
# cpuinfo_max_freq is the boost ceiling, so it is no use as a floor.
base_mhz() {
  local f
  for f in /sys/devices/system/cpu/cpu0/cpufreq/base_frequency \
    /sys/devices/system/cpu/cpu0/cpufreq/amd_pstate_nominal_freq; do
    if [[ -r $f ]]; then
      echo $(($(cat "$f") / 1000))
      return
    fi
  done
  echo "-"
}

# Intel's thermal_throttle counters (world-readable); AMD has none.
throttle_count() {
  local files=(/sys/devices/system/cpu/cpu[0-9]*/thermal_throttle/*_throttle_count)
  if [[ -r ${files[0]} ]]; then
    cat "${files[@]}" 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'
  else
    echo "-"
  fi
}

# nvidia-smi comes from the host's driver, never from this package, so the
# script runs unchanged on Intel and AMD and on NVIDIA with nouveau. The
# throttle field was renamed to clocks_event_reasons in newer drivers.
nv_field=""
if command -v nvidia-smi >/dev/null 2>&1; then
  for f in clocks_event_reasons.active clocks_throttle_reasons.active; do
    if nvidia-smi --query-gpu="temperature.gpu,$f" --format=csv,noheader >/dev/null 2>&1; then
      nv_field=$f
      break
    fi
  done
fi
nv_sample() {
  if [[ -z $nv_field ]]; then
    printf -- '-\t-\t-\t-\n'
    return
  fi
  # Hottest card, highest clock and power, and every throttle reason seen.
  nvidia-smi --query-gpu="temperature.gpu,clocks.sm,power.draw,$nv_field" \
    --format=csv,noheader,nounits 2>/dev/null | awk -F', *' '
      BEGIN { tt = cc = pp = -1 }
      function num(x) { return (x ~ /^[0-9.]+$/) ? x + 0 : -1 }
      { t = num($1); c = num($2); p = num($3)
        if (t > tt) tt = t; if (c > cc) cc = c; if (p > pp) pp = p
        r = or(r, strtonum($4)); n++ }
      END { if (!n) { print "-\t-\t-\t-"; exit }
            printf "%s\t%s\t%s\t0x%x\n", (tt < 0 ? "-" : tt), (cc < 0 ? "-" : cc),
              (pp < 0 ? "-" : pp), r }'
}

sampler() {
  local out=$1 s
  while :; do
    s=$(sensors_json)
    printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" \
      "$(hottest "$cpu_chips" <<<"$s")" "$(hottest "$gpu_chips" <<<"$s")" \
      "$(cpu_clocks)" "$(nv_sample)" >>"$out"
    sleep 2
  done
}

# Kernel messages about thermal events since the start. Needs the journal
# (or dmesg) to be readable as this user; otherwise it is reported unchecked.
kernel_log_readable() {
  if command -v journalctl >/dev/null 2>&1 &&
    [[ -n $(journalctl -k -b -n 1 -q --no-pager 2>/dev/null) ]]; then
    echo journal
  elif dmesg >/dev/null 2>&1; then
    echo dmesg
  else
    echo none
  fi
}
thermal_re='throttl|temperature above threshold|critical temperature|thermal (shutdown|trip|event)'
thermal_benign='Interrupt Throttling Rate'
kernel_thermal_lines() {
  case "$1" in
    journal) journalctl -k -q --no-pager --since "@$2" 2>/dev/null ;;
    dmesg) dmesg 2>/dev/null ;;
  esac | grep -iE "$thermal_re" | grep -vE "$thermal_benign" || true
}

# ---------------------------------------------------------------------------
# GPU benchmarks
# ---------------------------------------------------------------------------

# Which window system to draw on: the running compositor if there is one,
# otherwise the console through DRM/KMS (the rescue USB case).
if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
  winsys=wayland
elif [[ -n ${DISPLAY:-} ]]; then
  winsys=x11
else
  winsys=console
fi

glmark2_candidates() {
  case $winsys in
    wayland) echo glmark2-wayland ;;
    x11) echo glmark2 ;;
    # glmark2-gbm renders without modesetting, so it still runs when another
    # process holds the display (over SSH while a desktop is up, say).
    console) printf '%s\n' glmark2-drm glmark2-gbm ;;
  esac
}

# One line per attempt. Mailbox (vkmark's default) is not offered by every
# driver, and VK_KHR_display only offers fifo; kms needs the right card,
# which is not always card0.
vkmark_candidates() {
  local pm card
  case $winsys in
    wayland | x11)
      local ws=wayland
      [[ $winsys == x11 ]] && ws=xcb
      for pm in mailbox immediate fifo; do echo "--winsys $ws -p $pm"; done
      ;;
    console)
      for card in /dev/dri/card*; do
        [[ -e $card ]] || continue
        for pm in mailbox immediate fifo; do
          echo "--winsys kms --winsys-options kms-drm-device=$card -p $pm"
        done
      done
      echo "--winsys display -p fifo"
      ;;
  esac
}

# Runs one benchmark, trying each window-system candidate until one starts,
# and appends "name<TAB>status<TAB>score<TAB>how" to $results. Status is ok,
# cut (stopped by the end of a combined run, not a fault), crashed or
# nostart. A run counts as started once it prints its first [scene] line.
run_bench() {
  local name=$1 scene_dur=$2 limit=$3 log=$4 results=$5
  local cand attempt rc score
  local -a cmd cands
  if [[ $name == glmark2 ]]; then
    mapfile -t cands < <(glmark2_candidates)
  else
    mapfile -t cands < <(vkmark_candidates)
  fi
  attempt=$(mktemp "$run_dir/attempt.XXXXXX")
  for cand in "${cands[@]}"; do
    if [[ $name == glmark2 ]]; then
      cmd=("$cand")
    else
      read -r -a cmd <<<"vkmark $cand"
    fi
    if [[ -n $scene_dur ]]; then
      cmd+=(-b ":duration=$scene_dur")
    fi
    if [[ -n $limit ]]; then
      cmd=(timeout --kill-after=10 "$limit" "${cmd[@]}")
    fi
    echo ">>> ${cmd[*]}" | tee -a "$log"
    rc=0
    "${cmd[@]}" 2>&1 | tee "$attempt" || rc=$?
    cat "$attempt" >>"$log"
    score=$(awk '/Score:/ { print $NF }' "$attempt" | tail -n 1)
    if ((rc == 0)) && [[ -n $score ]]; then
      printf '%s\tok\t%s\t%s\n' "$name" "$score" "$cand" >>"$results"
    elif [[ -n $limit ]] && ((rc == 124)); then
      printf '%s\tcut\t-\t%s\n' "$name" "$cand" >>"$results"
    elif grep -qE '^\[[a-z0-9-]+\] ' "$attempt"; then
      printf '%s\tcrashed\t-\t%s (exit %s)\n' "$name" "$cand" "$rc" >>"$results"
    else
      continue
    fi
    rm -f "$attempt"
    return 0
  done
  rm -f "$attempt"
  printf '%s\tnostart\t-\tno window system worked (%s); see %s\n' \
    "$name" "$winsys" "$log" >>"$results"
}

# Seconds per benchmark scene. The default suites are 33 glmark2 and 13
# vkmark scenes of 10s each (about 8 minutes). A --duration shortens the
# scenes so both suites fit in about 70% of it, which leaves room for
# start-up so a combined run still gets a score from each before the end.
scene_seconds() {
  if [[ -z $duration_secs ]]; then
    echo ""
  else
    awk -v d="$duration_secs" 'BEGIN { s = d * 0.7 / 46; if (s > 10) s = 10;
      if (s < 0.2) s = 0.2; printf "%.2f\n", s }'
  fi
}

# GPU load for the whole of a combined run: glmark2 then vkmark, repeated,
# each capped at the time left. Stops early if a benchmark fails, rather
# than restarting a broken one over and over.
gpu_loop() {
  local deadline=$1 scene_dur left b
  scene_dur=$(scene_seconds)
  while :; do
    for b in glmark2 vkmark; do
      left=$((deadline - $(date +%s)))
      ((left >= 5)) || return 0
      run_bench "$b" "$scene_dur" "$left" "$run_dir/$b.log" "$run_dir/gpu-results.tsv"
      if tail -n 1 "$run_dir/gpu-results.tsv" | grep -qE $'\t(crashed|nostart)\t'; then
        return 0
      fi
    done
  done
}

gpu_once() {
  local scene_dur b
  scene_dur=$(scene_seconds)
  for b in glmark2 vkmark; do
    run_bench "$b" "$scene_dur" "" "$run_dir/$b.log" "$run_dir/gpu-results.tsv"
  done
}

# ---------------------------------------------------------------------------
# The run itself: load, sampler, then the summary
# ---------------------------------------------------------------------------

# Stops a job and everything under it. A non-interactive shell starts its
# background jobs with SIGINT ignored, so Ctrl+C never reaches stress-ng or
# a benchmark by itself; and killing only the job's subshell would orphan
# the benchmark it was waiting on. The whole tree is listed first so a loop
# cannot start its next benchmark between the kills.
kill_tree() {
  local all=() queue=("$@") p
  while ((${#queue[@]})); do
    p=${queue[0]}
    queue=("${queue[@]:1}")
    all+=("$p")
    mapfile -t -O "${#queue[@]}" queue < <(pgrep -P "$p" || true)
  done
  ((${#all[@]})) && kill "${all[@]}" 2>/dev/null || true
}

run() {
  local start klog throttle0 interrupted=0 stress_rc="" pids=()
  mkdir -p "$run_dir"
  : >"$run_dir/samples.tsv"
  : >"$run_dir/gpu-results.tsv"
  start=$(date +%s)
  klog=$(kernel_log_readable)
  throttle0=$(throttle_count)
  local dmesg0=0
  if [[ $klog == dmesg ]]; then
    dmesg0=$(kernel_thermal_lines dmesg 0 | wc -l)
  fi

  echo "stresstest: mode $mode, $(
    case $mode in
      cpu) echo "stress-ng for $cpu_duration" ;;
      gpu) echo "glmark2 then vkmark (${duration:-full suites}) on $winsys" ;;
      combined) echo "stress-ng and GPU benchmarks together for ${duration:-10m} on $winsys" ;;
    esac
  )"
  echo "stresstest: logs in $run_dir"

  sampler "$run_dir/samples.tsv" &
  local sampler_pid=$!

  # Ctrl+C stops the load but still prints what was measured.
  trap 'interrupted=1; kill_tree "${pids[@]}"' INT TERM

  local stress_pid="" gpu_pid=""
  if [[ $mode != gpu ]]; then
    # In a subshell so that wait returns stress-ng's status, not tee's.
    (stress-ng --cpu 0 -t "$cpu_duration" --metrics-brief --tz 2>&1 |
      tee "$run_dir/stress-ng.log") &
    stress_pid=$!
    pids+=("$stress_pid")
  fi
  if [[ $mode == gpu ]]; then
    gpu_once &
    gpu_pid=$!
    pids+=("$gpu_pid")
  elif [[ $mode == combined ]]; then
    gpu_loop $((start + duration_secs)) &
    gpu_pid=$!
    pids+=("$gpu_pid")
  fi

  if [[ -n $stress_pid ]]; then
    stress_rc=0
    wait "$stress_pid" || stress_rc=$?
  fi
  if [[ -n $gpu_pid ]]; then
    wait "$gpu_pid" || true
  fi
  # A trapped signal interrupts wait; make sure the jobs really are gone.
  if ((interrupted)); then
    kill_tree "${pids[@]}"
    wait "${pids[@]}" 2>/dev/null || true
  fi
  trap - INT TERM
  kill_tree "$sampler_pid"
  wait "$sampler_pid" 2>/dev/null || true

  summarise "$start" "$klog" "$throttle0" "$dmesg0" "$stress_rc" "$interrupted" |
    tee "$run_dir/summary.txt"
  # The status is the summary's last line, read back by the outer process.
  tail -n 1 "$run_dir/summary.txt" | awk '{ print $NF }' | tr -d '()' >"$run_dir/status"
}

summarise() {
  local start=$1 klog=$2 throttle0=$3 dmesg0=$4 stress_rc=$5 interrupted=$6
  local samples=$run_dir/samples.tsv fail=() base
  base=$(base_mhz)

  echo
  echo "==================== stresstest summary ===================="
  echo "Mode:              $mode (${duration:-default length})$([[ $mode != cpu ]] && echo ", GPU drawing on $winsys")"

  # Peak temperatures over every sample; clocks only once the load has had
  # four seconds to ramp up, and only when the CPU was the thing loaded.
  awk -F'\t' -v start="$start" -v cpuload="$([[ $mode == gpu ]] && echo 0 || echo 1)" \
    -v base="$base" '
    function peak(cur, v) { return (v != "-" && (cur == "" || v + 0 > cur + 0)) ? v : cur }
    { ct = peak(ct, $2); gt = peak(gt, $3); nt = peak(nt, $7)
      if ($9 != "-" && ($9 + 0) > pw) pw = $9 + 0
      if (cpuload && $1 - start >= 4 && $4 != "-") {
        if (cmin == "" || $4 + 0 < cmin) cmin = $4 + 0
        if (cmax == "" || $4 + 0 > cmax) cmax = $4 + 0
        if ($6 + 0 > cpeak) cpeak = $6 + 0
      } }
    END {
      printf "CPU peak temp:     %s\n", (ct == "" ? "not available (no coretemp/k10temp/zenpower sensor)" : ct " C")
      g = ""
      if (nt != "") g = nt " C (nvidia-smi" (pw ? ", peak " pw " W" : "") ")"
      if (gt != "") g = (g == "" ? "" : g "; ") gt " C (hwmon, hottest GPU sensor)"
      printf "GPU peak temp:     %s\n", (g == "" ? "not available" : g)
      if (!cpuload) print "CPU clock:         not measured (CPU not under load in --gpu mode)"
      else if (cmin == "") print "CPU clock:         not available"
      else printf "CPU clock:         all-core average %d-%d MHz under load, fastest core %d MHz%s\n",
        cmin, cmax, cpeak, (base != "-" ? ", base " base " MHz" : "")
    }' "$samples"

  # CPU throttling: Intel's counters, clocks sagging below base, and the
  # kernel log. A dip below 90% of base all-core is not normal for a cooled
  # desktop or laptop under a steady load.
  local cpu_thr=() cmin
  if [[ $mode != gpu ]]; then
    local throttle1
    throttle1=$(throttle_count)
    if [[ $throttle0 != "-" && $throttle1 != "-" ]] && ((throttle1 > throttle0)); then
      cpu_thr+=("$((throttle1 - throttle0)) thermal_throttle events")
    fi
    cmin=$(awk -F'\t' -v start="$start" '$1 - start >= 4 && $4 != "-" {
      if (m == "" || $4 + 0 < m) m = $4 + 0 } END { print m }' "$samples")
    if [[ $base != "-" && -n $cmin ]] && ((cmin * 10 < base * 9)); then
      cpu_thr+=("all-core clock fell to $cmin MHz, below base $base MHz")
    fi
  fi
  local klines="" kcheck
  case $klog in
    journal) klines=$(kernel_thermal_lines journal "$start") ;;
    dmesg) klines=$(kernel_thermal_lines dmesg 0 | tail -n +"$((dmesg0 + 1))") ;;
  esac
  if [[ $klog == none ]]; then
    kcheck="kernel log not checked (not readable as $(id -un))"
  elif [[ -n $klines ]]; then
    kcheck="kernel log: $(wc -l <<<"$klines") thermal message(s), e.g. '$(head -n 1 <<<"$klines" | cut -c1-120)'"
    cpu_thr+=("see kernel log")
  else
    kcheck="kernel log clean"
  fi
  if [[ $mode == gpu ]]; then
    echo "CPU throttling:    not assessed in --gpu mode; $kcheck"
  elif ((${#cpu_thr[@]})); then
    echo "CPU throttling:    DETECTED: $(
      IFS=';'
      echo "${cpu_thr[*]}"
    ); $kcheck"
  else
    local checked="clocks vs base $base MHz"
    [[ $base == "-" ]] && checked="base clock unknown"
    [[ $throttle0 != "-" ]] && checked="thermal_throttle counters, $checked"
    echo "CPU throttling:    none detected ($checked; $kcheck)"
  fi

  # GPU throttling: only NVIDIA reports reasons. Hitting the power limit
  # (SwPowerCap) is how a GPU at full load is meant to behave; thermal and
  # hardware slowdowns are the ones to worry about.
  if [[ -n $nv_field && $mode != cpu ]]; then
    local reasons
    reasons=$(awk -F'\t' '$10 != "-" { r = or(r, strtonum($10)) } END { printf "%d", r }' "$samples")
    local thr=()
    ((reasons & 0x20)) && thr+=("software thermal slowdown")
    ((reasons & 0x40)) && thr+=("hardware thermal slowdown")
    ((reasons & 0x08)) && thr+=("hardware slowdown")
    ((reasons & 0x80)) && thr+=("power brake")
    local note=""
    ((reasons & 0x04)) && note=" (reached its power limit: normal at full load)"
    if ((${#thr[@]})); then
      echo "GPU throttling:    DETECTED: $(
        IFS=','
        echo "${thr[*]}"
      )$note"
    else
      echo "GPU throttling:    none reported by nvidia-smi$note"
    fi
  elif [[ $mode != cpu ]]; then
    echo "GPU throttling:    not reported by this driver (watch the clocks in nvtop)"
  fi

  # stress-ng's own verdict: its exit status, plus the failed: line.
  if [[ $mode != gpu ]]; then
    local log=$run_dir/stress-ng.log passed failed ops rate
    passed=$(awk '/ passed: / { print $(NF - 2) }' "$log" | tr -d ':' | tail -n 1)
    failed=$(awk '/ failed: / { print $NF }' "$log" | tail -n 1)
    read -r ops rate < <(awk '/metrc:.* cpu / { print $5, $9 }' "$log" | tail -n 1) || true
    local verdict=PASS
    if ((interrupted)); then
      verdict=INTERRUPTED
    elif [[ ${stress_rc:-1} != 0 || ${failed:-1} != 0 ]]; then
      verdict=FAIL
      fail+=("stress-ng exit ${stress_rc:-?}, ${failed:-?} failed")
    fi
    echo "stress-ng:         $verdict: ${passed:-?} cpu workers passed, ${failed:-?} failed, ${ops:-?} bogo ops (${rate:-?} bogo ops/s)"
  fi

  # Benchmark scores: every completed run, so a combined run that loops
  # shows whether the score sagged as things warmed up.
  if [[ $mode != cpu ]]; then
    local b scores bad
    for b in glmark2 vkmark; do
      scores=$(awk -F'\t' -v b="$b" '$1 == b && $2 == "ok" { printf "%s%s", (n++ ? ", " : ""), $3 }' \
        "$run_dir/gpu-results.tsv")
      bad=$(awk -F'\t' -v b="$b" '$1 == b && ($2 == "crashed" || $2 == "nostart") { print $2 ": " $4; exit }' \
        "$run_dir/gpu-results.tsv")
      local how
      how=$(awk -F'\t' -v b="$b" '$1 == b && $2 == "ok" { h = $4 } END { print h }' "$run_dir/gpu-results.tsv")
      if [[ -n $bad ]]; then
        fail+=("$b $bad")
        echo "$(printf '%-19s' "$b:")FAIL: $bad${scores:+ (earlier scores: $scores)}"
      elif [[ -n $scores ]]; then
        echo "$(printf '%-19s' "$b:")score $scores ($how)"
      elif ((interrupted)); then
        echo "$(printf '%-19s' "$b:")no score (interrupted)"
      else
        echo "$(printf '%-19s' "$b:")no complete run before the end (try a longer --duration)"
      fi
    done
  fi

  echo "Logs:              $run_dir"
  local status
  if ((interrupted)); then
    status="INTERRUPTED (130)"
  elif ((${#fail[@]})); then
    echo "Failures:          $(
      IFS=';'
      echo "${fail[*]}"
    )"
    status="FAIL (1)"
  else
    status="PASS (0)"
  fi
  echo "Result:            $status"
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
if [[ -n $run_dir ]]; then
  run
  exit "$(cat "$run_dir/status")"
fi

state_root=${XDG_STATE_HOME:-$HOME/.local/state}/stresstest
mkdir -p "$state_root" 2>/dev/null || state_root=$(mktemp -d)
run_dir=$state_root/$(date +%Y%m%d-%H%M%S)
mkdir -p "$run_dir"

self=$(readlink -f "$0")
args=()
[[ $mode != combined ]] && args+=("--$mode")
[[ -n $duration ]] && args+=(--duration "$duration")

# Without a terminal (a pipe, a VM test, `just` in CI) there is nowhere to
# draw the monitors, so the load runs in the foreground and the sampler's
# summary stands in for them.
if ((!use_tmux)) || [[ ! -t 0 || ! -t 1 || ${TERM:-dumb} == dumb ]]; then
  echo "stresstest: no tmux layout (not a terminal or --no-tmux); run s-tui and nvtop elsewhere to watch live"
  exec "$self" "${args[@]}" --_run "$run_dir"
fi

session=stresstest-$$
runner=$(printf '%q ' "$self" "${args[@]}" --_run "$run_dir")
# The runner pane ends the session once the summary is written, which
# returns control here. An already running tmux server would otherwise hand
# the panes its own, possibly stale, display variables.
env_args=()
for v in WAYLAND_DISPLAY DISPLAY XDG_RUNTIME_DIR; do
  [[ -n ${!v:-} ]] && env_args+=(-e "$v=${!v}")
done
# Panes are addressed by id: base-index and pane-base-index vary by config.
pane=$(tmux new-session -d -P -F '#{pane_id}' -s "$session" "${env_args[@]}" \
  "$runner; tmux kill-session -t $session")
tmux split-window -d -t "$pane" -h -l '50%' 's-tui; exec sleep infinity'
if [[ $mode != cpu ]]; then
  tmux split-window -d -t "$pane" -v -l '50%' \
    'nvtop || echo "nvtop: no supported GPU found"; exec sleep infinity'
fi
# Nested inside another tmux this still works; tmux only refuses by default.
env -u TMUX tmux attach-session -t "$session" || true

# Detaching leaves the test running; wait for it so the exit status is real.
if tmux has-session -t "$session" 2>/dev/null; then
  echo "stresstest: still running in tmux session $session (tmux attach -t $session); waiting for it to finish"
  while tmux has-session -t "$session" 2>/dev/null; do sleep 2; done
fi
if [[ -r $run_dir/summary.txt ]]; then
  cat "$run_dir/summary.txt"
  exit "$(cat "$run_dir/status" 2>/dev/null || echo 1)"
fi
echo "stresstest: no summary was written (session closed early?); logs in $run_dir" >&2
exit 1
