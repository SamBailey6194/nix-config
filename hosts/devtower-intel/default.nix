{ config, lib, pkgs, ... }:

let
  disks = import ./disks.nix;
  placeholders = lib.filterAttrs (_: v: lib.isString v && lib.hasPrefix "REPLACE-" v) disks;
in
{
  # DEVTOWER-INTEL: stand-in for devtower on the current Ubuntu/Windows PC
  # (i9-9900K + RTX 2080 Ti + 32GB + GoXLR Mini) until the AMD tower arrives.
  #
  # Layered on top of any hosts/devtower/configuration-<stage>.nix (see
  # mkDevtowerIntel in flake.nix). Everything except the hardware is the real
  # devtower config, so what works here carries over.

  # The devtower stage files import these two AMD files directly; drop them here
  disabledModules = [
    ../devtower/hardware-configuration.nix
    ../../modules/hardware/amd-desktop.nix
  ];

  imports = [
    ./hardware-configuration.nix
    ./connectivity.nix
    ./photo-sync.nix # wg-home + twice-weekly Syncthing phone backup (docs/PHONE-PHOTO-SYNC.md)
    ./mac-tunnel.nix # wg-mac: work-mac SSH tunnel, off until its key is set (docs/MACOS.md)
    ./laptop-tunnel.nix # wg-laptop: laptop-intel SSH/Syncthing tunnel (docs/LAPTOP-TUNNEL.md)
    ./disk-prevention.nix
    ../../modules/hardware/intel-nvidia-desktop.nix
    ../../modules/filesystem/zram.nix # deduplicated with the full stage's own import
  ];

  # Own identity: SSH key and secret names become *-devtower-intel, never the
  # real devtower's (per-device secrets model)
  networking.hostName = lib.mkForce "devtower-intel";

  # Use the existing zram policy for every stage on this machine.
  filesystem.zram.enable = true;

  # Reserve room on the 32GB PC for the existing 16GB Nix build budget, the
  # desktop and up to 1GB of workload swap. Limits apply to all media jobs
  # together, rather than allowing each concurrent job this much RAM.
  workloads.memoryHigh = "10G";
  workloads.memoryMax = "12G";

  # Same uid as Ubuntu's sam-dev, so /mnt/ubuntu-home and /mnt/archive ownership lines up
  users.users.sam-desktop.uid = 1000;

  # Stay awake: only a manual suspend (SUPER+CTRL+S) sleeps this PC. ignore is
  # logind's default; pinned so no later module can turn on idle suspend.
  services.logind.settings.Login.IdleAction = "ignore";

  # Dual boot from a dedicated ESP: leave NVRAM BootOrder alone (pick NixOS
  # from the firmware boot menu). Each NVIDIA initrd carries ~100MB of GSP
  # firmware, so keep the generation count as low as the full stage does.
  boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 5;

  # rEFInd as the main loader (modules/boot/refind without chainload) sits at
  # EFI/BOOT/BOOTX64.EFI, as generation 7 did. bootctl update skips a fallback loader it does not own, so a later
  # systemd-boot stage or rollback would leave rEFInd booting a frozen menu.
  # Put systemd-boot back in the firmware's fallback slot whenever it installs.
  boot.loader.systemd-boot.extraInstallCommands = lib.mkIf config.boot.loader.systemd-boot.enable ''
    ${pkgs.coreutils}/bin/install -D -m0644 \
      ${config.systemd.package}/lib/systemd/boot/efi/systemd-bootx64.efi \
      ${config.boot.loader.efi.efiSysMountPoint}/EFI/BOOT/BOOTX64.EFI
  '';

  warnings = lib.optional (placeholders != { })
    "devtower-intel: hosts/devtower-intel/disks.nix still has placeholder UUIDs (${lib.concatStringsSep ", " (lib.attrNames placeholders)}). Do not install until they are filled in.";
}
