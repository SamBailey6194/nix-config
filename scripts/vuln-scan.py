#!/usr/bin/env python3
"""Scheduled CVE scans of the running NixOS system, with reports and a diff.

Run by the vuln-scan-vulnix and vuln-scan-grype services
(modules/security/vuln-scan.nix, docs/SECURITY-HARDENING.md). Two scanners:

  vulnix  the same scan as `just audit-cves`: the runtime closure of
          /run/current-system against NVD, with config/vulnix/whitelist.toml.
          Knows Nix package names and hides CVEs fixed by a patch named after
          them, so its list is the one to act on.
  grype   sbomnix writes a CycloneDX SBOM of the same closure and grype scans
          it. grype only has CPE matching for Nix packages and cannot see Nix
          patches, so most of its entries are false positives or already
          patched; it is a second opinion that catches products vulnix
          misnames, and only new High/Critical entries are worth an alert.

Each run writes <state>/<scanner>/<YYYY-MM-DD_HHMMSS>.txt (readable report)
and .json (normalised findings, used for the next run's diff), keeps the last
N of each, and compares the findings with the previous run. New findings go
to the journal at warning priority and, if --notify, to the desktop through
systembus-notify (the same path smartd uses for disk alerts). The first run
is a baseline: it is logged, not notified.

Exit status of `run`: 0 scan done (findings or not) or skipped because the
machine is offline; 1 the scan itself failed. Findings never fail the unit:
a weekly red unit for known, accepted CVEs would hide a real failure.

`report` (vuln-scan-report is a wrapper for it) prints the latest reports and
needs no root: reports are world-readable, like the store paths they list.
"""
import argparse
import datetime as dt
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

SCANNERS = ('vulnix', 'grype')
DEFAULT_STATE = Path('/var/lib/vuln-scan')
DEFAULT_CACHE = Path('/var/cache/vuln-scan')
SYSTEM = '/run/current-system'
STAMP = '%Y-%m-%d_%H%M%S'
# Where each scanner fetches its data. Any HTTP answer (even 403 or 404)
# proves the network is up; only a connection failure means offline.
PROBE_URLS = {
    'vulnix': 'https://nvd.nist.gov/feeds/json/cve/2.0/',
    'grype': 'https://grype.anchore.io/databases/v6/latest.json',
}
SEVERITIES = ['Critical', 'High', 'Medium', 'Low', 'Negligible', 'Unknown']
# Most entries shown in one desktop notification; the report has the rest.
NOTIFY_LIMIT = 8

# journald reads these prefixes (SyslogLevelPrefix=yes, the default).
WARNING, NOTICE, INFO, ERROR = '<4>', '<5>', '<6>', '<3>'


def log(prefix, message):
    print(f'{prefix}{message}', flush=True)


def severity_from_cvss(score):
    """CVSS v3 base score to the NVD qualitative rating."""
    if score is None:
        return 'Unknown'
    if score >= 9.0:
        return 'Critical'
    if score >= 7.0:
        return 'High'
    if score >= 4.0:
        return 'Medium'
    if score > 0:
        return 'Low'
    return 'Unknown'


def severity_rank(severity):
    return SEVERITIES.index(severity) if severity in SEVERITIES else len(SEVERITIES)


# ---------------------------------------------------------------- parsing


def parse_vulnix(data):
    """vulnix --json output to normalised findings (unwhitelisted CVEs only)."""
    findings = []
    for item in data:
        scores = item.get('cvssv3_basescore') or {}
        package = item.get('pname') or item.get('name', '?')
        for cve in item.get('affected_by', []):
            score = scores.get(cve)
            findings.append({
                'package': package,
                'name': item.get('name', package),
                'id': cve,
                'score': score,
                'severity': severity_from_cvss(score),
                'fix': '',
            })
    return dedupe(findings)


def parse_grype(data):
    """grype -o json output to normalised findings."""
    findings = []
    for match in data.get('matches', []):
        vuln = match.get('vulnerability', {})
        artifact = match.get('artifact', {})
        name = artifact.get('name', '?')
        version = artifact.get('version', '')
        severity = vuln.get('severity') or 'Unknown'
        score = None
        for cvss in vuln.get('cvss', []) or []:
            base = (cvss.get('metrics') or {}).get('baseScore')
            if base is not None:
                score = max(score or 0.0, float(base))
        fix = vuln.get('fix') or {}
        findings.append({
            'package': name,
            'name': f'{name}-{version}' if version else name,
            'id': vuln.get('id', '?'),
            'score': score,
            'severity': severity if severity in SEVERITIES else 'Unknown',
            'fix': ', '.join(fix.get('versions') or []) if fix.get('state') == 'fixed' else '',
        })
    return dedupe(findings)


