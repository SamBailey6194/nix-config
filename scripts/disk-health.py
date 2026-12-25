#!/usr/bin/env python3
"""One-screen health summary of every drive: SMART (SATA and NVMe) and btrfs error counters.

Run as root (`just disk-health` uses sudo). Sleeping drives are not woken
(smartctl -n standby): they show as "asleep" with no readings.

Verdicts:
  OK     nothing worth attention
  WATCH  early signs: remapped sectors, wear, cable CRC errors, logged errors,
         heat. Check backups; compare over time.
  FAIL   the drive says it is failing, pending or uncorrectable sectors, a
         failed self-test, NVMe critical warnings or spare below threshold,
         btrfs I/O or corruption errors. Back up now and replace.

Exit status: 0 all OK (asleep drives included), 1 any WATCH, 2 any FAIL,
3 a drive or btrfs filesystem could not be read, 4 the check could not run
(no smartctl, no drives found). FAIL takes precedence over 3, 3 over WATCH.
"""
import argparse
import json
import re
import shutil
import subprocess
import sys

VERDICTS = ['OK', 'WATCH', 'FAIL']
# ATA attributes (raw values) by id.
REALLOCATED, REPORTED_UNCORRECT, CRC_ERRORS, PENDING, OFFLINE_UNCORRECTABLE = 5, 187, 199, 197, 198
# Normalised life-left attributes, by vendor: 100 new, counting down.
LIFE_LEFT = {177: 'Wear_Leveling_Count', 202: 'Percent_Lifetime_Remain', 231: 'SSD_Life_Left',
             233: 'Media_Wearout_Indicator'}
HOT = 60
WORN = 80  # percent of rated endurance used
# smartctl exit status bits (smartctl(8) RETURN VALUES).
BIT_OPEN_FAILED, BIT_FAILING, BIT_PREFAIL, BIT_ERROR_LOG, BIT_SELFTEST = 1 << 1, 1 << 3, 1 << 4, 1 << 6, 1 << 7
# NVMe self-test result codes that mean the test failed; 1-4, 8 and 9 are
# aborts (reset, power loss, a new test, format, sanitize), not failures.
NVME_TEST_FAILED = {5, 6, 7}
# NVMe critical warning bit 1: temperature above a threshold. Heat, not wear.
NVME_WARN_TEMPERATURE = 0x02
SETUP_ERROR = 4


def smartctl(arguments):
    """smartctl's JSON output (it prints JSON even when its exit status is non-zero)."""
    result = subprocess.run(['smartctl', '-j', *arguments], capture_output=True, text=True)
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError:
        return {'smartctl': {'exit_status': result.returncode or 1,
                             'messages': [{'string': (result.stderr or result.stdout).strip()}]}}


def scan(run=smartctl):
    return [device['name'] for device in run(['--scan-open']).get('devices', [])]


def raw(attributes, ident):
    for attribute in attributes:
        if attribute.get('id') == ident:
            return attribute.get('raw', {}).get('value')
    return None


def latest_self_test(data):
    nvme = (data.get('nvme_self_test_log') or {}).get('table') or []
    if nvme:
        entry = nvme[0]
        result = entry.get('self_test_result', {})
        return (entry.get('self_test_code', {}).get('string', 'test'),
                result.get('value', 0) not in NVME_TEST_FAILED, result.get('string', ''))
    ata = ((data.get('ata_smart_self_test_log') or {}).get('standard') or {}).get('table') or []
    if ata:
        entry = ata[0]
        status = entry.get('status', {})
        return entry.get('type', {}).get('string', 'test'), status.get('passed', True), status.get('string', '')
    return None


