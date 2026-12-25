# Disk health

Every NixOS host and stage watches its drives with smartd and has the disk
tools installed (`modules/storage/disk-health.nix`, imported next to
`nix-settings.nix` by each `hosts/*/configuration-*.nix`).

## Commands

```bash
just disk-health                 # one line per drive + btrfs error counters
just disk-health /dev/sda        # only these drives
just disk-test /dev/nvme0        # start a short self-test (minutes)
just disk-test /dev/sdb long     # long self-test (hours; many on a 4TB HDD)
just disk-detail /dev/sda        # everything: smartctl -x
```

Also installed: `smartctl` and `nvme` (`sudo nvme smart-log /dev/nvme0`,
`error-log`, `self-test-log`), and `hdparm` (`sudo hdparm -C /dev/sdb` shows
whether a drive is spun down without waking it).

## Reading `just disk-health`

| Column | Meaning |
|--------|---------|
| health | `OK`, `WATCH`, `FAIL`; `asleep` = spun down, not woken to read it; `unreadable` = smartctl could not open it or got no SMART data (for example a USB bridge without passthrough) |
| temp | current temperature |
| hours | power-on hours |
| wear | share of rated endurance used: NVMe `percentage_used`, or 100 minus a SATA SSD's life-left attribute (Samsung 177, Crucial 202, Intel 233, others 231) |
| notes | why a drive is not OK |

| Verdict | Raised by | What to do |
|---------|-----------|------------|
| **FAIL** | SMART overall health failed; an attribute below its threshold now; pending (197) or offline-uncorrectable (198) sectors; failed last self-test; an NVMe critical warning other than temperature, or spare below threshold; any btrfs device error counter | Back up now (restic / the data mirror), then replace the drive |
| **WATCH** | reallocated sectors (5), reported uncorrectable errors (187), interface CRC errors (199, usually the SATA cable), NVMe media errors, 80% or more of rated endurance used, 60°C or hotter or an NVMe over-temperature warning, entries in the device error log | Check backups are current; run `just disk-test DEVICE long`; compare with a later report. A rising count matters more than a steady one |

A self-test that was aborted (a reboot, a reset, a newer test) is noted, not
counted as a failure; only a completed test that failed is.

Exit status: 0 all OK (asleep drives included), 1 any WATCH, 2 any FAIL, 3 a
drive or btrfs filesystem could not be read, 4 the check could not run (no
smartctl, no drives found). FAIL takes precedence over 3, and 3 over WATCH.

btrfs counters (`btrfs device stats`) count I/O, flush, corruption and
generation errors since they were last reset. After dealing with the cause
(a scrub, `just scrub`, a cable, a replaced drive), reset them with
`sudo btrfs device stats -z MOUNTPOINT` so new errors stand out.

## Monitoring (smartd)

smartd checks every drive it finds every 30 minutes (DEVICESCAN):

| Directive | Effect |
|-----------|--------|
| `-a` | health, attributes, error and self-test logs |
| `-I 190 -I 194` | no log line for every one-degree change (temperature is covered by `-W`) |
| `-n standby,q` | never spin up a sleeping drive just to poll it |
| `-s (S/../.././02\|L/../../7/03)` | short self-test daily at 02:00, long every Sunday at 03:00 |
| `-W 4,60,70` | journal note for a 4°C jump and at 60°C; alert at 70°C |

Drives a host lists in `services.smartd.devices` keep their own options and
DEVICESCAN skips them: devtower-intel's 4TB pair (`data-pair.nix`) adds ATA
offline testing and attribute autosave (`-o on -S on`), a monthly long test
and 45/55°C limits ([SHARED-DATA-DRIVES.md](SHARED-DATA-DRIVES.md)). Change
the autodetected directives with `storage.diskHealth.autodetectedOptions`, or
turn it all off with `storage.diskHealth.enable = false`.

Alerts (failing health, new bad sectors or errors, failed self-tests, a
drive disappearing, the 70°C limit; smartd's 60°C step is only a journal
note) go to:

- the desktop, as a dunst notification (systembus-notify relays smartd's
  system-bus notification to the session);
- every terminal (`wall`);
- the journal: `journalctl -u smartd`.

To prove the alert path once, set `services.smartd.notifications.test = true`,
rebuild (smartd sends one test alert per drive when it starts), then set it
back.

Self-tests run inside the drive and pause for normal I/O; a long test on a
spinning 4TB drive takes most of a night. Results appear in `just disk-health`
(the last test) and `just disk-detail`.