def dedupe(findings):
    seen = {}
    for f in findings:
        seen.setdefault((f['package'], f['id']), f)
    return sorted(seen.values(), key=lambda f: (f['package'], f['id']))


def key(finding):
    # Package name without version: an upgrade that still carries the CVE is
    # not a new finding, and a CVE that moves to another package is.
    return (finding['package'], finding['id'])


def diff(previous, current):
    """(new, resolved) findings between two runs."""
    before = {key(f): f for f in previous}
    after = {key(f): f for f in current}
    new = [after[k] for k in sorted(after.keys() - before.keys())]
    resolved = [before[k] for k in sorted(before.keys() - after.keys())]
    return new, resolved


# ---------------------------------------------------------------- reports


def describe(f):
    score = f' {f["score"]:.1f}' if isinstance(f.get('score'), (int, float)) else ''
    fix = f'  fixed in {f["fix"]}' if f.get('fix') else ''
    return f'{f["id"]}  ({f["severity"]}{score}){fix}'


def render(scanner, meta, findings, new, resolved, previous_name):
    lines = [
        f'vuln-scan {scanner} report',
        f'Generated: {meta["generated"]}',
        f'System:    {meta["system"]}',
        f'Scanner:   {meta["tool"]}',
    ]
    if meta.get('whitelist'):
        lines.append(f'Whitelist: {meta["whitelist"]}')
    packages = len({f['package'] for f in findings})
    lines.append(f'Findings:  {len(findings)} in {plural(packages, "package")}')
    counts = {}
    for f in findings:
        counts[f['severity']] = counts.get(f['severity'], 0) + 1
    if counts:
        lines.append('Severity:  ' + ', '.join(
            f'{s} {counts[s]}' for s in SEVERITIES if s in counts))
    if scanner == 'grype':
        lines += [
            '',
            'grype matches Nix packages by CPE only and cannot see Nix patches:',
            'treat this as a second opinion next to vulnix, not a to-do list.',
            'Check an entry against the nixpkgs derivation before acting on it.',
        ]
    lines.append('')
    if previous_name is None:
        lines.append('Baseline: no previous report to compare with.')
    else:
        lines.append(f'Compared with {previous_name}: {len(new)} new, {len(resolved)} resolved.')
        if new:
            lines.append('')
            lines.append('New:')
            lines += [f'  + {f["name"]}  {describe(f)}' for f in new]
        if resolved:
            lines.append('')
            lines.append('Resolved:')
            lines += [f'  - {f["name"]}  {describe(f)}' for f in resolved]
    lines.append('')
    lines.append('All findings:')
    if not findings:
        lines.append('  none')
    by_package = {}
    for f in findings:
        by_package.setdefault(f['name'], []).append(f)
    for name in sorted(by_package):
        lines.append(f'  {name}')
        for f in sorted(by_package[name], key=lambda f: (severity_rank(f['severity']), f['id'])):
            lines.append(f'    {describe(f)}')
    return '\n'.join(lines) + '\n'


def reports(directory, suffix='.json'):
    """Report files of one scanner, oldest first (names sort by time)."""
    if not directory.is_dir():
        return []
    return sorted(p for p in directory.iterdir()
                  if p.suffix == suffix and not p.is_symlink())


def load_findings(path):
    try:
        return json.loads(path.read_text()).get('findings', [])
    except (OSError, ValueError):
        return None


def prune(directory, keep):
    for suffix in ('.json', '.txt'):
        for old in reports(directory, suffix)[:-keep] if keep > 0 else []:
            old.unlink(missing_ok=True)


def write_report(directory, stamp, scanner, meta, findings, keep):
    """Write the report pair; return (new, resolved, previous_name)."""
    directory.mkdir(parents=True, exist_ok=True)
    previous_name, previous = None, None
    for candidate in reversed(reports(directory)):
        loaded = load_findings(candidate)
        if loaded is not None:
            previous_name, previous = candidate.stem, loaded
            break
    new, resolved = diff(previous or [], findings)
    if previous is None:
        new, resolved = [], []
    text = render(scanner, meta, findings, new, resolved, previous_name)
    payload = dict(meta, scanner=scanner, findings=findings)
    for suffix, content in (('.json', json.dumps(payload, indent=1) + '\n'), ('.txt', text)):
        target = directory / f'{stamp}{suffix}'
        tmp = target.with_suffix(suffix + '.tmp')
        tmp.write_text(content)
        tmp.chmod(0o644)
        tmp.replace(target)
    latest = directory / 'latest.txt'
    latest.unlink(missing_ok=True)
    latest.symlink_to(f'{stamp}.txt')
    prune(directory, keep)
    return new, resolved, previous_name


