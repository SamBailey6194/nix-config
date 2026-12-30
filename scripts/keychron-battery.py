"""Keychron 8K mouse battery as a Waybar custom module (docs/KEYCHRON.md).

Asks the M6 8K for its status over hidraw, by cable (3434:D049) or through the
Ultra-Link 8K receiver (3434:D028), and prints one line of Waybar JSON. Only the
two fixed queries below are ever sent, the ones Keychron Launcher reads its own
status with. Neighbouring opcodes change settings, so do not add to them blindly.

The Q6 Max is absent on purpose: its stock firmware has no battery query.
"""

import fcntl
import json
import os
from pathlib import Path
import select
import sys
import time

CABLE, RECEIVER = 'D049', 'D028'
DESCRIPTOR = bytes.fromhex('06c1ff')  # vendor usage page 0xFFC1
STATUS_QUERY = b'\xb3\x06' + bytes(62)
BONDED_QUERY = b'\xb5\x03' + bytes(19)
FRESH_SECONDS = 60  # Waybar runs one copy per monitor; they share one reading
LOW, CRITICAL = 30, 15
ICON = '\U000f037d'  # nf-md-mouse


def find_node(sysfs=Path('/sys/class/hidraw')):
    """(product, device path) of the mouse, cable first, or None."""
    found = {}
    for entry in sorted(sysfs.glob('hidraw*')):
        try:
            uevent = (entry / 'device/uevent').read_text().upper()
            descriptor = (entry / 'device/report_descriptor').read_bytes()
        except OSError:
            continue  # unplugged while scanning
        for product in (CABLE, RECEIVER):
            if f':00003434:0000{product}' in uevent and descriptor.startswith(DESCRIPTOR):
                found.setdefault(product, f'/dev/{entry.name}')
    for product in (CABLE, RECEIVER):
        if product in found:
            return product, found[product]
    return None


def ask(fd, query, parse, timeout=1.0):
    """Send one query and return the first reply `parse` accepts, or None."""
    while select.select([fd], [], [], 0)[0]:
        os.read(fd, 64)
    os.write(fd, query)
    deadline = time.monotonic() + timeout
    while (left := deadline - time.monotonic()) > 0:
        if select.select([fd], [], [], left)[0]:
            result = parse(os.read(fd, 64))
            if result is not None:
                return result
    return None


def parse_status(report):
    """(percent, on external power), or None for any other report."""
    if len(report) < 21 or report[:2] != b'\xb4\x06' or report[20] & 0x7F > 100:
        return None
    return report[20] & 0x7F, bool(report[20] & 0x80)


def parse_connected(report):
    """Whether any mouse bonded to the receiver is connected to it."""
    if len(report) < 3 or report[:2] != b'\xb6\x03':
        return None
    slots = (report[i:i + 5] for i in range(3, 3 + 5 * report[2], 5))
    return any(len(slot) == 5 and slot[4] == 1 for slot in slots)


def read_battery(product, path):
    try:
        fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
    except OSError:
        return None
    try:
        if product == RECEIVER and not ask(fd, BONDED_QUERY, parse_connected):
            return None
        for _ in range(2):
            status = ask(fd, STATUS_QUERY, parse_status)
            if status:
                return status
    except OSError:
        pass  # unplugged mid-query
    finally:
        os.close(fd)
    return None


def render(reading, now):
    """Waybar JSON; empty text hides the module."""
    if not reading:
        return {'text': '', 'tooltip': '', 'class': 'absent'}
    percent, power = reading['percent'], reading['power']
    if reading['stale']:
        minutes = int((now - reading['time']) // 60)
        state, note = 'stale', f'asleep or out of range, read {minutes} min ago'
    elif power:
        state, note = 'charging', 'on cable power'
    else:
        state = 'critical' if percent <= CRITICAL else 'warning' if percent <= LOW else 'normal'
        note = 'on battery'
    return {'text': f'{ICON} {percent}%{"+" if state == "charging" else ""}',
            'tooltip': f'Keychron M6: {percent}% ({note})', 'class': state}


def load(cache):
    try:
        return json.loads(cache.read_text())
    except (OSError, ValueError):
        return None


def current(cache, node, now, read=read_battery):
    """The reading to show, refreshing the cache when it is old enough."""
    if not node:
        return None
    last = load(cache)
    if last and last['node'] == list(node) and 0 <= now - last['checked'] < FRESH_SECONDS:
        return last
    status = read(*node)
    if status:
        last = {'percent': status[0], 'power': status[1], 'time': now, 'stale': False}
    elif last:
        last['stale'] = True  # keep the last value; no answer is not 0%
    else:
        return None
    last.update(node=list(node), checked=now)
    cache.write_text(json.dumps(last))
    return last


def main():
    runtime = os.environ.get('XDG_RUNTIME_DIR')
    if not runtime:
        sys.exit('XDG_RUNTIME_DIR is not set')
    with open(Path(runtime) / 'keychron-battery.lock', 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        now = time.time()
        reading = current(Path(runtime) / 'keychron-battery.json', find_node(), now)
    print(json.dumps(render(reading, now)))


if __name__ == '__main__':
    main()
