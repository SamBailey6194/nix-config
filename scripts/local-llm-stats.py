#!/usr/bin/env python3
"""Measure local llama.cpp use: token sessions through llama-swap and llama-bench runs.

  local-llm-stats session start [NAME] | report [SESSION] | stop | list | compare A B
  local-llm-stats bench MODEL [--force] [--as-served] [LLAMA-BENCH FLAGS...]
  local-llm-stats bench --list | --compare [MODEL] [-n N]

Sessions read llama-swap's activity log (GET /api/metrics/activity), which
holds one row per proxied request with the token counts and speeds
llama-server reported. Benchmarks run llama-bench from the same CUDA build
llama-swap serves with, on the GGUF llama-swap downloaded.
"""
import argparse
from datetime import datetime, timezone
import getpass
import json
import math
import os
from pathlib import Path
import re
import shlex
import shutil
import statistics
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

CONTROL = Path('/etc/local-llm/control.json')
SUDO = '/run/wrappers/bin/sudo'
# llama-swap rejects limits of 1000 and above (parseActivityLimit).
PAGE_LIMIT = 500
# A runaway pagination loop must not hang the report.
MAX_PAGES = 10000
# What a stopped or restarting llama-swap raises: connection refused or reset
# and timeouts are OSError (URLError is one), a half-written body ValueError.
UNREACHABLE = (urllib.error.URLError, OSError, ValueError)


def state_dir():
    base = os.environ.get('XDG_STATE_HOME') or str(Path.home() / '.local' / 'state')
    return Path(base) / 'local-llm'


def load_control():
    try:
        return json.loads(CONTROL.read_text())
    except FileNotFoundError:
        raise SystemExit(f'{CONTROL} is missing: local models are configured on devtower-intel from the dev stage up.')


def http_json(url, timeout=5):
    with urllib.request.urlopen(url, timeout=timeout) as response:
        return json.loads(response.read().decode())


def iso(epoch):
    return datetime.fromtimestamp(epoch, timezone.utc).isoformat().replace('+00:00', 'Z')


def local_time(epoch):
    return datetime.fromtimestamp(epoch).strftime('%Y-%m-%d %H:%M:%S')


def parse_timestamp(value):
    """Activity timestamps are Go time.Time values: RFC 3339, whole seconds."""
    if isinstance(value, (int, float)):
        return float(value)
    return datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()


def slug(text):
    return re.sub(r'[^A-Za-z0-9._-]+', '-', text).strip('-') or 'session'


# ---------------------------------------------------------------- activity

def fetch_activity(base_url, start_epoch=None, opener=None):
    """Every activity row from start_epoch onwards, oldest first.

    llama-swap compares ?start= with whole-second timestamps, so the window is
    widened to the start of that second here and trimmed exactly by
    in_window(). Rows are paged by id ascending, which keeps rows written while
    paging at the end rather than shifting earlier pages.
    """
    opener = opener or http_json
    rows = []
    page = 1
    while page <= MAX_PAGES:
        query = {'page': page, 'limit': PAGE_LIMIT, 'sort': 'id', 'order': 'asc'}
        if start_epoch is not None:
            query['start'] = iso(math.floor(start_epoch))
        body = opener(f'{base_url}/api/metrics/activity?{urllib.parse.urlencode(query)}')
        data = body.get('data') or []
        rows.extend(data)
        if not data or page >= int(body.get('total_pages') or 0):
            break
        page += 1
    return rows


def latest_activity_id(base_url, opener=None):
    opener = opener or http_json
    body = opener(f'{base_url}/api/metrics/activity?{urllib.parse.urlencode({"page": 1, "limit": 1, "sort": "id", "order": "desc"})}')
    data = body.get('data') or []
    return int(data[0]['id']) if data else 0


def in_window(row, marker):
    """Whether a row belongs to the session described by marker.

    Timestamps only have one-second resolution, so a row stamped in the same
    second as the start (or stop) is decided by its id against the newest id
    seen at that moment. Rows from a later second always count, which keeps
    the window right when llama-swap restarted mid-session and, with its
    default in-memory store, began numbering from 1 again.
    """
    ts = math.floor(parse_timestamp(row['timestamp']))
    row_id = int(row.get('id') or 0)
    start_second = math.floor(marker['start'])
    if ts < start_second or (ts == start_second and row_id <= marker.get('start_id', 0)):
        return False
    end = marker.get('end')
    if end is not None:
        end_second = math.floor(end)
        if ts > end_second or (ts == end_second and row_id > marker.get('end_id', row_id)):
            return False
    return True


def reported(value):
    """llama-swap writes -1 for a count the upstream server did not report."""
    return value is not None and value >= 0


def measured(value):
    """Whether a speed is a real measurement.

    Unlike counts, a speed is never legitimately 0: llama-swap leaves the Go
    zero value in rows it could not parse (non-200 responses, 499 client
    disconnects, empty or undecodable bodies, no usage block) and -1 where the
    server gave counts but no timings. Its own statistics drop speeds <= 0
    (store/sqlite speedValues), so a failed request must not drag the mean or
    median towards zero here either.
    """
    return value is not None and value > 0