# ---------------------------------------------------------------- running


def online(url, attempts, wait, opener=urllib.request.urlopen):
    """True once url answers at all; retries cover a network still coming up."""
    for attempt in range(attempts):
        try:
            opener(urllib.request.Request(url, method='HEAD'), timeout=20).close()
            return True
        except urllib.error.HTTPError as answer:
            answer.close()
            return True
        except (urllib.error.URLError, OSError, ValueError):
            if attempt + 1 < attempts:
                time.sleep(wait)
    return False


def tool_version(command):
    try:
        out = subprocess.run(command, capture_output=True, text=True, timeout=60, check=False).stdout
    except (OSError, subprocess.SubprocessError):
        return command[0]
    first = out.strip().splitlines()[0] if out.strip() else command[0]
    return first


def plural(count, word):
    return f'{count} {word}' if count == 1 else f'{count} {word}s'


def tail(text, lines=15):
    return '\n'.join((text or '').strip().splitlines()[-lines:])


def scan_vulnix(args, system):
    cache = args.cache / 'vulnix'
    cache.mkdir(parents=True, exist_ok=True)
    command = ['vulnix', '--closure', system, '--json', '--cache-dir', str(cache)]
    if args.whitelist:
        command += ['--whitelist', args.whitelist]
    proc = subprocess.run(command, capture_output=True, text=True, check=False)
    # 0: no advisories, 2: advisories (or a caught RuntimeError, which prints
    # no JSON). Anything else, or output that is not JSON, is a failure.
    try:
        data = json.loads(proc.stdout) if proc.returncode in (0, 2) else None
    except ValueError:
        data = None
    if not isinstance(data, list):
        raise RuntimeError(f'vulnix exited {proc.returncode}:\n{tail(proc.stderr)}')
    meta = {'tool': tool_version(['vulnix', '--version']), 'whitelist': args.whitelist or ''}
    return parse_vulnix(data), meta


def scan_grype(args, system):
    cache = args.cache / 'grype'
    cache.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ,
               GRYPE_DB_CACHE_DIR=str(cache / 'db'),
               GRYPE_CHECK_FOR_APP_UPDATE='false',
               XDG_CACHE_HOME=str(args.cache))
    update = subprocess.run(['grype', 'db', 'update'], capture_output=True, text=True, env=env, check=False)
    if update.returncode != 0:
        raise RuntimeError(f'grype db update exited {update.returncode}:\n{tail(update.stderr)}')
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        sbom = Path(tmp) / 'system.cdx.json'
        # Store-path targets get no nixpkgs metadata anyway; sbomnix still
        # adds CPEs from its dictionary (cached under XDG_CACHE_HOME).
        proc = subprocess.run(
            ['sbomnix', '--cdx', str(sbom), '--csv', os.devnull, '--spdx', os.devnull, system],
            capture_output=True, text=True, env=env, cwd=tmp, check=False)
        if proc.returncode != 0 or not sbom.exists():
            raise RuntimeError(f'sbomnix exited {proc.returncode}:\n{tail(proc.stderr)}')
        env['GRYPE_DB_AUTO_UPDATE'] = 'false'
        out = Path(tmp) / 'grype.json'
        proc = subprocess.run(
            ['grype', f'sbom:{sbom}', '-o', 'json', '--file', str(out), '-q'],
            capture_output=True, text=True, env=env, check=False)
        try:
            data = json.loads(out.read_text()) if proc.returncode == 0 else None
        except (OSError, ValueError):
            data = None
        if not isinstance(data, dict):
            raise RuntimeError(f'grype exited {proc.returncode}:\n{tail(proc.stderr)}')
    meta = {'tool': f'{tool_version(["grype", "--version"])}, sbomnix {tool_version(["sbomnix", "--version"])} SBOM'}
    return parse_grype(data), meta


def notify(title, body, dbus_send='dbus-send'):
    """Desktop notification via systembus-notify; never fatal."""
    if not shutil.which(dbus_send):
        log(NOTICE, 'dbus-send not found; no desktop notification')
        return
    try:
        subprocess.run([dbus_send, '--system', '/', 'net.nuetzlich.SystemNotifications.Notify',
                        f'string:{title}', f'string:{body}'],
                       capture_output=True, timeout=30, check=False)
    except (OSError, subprocess.SubprocessError) as error:
        log(NOTICE, f'desktop notification failed: {error}')


