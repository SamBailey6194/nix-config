#!/usr/bin/env python3
"""Internet speed test with one or more tools, and a comparison of the results.

Tools run one after another, never together, so they do not share the line.
With no tool flag all three run. Pick any combination:

  speedtest                  all three, compared
  speedtest --go             one tool (quickest, least data)
  speedtest --go --cf        two tools, compared

Speeds are decimal megabits per second (Mbps). A test can use over a
gigabyte per tool on a fast line, and each provider sees your public IP.

Exit status: 0 every tool gave a result, 1 a tool failed or was incomplete,
2 wrong usage, 130 interrupted.
"""
import argparse
import json
import statistics
import subprocess
import sys

TIMEOUT = 180  # seconds per tool; cfspeedtest stops itself at 120
SPREAD_WARNING = 20  # per cent between the fastest and slowest tool


def positive(value):
    """A measured number, or None for the 0 / -1 / null that means not measured."""
    return value if isinstance(value, (int, float)) and value > 0 else None


def parse_go(data):
    # speedtest-go: bytes per second, nanoseconds.
    server = data['servers'][0]
    down, up, ping = (positive(server.get(k)) for k in ('dl_speed', 'ul_speed', 'latency'))
    return {'server': f"{server['sponsor']}, {server['name']}",
            'ping_ms': ping and ping / 1e6,
            'download_mbps': down and down * 8 / 1e6,
            'upload_mbps': up and up * 8 / 1e6,
            'warning': None}


def parse_cf(data):
    # cfspeedtest: Mbit/s per payload size. Small payloads never reach full
    # speed, so the headline is the median of the largest size that worked.
    def speed(kind):
        done = [m for m in data['speed_measurements']
                if m['test_type'] == kind and m.get('successes') and positive(m.get('median'))]
        return max(done, key=lambda m: m['payload_size'])['median'] if done else None

    # Median, not the tool's average: one slow reply out of 25 doubles that.
    latency = data.get('latency_measurement') or {}
    samples = latency.get('latency_measurements') or []
    colo = (data.get('metadata') or {}).get('colo')
    status = data.get('status', 'complete')
    return {'server': f'Cloudflare {colo}' if colo else 'Cloudflare',
            'ping_ms': statistics.median(samples) if samples else None,
            'download_mbps': speed('Download'),
            'upload_mbps': speed('Upload'),
            'warning': None if status == 'complete' else
            f"run was {status} ({data.get('stop_reason') or 'some samples failed'})"}


def parse_libre(data):
    # librespeed-cli: Mbps and milliseconds.
    result = data[0]
    return {'server': result['server']['name'],
            'ping_ms': positive(result.get('ping')),
            'download_mbps': positive(result.get('download')),
            'upload_mbps': positive(result.get('upload')),
            'warning': None}


# No --no-icmp for librespeed-cli, although its help suggests it on Linux: it saves
# about 10 seconds, but the HTTP ping sometimes picked a server in another country.
TOOLS = {
    'go': {'name': 'speedtest-go', 'parse': parse_go,
           'command': ['speedtest-go', '--json', '--mask-isp'],
           'download': ['--no-upload'], 'upload': ['--no-download']},
    'cf': {'name': 'cfspeedtest', 'parse': parse_cf,
           'command': ['cfspeedtest', '--output-format', 'json'],
           'download': ['--download-only'], 'upload': ['--upload-only']},
    'libre': {'name': 'librespeed-cli', 'parse': parse_libre,
              'command': ['librespeed-cli', '--json'],
              'download': ['--no-upload'], 'upload': ['--no-download']},
}


def measure(key, only=None, run=subprocess.run):
    """Run one tool. Always returns a result; 'error' is set when it failed."""
    tool = TOOLS[key]
    result = {'tool': tool['name'], 'server': None, 'ping_ms': None, 'download_mbps': None,
              'upload_mbps': None, 'warning': None, 'error': None}
    try:
        done = run(tool['command'] + (tool[only] if only else []), stdin=subprocess.DEVNULL,
                   capture_output=True, text=True, errors='replace', timeout=TIMEOUT)
    except FileNotFoundError:
        return dict(result, error='not installed')
    except subprocess.TimeoutExpired:
        return dict(result, error=f'no result after {TIMEOUT} seconds')
    try:
        # A partial cfspeedtest run exits non-zero but still has usable JSON.
        result.update(tool['parse'](json.loads(done.stdout)))
    except (ValueError, KeyError, IndexError, TypeError, AttributeError):
        lines = (done.stderr.strip() or done.stdout.strip()).splitlines()
        reason = lines[-1][:200] if lines else 'no usable output'
        return dict(result, error=f'{reason} (exit status {done.returncode})')
    # Drop whatever a tool reports for a direction that was not asked for.
    if only:
        result['upload_mbps' if only == 'download' else 'download_mbps'] = None
    wanted = [f'{d}_mbps' for d in ([only] if only else ['download', 'upload'])]
    missing = [field.split('_')[0] for field in wanted if result[field] is None]
    if len(missing) == len(wanted):
        # cfspeedtest prints valid JSON even when offline; the cause is on stderr.
        cause = done.stderr.strip().splitlines()[:1]
        result['error'] = ': '.join(['no speed measured', *(line[:200] for line in cause)])
    elif missing:
        result['warning'] = result['warning'] or f'no {missing[0]} speed measured'
    if done.returncode and not result['error'] and not result['warning']:
        result['warning'] = f'exit status {done.returncode}'
    return result