def failed(row):
    """A request that produced no usable result.

    An HTTP error (4xx/5xx, 499 for a client that hung up), a row with no
    status at all, or a 200 whose body held no usage: llama-swap then records
    input and output as 0 (Go zero values), which no completed request
    reports.
    """
    status = row.get('resp_status_code') or 0
    tokens = row.get('tokens') or {}
    no_usage = (tokens.get('input_tokens') or 0) <= 0 and (tokens.get('output_tokens') or 0) <= 0
    return status == 0 or status >= 400 or no_usage


def mean(values):
    return statistics.fmean(values) if values else None


def median(values):
    return statistics.median(values) if values else None


def _group(rows):
    tokens = [row.get('tokens') or {} for row in rows]

    def count(key):
        return sum(t.get(key, 0) for t in tokens if reported(t.get(key)))

    prompt = [t['prompt_per_second'] for t in tokens if measured(t.get('prompt_per_second'))]
    generation = [t['tokens_per_second'] for t in tokens if measured(t.get('tokens_per_second'))]
    # Failed rows stay in the token sums on purpose. llama-swap 280 parses no
    # usage for them, so their counts are 0 placeholders that add nothing
    # (and -1 is skipped by reported()); if a later llama-swap records usage
    # for a failed request, those tokens were really processed and belong in
    # the totals.
    input_tokens, output_tokens = count('input_tokens'), count('output_tokens')
    return {
        'requests': len(rows),
        'errors': sum(1 for row in rows if failed(row)),
        # input includes the cached share, and output includes reasoning
        # (llama-swap's TokenMetrics), so total is input + output only.
        'input': input_tokens,
        'cached': count('cache_tokens'),
        'output': output_tokens,
        'reasoning': count('reasoning_tokens'),
        'total': input_tokens + output_tokens,
        'prompt_tps_mean': mean(prompt),
        'prompt_tps_median': median(prompt),
        'gen_tps_mean': mean(generation),
        'gen_tps_median': median(generation),
        'duration_ms': sum(max(row.get('duration_ms') or 0, 0) for row in rows),
    }


def summarise(rows):
    models = {}
    for row in rows:
        models.setdefault(row.get('model') or '(unknown)', []).append(row)
    return {
        'models': {name: _group(group) for name, group in sorted(models.items())},
        'total': _group(rows),
    }


def fmt_rate(value):
    return 'n/a' if value is None else f'{value:.1f}'


def fmt_duration(ms):
    seconds = ms / 1000
    if seconds < 60:
        return f'{seconds:.1f}s'
    minutes, seconds = divmod(int(round(seconds)), 60)
    hours, minutes = divmod(minutes, 60)
    return f'{hours}h{minutes:02d}m{seconds:02d}s' if hours else f'{minutes}m{seconds:02d}s'


def table(headers, rows):
    widths = [max(len(str(cell)) for cell in column) for column in zip(headers, *rows)]
    lines = []
    for index, row in enumerate([headers, *rows]):
        cells = [str(cell).ljust(width) if position == 0 else str(cell).rjust(width)
                 for position, (cell, width) in enumerate(zip(row, widths))]
        lines.append('  '.join(cells).rstrip())
        if index == 0:
            lines.append('  '.join('-' * width for width in widths))
    return '\n'.join(lines)


SESSION_HEADERS = ['model', 'requests', 'errors', 'input', 'cached', 'output', 'reasoning', 'total',
                   'prefill t/s mean', 'median', 'decode t/s mean', 'median', 'duration']


def session_row(name, group):
    return [name, group['requests'], group['errors'], group['input'], group['cached'], group['output'],
            group['reasoning'], group['total'], fmt_rate(group['prompt_tps_mean']),
            fmt_rate(group['prompt_tps_median']), fmt_rate(group['gen_tps_mean']),
            fmt_rate(group['gen_tps_median']), fmt_duration(group['duration_ms'])]


def render_session(marker, summary):
    end = marker.get('end')
    span = f'{local_time(marker["start"])} -> {local_time(end) if end else "now (open)"}'
    lines = [f'Session {marker["id"]} ({marker["name"]}): {span}']
    if marker.get('closed_offline'):
        lines.append('Closed while llama-swap was not answering: only rows saved by earlier reports are counted.')
    if not summary['total']['requests']:
        lines.append('No requests reached llama-swap in this window.')
        return '\n'.join(lines) + '\n'
    rows = [session_row(name, group) for name, group in summary['models'].items()]
    rows.append(session_row('TOTAL', summary['total']))
    lines += ['', table(SESSION_HEADERS, rows), '',
              'input includes cached; output includes reasoning; total = input + output.',
              'errors = HTTP 4xx/5xx, client disconnects (499) or no usage reported; their speeds are left out.',
              'prefill t/s covers uncached prompt tokens only; n/a = no request reported it.']
    return '\n'.join(lines) + '\n'