def assess(name, data):
    """{device, model, kind, verdict, temp, hours, wear, notes} for one drive's smartctl -a output."""
    status = data.get('smartctl', {}).get('exit_status', 0)
    messages = ' '.join(m.get('string', '') for m in data.get('smartctl', {}).get('messages', []))
    drive = {'device': name, 'model': data.get('model_name') or '?',
             'kind': (data.get('device') or {}).get('protocol', '?'),
             'verdict': 'OK', 'temp': None, 'hours': None, 'wear': None, 'notes': []}

    def flag(level, note):
        drive['notes'].append(note)
        if VERDICTS.index(level) > VERDICTS.index(drive['verdict']):
            drive['verdict'] = level

    if 'STANDBY' in messages.upper() or 'SLEEP' in messages.upper():
        drive['verdict'] = 'asleep'
        drive['notes'].append('not woken (standby)')
        return drive
    if status & BIT_OPEN_FAILED and not data.get('smart_status'):
        drive['verdict'] = 'unreadable'
        drive['notes'].append(messages or 'smartctl could not open the device')
        return drive

    nvme = data.get('nvme_smart_health_information_log')
    attributes = (data.get('ata_smart_attributes') or {}).get('table') or []
    if not data.get('smart_status') and not nvme and not attributes:
        # Opened, but no SMART data at all (a USB bridge without passthrough,
        # SMART unavailable or its commands failing): nothing was checked.
        drive['verdict'] = 'unreadable'
        drive['notes'].append(messages or 'no SMART data')
        return drive

    drive['temp'] = (data.get('temperature') or {}).get('current')
    drive['hours'] = (data.get('power_on_time') or {}).get('hours')
    warning = (nvme or {}).get('critical_warning') or 0
    # An NVMe drive reports overall FAILED while any critical-warning bit is
    # set, including the temperature one: that alone is heat, not failure.
    only_heat = nvme is not None and warning == NVME_WARN_TEMPERATURE
    if ((data.get('smart_status') or {}).get('passed') is False or status & BIT_FAILING) and not only_heat:
        flag('FAIL', 'SMART overall health: FAILED')

    if nvme:
        if warning & ~NVME_WARN_TEMPERATURE:
            flag('FAIL', f'critical warning 0x{warning:02x}')
        elif warning:
            flag('WATCH', 'over its temperature threshold (critical warning 0x02)')
        spare, threshold = nvme.get('available_spare'), nvme.get('available_spare_threshold')
        if spare is not None and threshold is not None and spare < threshold:
            flag('FAIL', f'spare {spare}% below threshold {threshold}%')
        drive['wear'] = nvme.get('percentage_used')
        if nvme.get('media_errors'):
            flag('WATCH', f'{nvme["media_errors"]} media errors')
    if attributes:
        for attribute in attributes:
            if attribute.get('when_failed') == 'now':
                flag('FAIL', f'{attribute.get("name")} below threshold now')
        for ident, label, level in [(PENDING, 'pending sectors', 'FAIL'),
                                    (OFFLINE_UNCORRECTABLE, 'uncorrectable sectors', 'FAIL'),
                                    (REALLOCATED, 'reallocated sectors', 'WATCH'),
                                    (REPORTED_UNCORRECT, 'reported uncorrectable errors', 'WATCH'),
                                    (CRC_ERRORS, 'interface CRC errors (check the cable)', 'WATCH')]:
            value = raw(attributes, ident)
            if value:
                flag(level, f'{value} {label}')
        for attribute in attributes:
            if attribute.get('id') in LIFE_LEFT and attribute.get('value') is not None:
                drive['wear'] = max(0, 100 - attribute['value'])
                break
    elif status & BIT_PREFAIL:
        flag('FAIL', 'a pre-failure attribute is below its threshold')

    if drive['wear'] is not None and drive['wear'] >= WORN:
        flag('WATCH', f'{drive["wear"]}% of rated endurance used')
    if drive['temp'] is not None and drive['temp'] >= HOT:
        flag('WATCH', f'{drive["temp"]} C')
    test = latest_self_test(data)
    if test is not None and not test[1]:
        flag('FAIL', f'last {test[0].lower()} self-test failed: {test[2]}')
    elif test is not None and test[2].lower().startswith(('aborted', 'interrupted')):
        drive['notes'].append(f'last {test[0].lower()} self-test {test[2].lower()}')
    elif status & BIT_SELFTEST and not nvme:
        flag('FAIL', 'self-test log has errors')
    if status & BIT_ERROR_LOG:
        flag('WATCH', 'device error log has entries (smartctl -x)')
    return drive