def summarise(results):
    """Median, fastest and spread per direction, over the tools that measured it."""
    summary = {}
    for field in ('download_mbps', 'upload_mbps'):
        values = [r[field] for r in results if r[field] is not None]
        if len(values) > 1:
            summary[field] = {'median': statistics.median(values), 'fastest': max(values),
                              'slowest': min(values),
                              'spread_percent': (max(values) - min(values)) / max(values) * 100}
    return summary


def table(rows):
    widths = [max(len(row[i]) for row in rows) for i in range(len(rows[0]))]
    # Text columns left, number columns right.
    return '\n'.join('  '.join(cell.ljust(w) if i < 2 else cell.rjust(w)
                               for i, (cell, w) in enumerate(zip(row, widths))).rstrip()
                     for row in rows)


def report(results):
    summary = summarise(results)

    def speed(result, field):
        value = result[field]
        if value is None:
            return '-'
        if field not in summary:
            return f'{value:.1f}'
        if value == summary[field]['fastest']:
            return f'{value:.1f} (best)'
        gap = round((1 - value / summary[field]['fastest']) * 100)
        return f"{value:.1f} ({f'-{gap}%' if gap else '-<1%'})"

    good = [r for r in results if not r['error']]
    lines = []
    if good:
        rows = [['tool', 'server', 'ping ms', 'download Mbps', 'upload Mbps']]
        rows += [[r['tool'], r['server'], '-' if r['ping_ms'] is None else f"{r['ping_ms']:.1f}",
                  speed(r, 'download_mbps'), speed(r, 'upload_mbps')] for r in good]
        if summary:
            rows.append(['median', '', '', *(f"{summary[f]['median']:.1f}" if f in summary else '-'
                                             for f in ('download_mbps', 'upload_mbps'))])
        lines.append(table(rows))
    for field, stats in summary.items():
        if stats['spread_percent'] > SPREAD_WARNING:
            lines.append(f"\n{field.split('_')[0].capitalize()} results differ by "
                         f"{stats['spread_percent']:.0f}%: the slower tool's server or route is "
                         'probably the limit, or something else used the line. Run it again.')
    lines += [f"\n{r['tool']}: {r['warning']}" for r in good if r['warning']]
    lines += [f"\n{r['tool']} failed: {r['error']}" for r in results if r['error']]
    return '\n'.join(lines)


def main(argv=None, run=subprocess.run):
    parser = argparse.ArgumentParser(prog='speedtest', description=__doc__, allow_abbrev=False,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    tools = parser.add_argument_group('tools (combine freely; default: all)')
    for flags, key, text in ((('--go', '--speedtest-go'), 'go', 'speedtest-go: Speedtest.net servers'),
                             (('--cf', '--cloudflare'), 'cf', 'cfspeedtest: Cloudflare'),
                             (('--libre', '--librespeed'), 'libre', 'librespeed-cli: LibreSpeed servers')):
        tools.add_argument(*flags, dest='tools', action='append_const', const=key, help=text)
    tools.add_argument('--all', action='store_true', help='all three')
    direction = parser.add_mutually_exclusive_group()
    direction.add_argument('--download-only', dest='only', action='store_const', const='download')
    direction.add_argument('--upload-only', dest='only', action='store_const', const='upload')
    parser.add_argument('--json', action='store_true', help='print results and comparison as JSON')
    args = parser.parse_args(argv)

    chosen = [key for key in TOOLS if args.all or not args.tools or key in args.tools]
    results, interrupted = [], False
    try:
        for number, key in enumerate(chosen, 1):
            print(f"[{number}/{len(chosen)}] {TOOLS[key]['name']} (about a minute, longer on a slow line)...",
                  file=sys.stderr, flush=True)
            results.append(measure(key, args.only, run))
    except KeyboardInterrupt:
        interrupted = True
        print('\nInterrupted.', file=sys.stderr)
    if args.json:
        print(json.dumps({'results': results, 'comparison': summarise(results)}, indent=2))
    elif results:
        print('\n' + report(results).lstrip('\n'))
    if interrupted:
        return 130
    return 1 if any(r['error'] or r['warning'] for r in results) else 0


if __name__ == '__main__':
    sys.exit(main())