# ---------------------------------------------------------------- sessions

class Sessions:
    def __init__(self, root=None):
        self.root = (root or state_dir()) / 'sessions'
        self.active = self.root / 'active.json'

    def save(self, marker, rows=None, summary=None):
        self.root.mkdir(parents=True, exist_ok=True)
        document = dict(marker)
        if summary is not None:
            document['summary'] = summary
            document['rows'] = rows
        path = self.root / f'{marker["id"]}.json'
        path.write_text(json.dumps(document, indent=2) + '\n')
        if summary is not None:
            (self.root / f'{marker["id"]}.txt').write_text(render_session(marker, summary))
        return path

    def load(self, session_id):
        return json.loads((self.root / f'{session_id}.json').read_text())

    def all(self):
        if not self.root.is_dir():
            return []
        found = [json.loads(path.read_text()) for path in self.root.glob('*.json') if path.name != 'active.json']
        return sorted(found, key=lambda item: item['start'])

    def current(self):
        if not self.active.exists():
            return None
        return self.load(json.loads(self.active.read_text())['id'])

    def resolve(self, reference):
        """An exact id, else a unique id prefix, else the newest session with that name."""
        sessions = self.all()
        for item in sessions:
            if item['id'] == reference:
                return item
        prefixed = [item for item in sessions if item['id'].startswith(reference)]
        if len(prefixed) == 1:
            return prefixed[0]
        named = [item for item in sessions if item['name'] == reference]
        if named:
            return named[-1]
        raise SystemExit(f'No session matches {reference!r}; see: just llm-session list')


def session_start(store, base_url, name, now=None, opener=None):
    opener = opener or http_json
    if store.current():
        raise SystemExit(f'Session {store.current()["id"]} is still open: run just llm-session stop first.')
    now = time.time() if now is None else now
    try:
        start_id = latest_activity_id(base_url, opener)
    except UNREACHABLE:
        # Stopped llama-swap: nothing can be logged until it starts again, and
        # then with fresh ids, so the timestamp alone bounds the window.
        start_id = 0
    marker = {'id': f'{datetime.fromtimestamp(now).strftime("%Y%m%d-%H%M%S")}-{slug(name)}',
              'name': name, 'start': now, 'start_id': start_id, 'end': None, 'url': base_url}
    store.save(marker)
    store.root.mkdir(parents=True, exist_ok=True)
    store.active.write_text(json.dumps({'id': marker['id']}) + '\n')
    return marker


def merge_rows(saved, fetched):
    """Rows from earlier reports plus new ones, each request once.

    llama-swap's activity log is in memory: a restart (just llama-start,
    llama-stop) empties it and numbers rows from 1 again, and it keeps only
    the newest metricsMaxInMemory rows. Rows saved by an earlier report are
    kept, keyed by id and timestamp so a renumbered row is not mistaken for
    an old one.
    """
    merged = {}
    for row in [*saved, *fetched]:
        merged[(row.get('id'), row.get('timestamp'))] = row
    return sorted(merged.values(), key=lambda row: (parse_timestamp(row['timestamp']), row.get('id') or 0))


def session_collect(store, marker, opener=None):
    """Saved rows plus llama-swap's new ones; also whether llama-swap answered.

    A stopped llama-swap (just llama-stop) is not an error: its in-memory log
    is gone anyway, so the rows saved by earlier reports are all there is.
    """
    opener = opener or http_json
    try:
        fetched = [row for row in fetch_activity(marker['url'], marker['start'], opener) if in_window(row, marker)]
        reachable = True
    except UNREACHABLE:
        fetched, reachable = [], False
    rows = merge_rows(marker.get('rows') or [], fetched)
    summary = summarise(rows)
    store.save(marker, rows, summary)
    return rows, summary, reachable


def session_stop(store, opener=None, now=None):
    opener = opener or http_json
    marker = store.current()
    if not marker:
        raise SystemExit('No session is open: just llm-session start [NAME]')
    marker['end'] = time.time() if now is None else now
    summary, reachable = None, False
    try:
        marker['end_id'] = latest_activity_id(marker['url'], opener)
    except UNREACHABLE:
        pass
    else:
        _, summary, reachable = session_collect(store, marker, opener)
    if summary is None or not reachable:
        # Close from the saved rows. end_id 0 is never consulted again: a
        # closed session's report is built from what is saved here. The flag
        # keeps the reason in the saved record and its .txt report.
        marker['end_id'] = 0
        marker['closed_offline'] = True
        rows = marker.get('rows') or []
        summary = summarise(rows)
        store.save(marker, rows, summary)
    store.active.unlink()
    return marker, summary, reachable