def alert_worthy(scanner, new, severities):
    if scanner == 'grype':
        return [f for f in new if f['severity'] in severities]
    return new


def cmd_run(args):
    scanner = args.scanner
    if not args.skip_online_check and not online(PROBE_URLS[scanner], args.attempts, args.wait):
        log(NOTICE, f'{scanner}: offline ({PROBE_URLS[scanner]} unreachable); skipping this scan')
        return 0
    try:
        system = os.path.realpath(args.system)
    except OSError:
        system = args.system
    try:
        findings, meta = (scan_vulnix if scanner == 'vulnix' else scan_grype)(args, system)
    except (RuntimeError, OSError) as error:
        log(ERROR, f'{scanner}: scan failed: {error}')
        return 1
    meta['system'] = system
    meta['generated'] = dt.datetime.now().astimezone().strftime('%Y-%m-%d %H:%M:%S %Z')
    stamp = dt.datetime.now().strftime(STAMP)
    directory = args.state / scanner
    new, resolved, previous_name = write_report(directory, stamp, scanner, meta, findings, args.keep)
    report = directory / f'{stamp}.txt'
    log(INFO, f'{scanner}: {plural(len(findings), "finding")} in '
              f'{plural(len({f["package"] for f in findings}), "package")}; report {report}')
    if previous_name is None:
        log(INFO, f'{scanner}: first report, kept as the baseline for the next diff')
        return 0
    log(INFO, f'{scanner}: since {previous_name}: {len(new)} new, {len(resolved)} resolved')
    for f in new:
        log(WARNING, f'{scanner}: new {f["name"]} {describe(f)}')
    worthy = alert_worthy(scanner, new, args.notify_severity)
    if worthy and args.notify:
        shown = [f'{f["name"]}: {f["id"]} ({f["severity"]})' for f in worthy[:NOTIFY_LIMIT]]
        if len(worthy) > NOTIFY_LIMIT:
            shown.append(f'... and {len(worthy) - NOTIFY_LIMIT} more')
        shown.append('Run vuln-scan-report for the full report.')
        notify(f'{scanner}: {len(worthy)} new vulnerabilit{"y" if len(worthy) == 1 else "ies"}',
               '\n'.join(shown))
    return 0


def cmd_report(args):
    scanners = [args.scanner] if args.scanner else list(SCANNERS)
    shown = False
    for scanner in scanners:
        directory = args.state / scanner
        texts = reports(directory, '.txt')
        if args.list:
            for path in texts:
                print(path)
            shown = shown or bool(texts)
            continue
        if not texts:
            continue
        if shown:
            print('\n' + '=' * 72 + '\n')
        sys.stdout.write(texts[-1].read_text())
        shown = True
    if not shown:
        print(f'No vuln-scan reports under {args.state} yet. Start one with '
              '`sudo systemctl start vuln-scan-vulnix` (or `just vuln-scan`).', file=sys.stderr)
        return 1
    return 0


def parse_args(argv):
    parser = argparse.ArgumentParser(prog='vuln-scan', description=(__doc__ or 'vuln-scan').splitlines()[0])
    parser.add_argument('--state', type=Path, default=DEFAULT_STATE, help='report directory')
    sub = parser.add_subparsers(dest='command', required=True)

    run = sub.add_parser('run', help='scan the running system and write a report')
    run.add_argument('scanner', choices=SCANNERS)
    run.add_argument('--cache', type=Path, default=DEFAULT_CACHE, help='NVD / grype DB cache')
    run.add_argument('--system', default=SYSTEM, help='closure to scan')
    run.add_argument('--whitelist', help='vulnix whitelist (TOML)')
    run.add_argument('--keep', type=int, default=12, help='reports kept per scanner')
    run.add_argument('--notify', action='store_true', help='desktop notification for new findings')
    run.add_argument('--notify-severity', type=lambda s: [x for x in s.split(',') if x],
                     default=['Critical', 'High'], help='grype severities that alert (comma list)')
    run.add_argument('--attempts', type=int, default=10, help='connectivity checks before skipping')
    run.add_argument('--wait', type=int, default=30, help='seconds between connectivity checks')
    run.add_argument('--skip-online-check', action='store_true', help=argparse.SUPPRESS)

    report = sub.add_parser('report', help='print the latest report(s)')
    report.add_argument('scanner', nargs='?', choices=SCANNERS)
    report.add_argument('--list', action='store_true', help='list report files instead')
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else list(argv))
    return cmd_run(args) if args.command == 'run' else cmd_report(args)


if __name__ == '__main__':
    sys.exit(main())