def btrfs_filesystems(run=subprocess.run):
    """[(uuid, mountpoint)] once per mounted btrfs filesystem."""
    result = run(['findmnt', '-t', 'btrfs', '-n', '-r', '-o', 'UUID,TARGET'], capture_output=True, text=True)
    seen = {}
    for line in result.stdout.splitlines():
        uuid, _, target = line.partition(' ')
        if uuid and uuid not in seen:
            seen[uuid] = target.replace('\\x20', ' ')
    return list(seen.items())


def btrfs_errors(target, run=subprocess.run):
    """{device: {counter: value}} for non-zero btrfs device stats counters; None if unreadable.

    `btrfs device stats` needs root; without it the output is empty, which must
    not read as "no errors".
    """
    result = run(['btrfs', 'device', 'stats', target], capture_output=True, text=True)
    if result.returncode not in (0, 64) or not result.stdout.strip():
        return None
    errors = {}
    for line in result.stdout.splitlines():
        match = re.match(r'^\[(.+)\]\.(\w+)\s+(\d+)$', line.strip())
        if match and int(match.group(3)):
            errors.setdefault(match.group(1), {})[match.group(2)] = int(match.group(3))
    return errors


def table(headers, rows):
    widths = [max(len(str(x)) for x in column) for column in zip(headers, *rows)]
    line = lambda cells: '  '.join(str(c).ljust(w) for c, w in zip(cells, widths)).rstrip()
    return '\n'.join([line(headers), line(['-' * w for w in widths])] + [line(r) for r in rows])


def report(drives, btrfs):
    rows = [[d['device'], d['model'], d['kind'], d['verdict'],
             '-' if d['temp'] is None else f'{d["temp"]} C',
             '-' if d['hours'] is None else f'{d["hours"]:,}',
             '-' if d['wear'] is None else f'{d["wear"]}%',
             '; '.join(d['notes'])] for d in drives]
    lines = [table(['device', 'model', 'type', 'health', 'temp', 'hours', 'wear', 'notes'], rows)]
    if btrfs is not None:
        lines.append('')
        if not btrfs:
            lines.append('btrfs: no mounted filesystems')
        for target, errors in btrfs:
            if errors is None:
                lines.append(f'btrfs {target}: unreadable (btrfs device stats needs root)')
            elif errors:
                detail = '; '.join(f'{dev}: ' + ', '.join(f'{k}={v}' for k, v in counters.items())
                                   for dev, counters in errors.items())
                lines.append(f'btrfs {target}: FAIL  {detail}  (btrfs device stats; clear with -z once dealt with)')
            else:
                lines.append(f'btrfs {target}: OK (no I/O, corruption or generation errors)')
    return '\n'.join(lines)


def exit_code(drives, btrfs):
    if any(errors for _, errors in btrfs or []) or any(d['verdict'] == 'FAIL' for d in drives):
        return 2
    if any(d['verdict'] == 'unreadable' for d in drives) or any(e is None for _, e in btrfs or []):
        return 3
    return 1 if any(d['verdict'] == 'WATCH' for d in drives) else 0


def main(argv=None, run=smartctl):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('devices', nargs='*', help='drives to check (default: every drive smartctl finds)')
    parser.add_argument('--no-btrfs', action='store_true', help='skip btrfs device error counters')
    args = parser.parse_args(argv)
    if shutil.which('smartctl') is None:
        print('disk-health: smartctl not found (smartmontools)', file=sys.stderr)
        return SETUP_ERROR
    devices = args.devices or scan(run)
    if not devices:
        print('disk-health: no drives found (run as root: just disk-health)', file=sys.stderr)
        return SETUP_ERROR
    drives = [assess(device, run(['-a', '-n', 'standby', device])) for device in devices]
    btrfs = None
    if not args.no_btrfs and shutil.which('btrfs') and shutil.which('findmnt'):
        btrfs = [(target, btrfs_errors(target)) for _, target in btrfs_filesystems()]
    print(report(drives, btrfs))
    return exit_code(drives, btrfs)


if __name__ == '__main__':
    sys.exit(main())