def session_compare(a, b):
    sa, sb = a.get('summary'), b.get('summary')
    if sa is None or sb is None:
        raise SystemExit('Both sessions need a saved report: run just llm-session report (or stop) first.')
    headers = ['model', 'metric', a['id'], b['id']]
    metrics = [('requests', 'requests', str), ('input', 'input', str), ('cached', 'cached', str),
               ('output', 'output', str), ('reasoning', 'reasoning', str), ('total', 'total', str),
               ('prefill t/s median', 'prompt_tps_median', fmt_rate),
               ('decode t/s median', 'gen_tps_median', fmt_rate),
               ('duration', 'duration_ms', fmt_duration)]
    rows = []
    names = sorted(set(sa['models']) | set(sb['models']))
    for name, ga, gb in [*[(n, sa['models'].get(n), sb['models'].get(n)) for n in names],
                         ('TOTAL', sa['total'], sb['total'])]:
        for label, key, fmt in metrics:
            rows.append([name, label, fmt(ga[key]) if ga else '-', fmt(gb[key]) if gb else '-'])
            name = ''
    return table(headers, rows)


def cmd_session(args):
    store = Sessions()
    action = args.action
    if action == 'list':
        sessions = store.all()
        if not sessions:
            print('No sessions yet: just llm-session start [NAME]')
            return
        rows = []
        for item in sessions:
            total = (item.get('summary') or {}).get('total') or {}
            rows.append([item['id'], item['name'], local_time(item['start']),
                         local_time(item['end']) if item.get('end') else 'open',
                         total.get('requests', '-'), total.get('total', '-')])
        print(table(['session', 'name', 'start', 'end', 'requests', 'tokens'], rows))
        return
    if action == 'compare':
        if len(args.rest) != 2:
            raise SystemExit('Usage: just llm-session compare A B')
        print(session_compare(store.resolve(args.rest[0]), store.resolve(args.rest[1])))
        return
    base_url = load_control()['url']
    if action == 'start':
        marker = session_start(store, base_url, ' '.join(args.rest) or 'session')
        print(f'Session {marker["id"]} started at {local_time(marker["start"])}.')
        print('Use OpenCode (or anything on the llama-swap endpoint), then: just llm-session report | stop')
        return
    reachable = True
    if action == 'stop':
        marker, summary, reachable = session_stop(store)
    else:
        marker = store.resolve(args.rest[0]) if args.rest else store.current()
        if marker is None:
            raise SystemExit('No session is open: name one (just llm-session list) or start one.')
        if marker.get('end') is not None and 'summary' in marker:
            # Closed: the saved rows are the record (an in-memory llama-swap
            # store loses them on restart).
            summary = marker['summary']
        else:
            _, summary, reachable = session_collect(store, marker)
    if not reachable:
        print(f'llama-swap is not answering at {marker["url"]} (stopped? see just llama-status); '
              'this report uses only the rows saved by earlier reports.', file=sys.stderr)
    print(render_session(marker, summary), end='')
    print(f'\nSaved: {store.root / marker["id"]}.json and .txt')


# ---------------------------------------------------------------- bench

# llama-server flags in the served command and their llama-bench equivalents.
# A flag that is a switch on the server takes a 0/1 value in llama-bench.
SERVED_FLAGS = {
    '--threads': '-t', '-t': '-t',
    '--batch-size': '-b', '-b': '-b',
    '--ubatch-size': '-ub', '-ub': '-ub',
    '--flash-attn': '-fa', '-fa': '-fa',
    '--cache-type-k': '-ctk', '-ctk': '-ctk',
    '--cache-type-v': '-ctv', '-ctv': '-ctv',
    '--fit-target': '-fitt', '-fitt': '-fitt',
    '--fit-ctx': '-fitc', '-fitc': '-fitc',
    '--n-gpu-layers': '-ngl', '-ngl': '-ngl', '--gpu-layers': '-ngl',
    '--n-cpu-moe': '-ncmoe', '-ncmoe': '-ncmoe',
    '--override-tensor': '-ot', '-ot': '-ot',
    '--split-mode': '-sm', '-sm': '-sm',
    '--tensor-split': '-ts', '-ts': '-ts',
    '--lazy-mode': '-lzm', '-lzm': '-lzm',
    '--load-mode': '-lm', '-lm': '-lm',
}
# Switch -> (llama-bench flag, value). A catalogue entry can undo a module-wide
# switch (--kv-offload after --no-kv-offload); the last one wins, as in
# llama-server.
SERVED_SWITCHES = {
    '--no-kv-offload': ('-nkvo', '1'), '-nkvo': ('-nkvo', '1'),
    '--kv-offload': ('-nkvo', '0'), '-kvo': ('-nkvo', '0'),
}
# Placement flags: llama-bench's fitting (-fitt) replaces -ngl/-ot, so it is
# only added by default when none of these is given. -fitc is deliberately not
# one: it only sets the context to fit for, and on its own would drop the
# 2 GiB -fitt margin the desktop needs.
PLACEMENT = {'-ngl', '--n-gpu-layers', '-ncmoe', '--n-cpu-moe', '-ot', '--override-tensor',
             '-fitt', '--fit-target', '-ts', '--tensor-split'}
