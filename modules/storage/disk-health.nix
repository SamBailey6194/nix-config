{ config, lib, pkgs, ... }:

# Disk health on every NixOS host and stage (imported next to nix-settings.nix
# by each hosts/*/configuration-*.nix). See docs/DISK-HEALTH.md.
#
#   smartd      watches every drive it finds (autodetect / DEVICESCAN): SMART
#               health, error and self-test logs, failing attributes,
#               temperature. Drives a host lists in services.smartd.devices
#               keep their own options (devtower-intel's 4TB pair,
#               data-pair.nix); DEVICESCAN skips drives already listed.
#   alerts      to the desktop (dunst, through systembus-notify) and to every
#               terminal (wall), and in `journalctl -u smartd`.
#   tools       smartctl, nvme, hdparm, and `just disk-health` (disk-health:
#               one summary per drive, without waking sleeping drives).
#
# Autodetected options, for SATA SSDs, NVMe and any other drive:
#   -a              health, attributes, error + self-test logs
#   -I 190 -I 194   do not log every one-degree temperature change (the
#                   attribute tracking -a enables); -W covers temperature
#   -n standby,q    never spin up a sleeping drive just to poll it
#   -s ...          short self-test daily at 02:00, long every Sunday at 03:00
#   -W 4,60,70      journal note for a 4 degree jump and at 60 C; the alert
#                   (desktop + wall) fires only at 70 C, smartd's CRIT limit.
#                   NVMe runs hotter than spinning drives (data-pair.nix: 45/55)
# -o/-S (ATA automatic offline tests, attribute autosave) are not set here:
# NVMe drives do not support them.

let
  cfg = config.storage.diskHealth;
  diskHealth = pkgs.callPackage ../../pkgs/disk-health.nix { };
in
{
  options.storage.diskHealth = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "SMART monitoring of every drive (smartd), desktop alerts and the disk tools.";
    };
    autodetectedOptions = lib.mkOption {
      type = lib.types.str;
      default = "-a -I 190 -I 194 -n standby,q -s (S/../.././02|L/../../7/03) -W 4,60,70";
      description = "smartd directives for drives found by DEVICESCAN (smartd.conf(5)).";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      pkgs.smartmontools # smartctl: SMART data, self-tests (SATA and NVMe)
      pkgs.nvme-cli # nvme smart-log, error-log, self-test-log, firmware
      pkgs.hdparm # SATA power state (-C) and identify (-I); read-only use
      diskHealth # disk-health: the `just disk-health` summary
    ];

    services.smartd = {
      enable = true;
      autodetect = true;
      defaults.autodetected = cfg.autodetectedOptions;
      notifications = {
        wall.enable = true;
        # A desktop notification per alert. systembus-notify forwards
        # org.freedesktop.Notifications messages from the system bus to each
        # session's notification daemon (dunst here); it lets any system
        # service raise a desktop notification, nothing more.
        systembus-notify.enable = true;
        # One test alert per drive at each smartd start; off once proven.
        test = false;
      };
    };
  };
}