# Flags this tool owns: it parses JSON and picks the model itself.
OWNED = {'-o', '--output', '-oe', '--output-err', '-m', '--model', '-hf', '-hfr', '--hf-repo',
         '-hff', '--hf-file', '-hft', '--hf-token'}


def served_flags(cmd):
    """Translate the catalogue's llama-server command into llama-bench flags."""
    words = shlex.split(cmd)
    # The catalogue starts llama-server through `local-llm-fetch run KEY --`.
    start = words.index('--') + 1 if '--' in words else 0
    words = words[start:]
    # One value per llama-bench flag, last one winning as in llama-server:
    # llama-bench would treat a repeated flag as a sweep over both values.
    chosen, skipped = {}, []
    index = 1
    while index < len(words):
        word = words[index]
        key, _, inline = word.partition('=')
        if key in SERVED_SWITCHES:
            bench_flag, value = SERVED_SWITCHES[key]
            chosen[bench_flag] = value
        elif key in SERVED_FLAGS:
            value = inline if inline else words[index + 1]
            if not inline:
                index += 1
            chosen[SERVED_FLAGS[key]] = value
        elif word.startswith('-'):
            following = words[index + 1] if index + 1 < len(words) else ''
            has_value = not inline and following and not following.startswith('-')
            if key not in ('--host', '--port', '--alias', '--hf-repo', '--hf-file', '--ctx-size',
                           '--jinja', '--parallel', '--fit', '--offline', '--no-mmproj',
                           '--chat-template-file'):
                skipped.append(word + (' ' + following if has_value else ''))
            if has_value:
                index += 1
        index += 1
    flags = [part for flag, value in chosen.items() for part in (flag, value)]
    return flags, skipped


def bench_command(user_flags, served=None):
    """llama-bench arguments (without the model) for this run."""
    for flag in user_flags:
        if flag.split('=', 1)[0] in OWNED:
            raise SystemExit(f'{flag} is set by llm-bench (model from the catalogue, JSON output).')
    given = {flag for flag in user_flags if flag.startswith('-')}
    flags = list(served or [])
    flags += user_flags
    if not given & {'-p', '--n-prompt'}:
        flags = ['-p', '512'] + flags
    if not given & {'-n', '--n-gen'}:
        flags = ['-n', '128'] + flags
    if not given & {'-r', '--repetitions'}:
        flags = ['-r', '3'] + flags
    if not (set(flags) & PLACEMENT):
        # Same headroom llama-server's --fit leaves for the desktop's VRAM;
        # without it llama-bench offloads every layer and a model larger than
        # the 11 GB card fails to load.
        flags += ['-fitt', '2048']
    return flags + ['-o', 'json']


def loaded_models(base_url, opener=None):
    """Models llama-swap has loaded or is loading; None when it is not running."""
    opener = opener or http_json
    try:
        body = opener(f'{base_url}/running', timeout=3)
    except (urllib.error.URLError, OSError, ValueError):
        return None
    return [entry['model'] for entry in body.get('running') or []
            if entry.get('state') not in ('stopped', 'shutdown')]


class Sampler(threading.Thread):
    """GPU (nvidia-smi) and CPU (coretemp, cpufreq) readings once a second."""
    GPU_FIELDS = ['temperature.gpu', 'clocks.sm', 'power.draw', 'memory.used', 'utilization.gpu']

    def __init__(self, interval=1.0):
        super().__init__(daemon=True)
        self.interval = interval
        self.samples = []
        self.stopping = threading.Event()
        self.cpu_temp = self._find_cpu_temp()

    @staticmethod
    def _find_cpu_temp():
        for hwmon in Path('/sys/class/hwmon').glob('hwmon*'):
            try:
                if (hwmon / 'name').read_text().strip() in ('coretemp', 'k10temp', 'zenpower'):
                    return hwmon / 'temp1_input'
            except OSError:
                continue
        return None

    def _gpu(self):
        try:
            out = subprocess.run(['nvidia-smi', f'--query-gpu={",".join(self.GPU_FIELDS)}',
                                  '--format=csv,noheader,nounits'],
                                 capture_output=True, text=True, timeout=5, check=True).stdout
        except (OSError, subprocess.SubprocessError):
            return {}
        values = {}
        for key, raw in zip(self.GPU_FIELDS, out.splitlines()[0].split(',') if out else []):
            try:
                values[key] = float(raw.strip())
            except ValueError:
                pass
        return values

    def _cpu(self):
        values = {}
        if self.cpu_temp:
            try:
                values['cpu.temp'] = int(self.cpu_temp.read_text()) / 1000
            except (OSError, ValueError):
                pass
        freqs = []
        for path in Path('/sys/devices/system/cpu').glob('cpu[0-9]*/cpufreq/scaling_cur_freq'):
            try:
                freqs.append(int(path.read_text()) / 1000)
            except (OSError, ValueError):
                pass
        if freqs:
            values['cpu.mhz'] = statistics.fmean(freqs)
        return values

    def run(self):
        while not self.stopping.is_set():
            self.samples.append({'t': time.time(), **self._gpu(), **self._cpu()})
            self.stopping.wait(self.interval)

    def stop(self):
        self.stopping.set()
        self.join(timeout=10)


def sensor_summary(samples):
    def series(key):
        return [sample[key] for sample in samples if key in sample]

    def peak(key):
        values = series(key)
        return max(values) if values else None

    def avg(key):
        return mean(series(key))

    return {
        'samples': len(samples),
        'gpu_temp_peak': peak('temperature.gpu'),
        'gpu_sm_clock_mean': avg('clocks.sm'),
        'gpu_power_mean': avg('power.draw'),
        'gpu_power_peak': peak('power.draw'),
        'gpu_mem_used_peak': peak('memory.used'),
        'gpu_util_mean': avg('utilization.gpu'),
        'cpu_temp_peak': peak('cpu.temp'),
        'cpu_mhz_mean': avg('cpu.mhz'),
    }


def test_name(result):
    prompt, gen, depth = result.get('n_prompt', 0), result.get('n_gen', 0), result.get('n_depth', 0)
    name = f'pp{prompt}' if prompt and not gen else f'tg{gen}' if gen and not prompt else f'pp{prompt}+tg{gen}'
    return name + (f' @ d{depth}' if depth else '')


# Always shown: the placement, attention, cache, batch and thread settings
# tuned most often. nkvo (KV cache in host RAM) is among them because it is
# the module default and the biggest single factor on this machine.
BASE_COLUMNS = [
    ('ngl', lambda r: r.get('n_gpu_layers')),
    ('ncmoe', lambda r: r.get('n_cpu_moe')),
    ('fa', lambda r: r.get('flash_attn')),
    ('nkvo', lambda r: int(bool(r.get('no_kv_offload')))),
    ('ctk/ctv', lambda r: f'{r.get("type_k")}/{r.get("type_v")}'),
    ('b/ub', lambda r: f'{r.get("n_batch")}/{r.get("n_ubatch")}'),
    ('t', lambda r: r.get('n_threads')),
]
BASE_KEYS = {'n_gpu_layers', 'n_cpu_moe', 'flash_attn', 'no_kv_offload', 'type_k', 'type_v',
             'n_batch', 'n_ubatch', 'n_threads'}
# Any other llama-bench parameter gets a column when it varies within a run
# (a swept flag); these are its usual flag names. Unknown varying fields are
# shown under their JSON name.
SWEPT_LABELS = {
    'fit_target': 'fitt', 'fit_min_ctx': 'fitc', 'split_mode': 'sm', 'tensor_split': 'ts',
    'tensor_buft_overrides': 'ot', 'main_gpu': 'mg', 'devices': 'dev', 'cpu_mask': 'C',
    'cpu_strict': 'cpu-strict', 'poll': 'poll', 'no_op_offload': 'nopo', 'no_host': 'no-host',
    'repack': 'rp', 'load_mode': 'lm', 'lazy_mode': 'lzm', 'embeddings': 'embd',
}
# Results, identity and the test shape (already in the test name): never columns.
NOT_PARAMETERS = {'avg_ns', 'avg_ts', 'stddev_ns', 'stddev_ts', 'samples_ns', 'samples_ts', 'test_time',
                  'n_prompt', 'n_gen', 'n_depth', 'build_commit', 'build_number', 'cpu_info', 'gpu_info',
                  'backends', 'model_filename', 'model_type', 'model_size', 'model_n_params'}


def swept_columns(results):
    """(label, getter) for each parameter outside BASE_COLUMNS that differs between results."""
    keys = sorted({key for result in results for key in result} - BASE_KEYS - NOT_PARAMETERS)
    columns = []
    for key in keys:
        if len({json.dumps(result.get(key), sort_keys=True) for result in results}) > 1:
            columns.append((SWEPT_LABELS.get(key, key), lambda r, key=key: r.get(key)))
    return columns


def render_bench(run):
    lines = [f'{run["model"]}  ({run.get("model_file", "")})',
             f'llama.cpp {run.get("build", "unknown build")}   flags: {shlex.join(run["flags"])}', '']
    results = run['results']
    columns = BASE_COLUMNS + swept_columns(results)
    rows = [[test_name(result)] + [getter(result) for _, getter in columns]
            + [f'{result.get("avg_ts", 0):.2f} ± {result.get("stddev_ts", 0):.2f}'] for result in results]
    lines.append(table(['test'] + [label for label, _ in columns] + ['tokens/s'], rows)
                 if rows else 'No results (llama-bench failed; see its output above).')
    sensors = run.get('sensors') or {}

    def show(key, unit, digits=0):
        value = sensors.get(key)
        return 'n/a' if value is None else f'{value:.{digits}f}{unit}'

    lines += ['', f'GPU: peak {show("gpu_temp_peak", " °C")}, mean SM clock {show("gpu_sm_clock_mean", " MHz")}, '
                  f'mean power {show("gpu_power_mean", " W", 1)} (peak {show("gpu_power_peak", " W", 1)}), '
                  f'peak VRAM {show("gpu_mem_used_peak", " MiB")}',
              f'CPU: peak {show("cpu_temp_peak", " °C")}, mean clock {show("cpu_mhz_mean", " MHz")}']
    return '\n'.join(lines) + '\n'


def bench_dir():
    return state_dir() / 'bench'


def all_runs():
    root = bench_dir()
    if not root.is_dir():
        return []
    return [json.loads(path.read_text()) for path in sorted(root.glob('*.json'))]


def of_kind(results, kind):
    return [r for r in results
            if (kind == 'pp' and r.get('n_prompt') and not r.get('n_gen'))
            or (kind == 'tg' and r.get('n_gen') and not r.get('n_prompt'))]


def pick(results, kind, depth=None):
    """Best tokens/s of the prompt-only (pp) or generation-only (tg) tests, at one depth if given.

    A sweep's mean mixes good and bad settings, so the best is what a run
    can offer; `just llm-bench` on its own shows every combination.
    """
    values = [r['avg_ts'] for r in of_kind(results, kind)
              if depth is None or (r.get('n_depth') or 0) == depth]
    return fmt_rate(max(values) if values else None)


def runs_table(runs):
    rows = []
    for run in runs:
        results = run['results']
        depth = max((r.get('n_depth') or 0 for r in results), default=0)
        rows.append([run['timestamp'], run['model'], pick(results, 'pp', 0), pick(results, 'tg', 0),
                     f'd{depth}' if depth else '-',
                     pick(results, 'pp', depth) if depth else '-', pick(results, 'tg', depth) if depth else '-',
                     'n/a' if (run.get('sensors') or {}).get('gpu_temp_peak') is None
                     else f'{run["sensors"]["gpu_temp_peak"]:.0f}',
                     shlex.join(run['user_flags']) or '(defaults)'])
    return table(['run', 'model', 'best pp', 'best tg', 'deepest', 'pp there', 'tg there', 'GPU °C', 'flags'], rows)


def cmd_bench(argv):
    parser = argparse.ArgumentParser(
        prog='just llm-bench',
        description='Benchmark a catalogue model with llama-bench (CUDA build llama-swap uses). '
                    'Defaults: -p 512 -n 128 -r 3, and -fitt 2048 unless a placement flag '
                    '(-ngl, -ncmoe, -ot, -fitt, -ts) is given. Any other llama-bench flag passes through.',
        epilog='Examples: just llm-bench gpt-oss-20b -fa on,off | just llm-bench qwen3.6-35b-a3b -ngl 99 -ncmoe 20,24 '
               '| just llm-bench --compare qwen3.6-35b-a3b',
        # llama-bench's own flags pass through, so none may be read as an
        # abbreviation of this tool's options (--l for --list, say).
        allow_abbrev=False)
    parser.add_argument('model', nargs='?', help='catalogue key (just llama-models) or a .gguf path')
    parser.add_argument('--force', action='store_true', help='run even if llama-swap has a model loaded')
    parser.add_argument('--as-served', action='store_true',
                        help="start from the catalogue's llama-server flags (threads, batch, flash attention, "
                             "KV cache type and placement, fit)")
    parser.add_argument('--list', action='store_true', help='list past runs')
    parser.add_argument('--compare', action='store_true', help='recent runs for MODEL (or every model)')
    parser.add_argument('-N', '--last', type=int, default=10, help='how many runs --list/--compare show')
    parser.add_argument('--dry-run', action='store_true', help='print the command without running it')
    args, user_flags = parser.parse_known_args(argv)

    if args.list or args.compare:
        runs = all_runs()
        if args.compare and args.model:
            runs = [run for run in runs if run['model'] == args.model]
        runs = runs[-args.last:]
        print(runs_table(runs) if runs else 'No benchmark runs saved yet.')
        return
    if not args.model:
        parser.error('MODEL is required (see just llama-models)')

    control = load_control()
    catalog = control['catalog']
    entry = catalog.get(args.model) or next(
        (value for value in catalog.values() if args.model in value.get('aliases', [])), None)
    if entry is None and not args.model.endswith('.gguf'):
        raise SystemExit(f'Unknown model {args.model!r}: see just llama-models, or pass a .gguf path.')

    served, skipped = [], []
    if args.as_served:
        if entry is None:
            raise SystemExit('--as-served needs a catalogue model.')
        key = next(k for k, v in catalog.items() if v is entry)
        served, skipped = served_flags(control['settings']['models'][key]['cmd'])
    flags = bench_command(user_flags, served)

    if entry is not None:
        # llama-bench resolves the repo and file in llama-swap's cache itself,
        # exactly as llama-server does; --offline guarantees no download.
        model_args = ['-hf', entry['repo'], '-hff', entry['file'], '--offline']
        model_file = entry['file']
    else:
        model_args = ['-m', str(Path(args.model).resolve())]
        model_file = Path(args.model).name
    # control.json names the module's own build; before the first rebuild
    # that adds it, the system profile's copy is the same package.
    binary = control.get('llamaBench') or shutil.which('llama-bench') or 'llama-bench'
    # Catalogue models only run from their pinned, hash-named blobs.
    pin_check = []
    if entry is not None and control.get('fetchBinary'):
        key = next(k for k, v in catalog.items() if v is entry)
        pin_check = [control['fetchBinary'], 'run', key, '--']
    unit = f'llm-bench-{datetime.now().strftime("%Y%m%d-%H%M%S")}'
    # A transient system service in compute.slice, under llama-swap's own
    # memory limits, as the calling user with the model cache's group (the
    # cache is not world-readable); the slice keeps a benchmark from starving the
    # desktop exactly as inference cannot. ProtectSystem=strict and
    # PrivateNetwork make it read-only and offline. ProtectHome=read-only,
    # not yes: a .gguf path given on the command line may live under /home.
    command = [SUDO, 'systemd-run', '--quiet', '--pipe', '--wait', '--collect', f'--unit={unit}',
               '--slice=compute.slice', '--service-type=exec',
               f'--property=MemoryHigh={control.get("memoryHigh", "18G")}',
               f'--property=MemoryMax={control.get("memoryMax", "20G")}',
               '--property=MemorySwapMax=0', '--property=OOMPolicy=kill',
               '--property=CPUWeight=25', '--property=IOWeight=25',
               '--property=ProtectSystem=strict', '--property=ProtectHome=read-only',
               '--property=PrivateTmp=yes', '--property=PrivateNetwork=yes',
               '--property=NoNewPrivileges=yes',
               # Never root: the calling user, reading the model cache through
               # its group (the cache's owner is the only one who can change it).
               f'--uid={getpass.getuser()}',
               f'--property=SupplementaryGroups={control.get("modelGroup", "llm-models")}',
               f'--setenv=LLAMA_CACHE={control.get("llamaCache", "/var/cache/llama-swap/huggingface/hub")}',
               '--', *pin_check, binary, *model_args, *flags]
    if skipped:
        print(f'Not mirrored from the served command: {", ".join(skipped)}', file=sys.stderr)
    if args.dry_run:
        print(shlex.join(command))
        return

    loaded = loaded_models(control['url'])
    if loaded and not args.force:
        raise SystemExit(f'llama-swap has {", ".join(loaded)} loaded, which holds VRAM on the 11 GB card and would '
                         'skew or break the benchmark.\nFree it with: just llama-stop  (later: just llama-auto)\n'
                         'or pass --force to run anyway.')
    if loaded is None:
        print('llama-swap is not answering; assuming no model is loaded.', file=sys.stderr)

    # Ask for the password first, so the sensor window covers the benchmark
    # rather than a sudo prompt.
    subprocess.run([SUDO, '-v'], check=True)
    print(f'Running: {shlex.join(command[command.index("--") + 1:])}', file=sys.stderr)
    sampler = Sampler()
    sampler.start()
    started = time.time()
    try:
        process = subprocess.run(command, stdout=subprocess.PIPE, text=True)
    except KeyboardInterrupt:
        subprocess.run([SUDO, 'systemctl', 'stop', f'{unit}.service'], check=False)
        raise SystemExit('Interrupted; benchmark stopped.')
    finally:
        sampler.stop()
    try:
        results = json.loads(process.stdout) if process.stdout.strip() else []
    except json.JSONDecodeError:
        print(process.stdout, file=sys.stderr)
        results = []
    build = (f'build {results[0].get("build_number")} ({results[0].get("build_commit")})'
             if results else None)
    run = {
        'timestamp': datetime.fromtimestamp(started).strftime('%Y%m%d-%H%M%S'),
        'model': args.model, 'model_file': model_file, 'build': build,
        'binary': binary, 'user_flags': user_flags, 'served_flags': served, 'flags': flags,
        'exit_code': process.returncode, 'duration_s': round(time.time() - started, 1),
        'results': results, 'sensors': sensor_summary(sampler.samples), 'sensor_samples': sampler.samples,
    }
    bench_dir().mkdir(parents=True, exist_ok=True)
    path = bench_dir() / f'{run["timestamp"]}-{slug(args.model)}.json'
    path.write_text(json.dumps(run, indent=2) + '\n')
    text = render_bench(run)
    path.with_suffix('.txt').write_text(text)
    print(text, end='')
    print(f'\nSaved: {path} (and .txt)')
    if process.returncode:
        raise SystemExit(process.returncode)


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if argv[:1] == ['bench']:
        return cmd_bench(argv[1:])
    parser = argparse.ArgumentParser(prog='local-llm-stats', description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    session = sub.add_parser('session', help='token use and speed per model between start and stop')
    session.add_argument('action', choices=['start', 'report', 'stop', 'list', 'compare'])
    session.add_argument('rest', nargs='*', help='start: NAME; report: SESSION; compare: A B')
    sub.add_parser('bench', help='llama-bench a catalogue model (bench --help for its options)')
    args = parser.parse_args(argv)
    return cmd_session(args)


if __name__ == '__main__':
    main()
