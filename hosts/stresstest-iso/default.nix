{ config, lib, pkgs, modulesPath, ... }:

# Bootable stress-test and rescue ISO (docs/STRESS-TEST.md): console only,
# auto-login, `stresstest` plus disk, filesystem and recovery tools. Built
# with `just build-stresstest-iso`; meant for a Ventoy stick or dd.
#
# It has to run on hardware nobody has seen yet (Intel or AMD CPUs; Intel,
# AMD or NVIDIA GPUs), so the default boot entry uses only open drivers
# (Mesa and nouveau) and the proprietary NVIDIA driver comes as two extra
# boot entries (specialisations): the open kernel modules are the only ones
# Blackwell (RTX 50) supports but do not cover anything before Turing, and
# Maxwell, Pascal and Volta need the closed modules from the 580 branch,
# the last to support them.
let
  # Newest kernel for the newest GPUs and CPUs, but only while the locked
  # ZFS still builds for it. A flake update can bring a kernel ahead of ZFS;
  # the ISO then falls back to the LTS kernel rather than losing ZFS or
  # failing to build.
  zfsModule = pkgs.zfs.kernelModuleAttribute;
  kernelPackages =
    if !(pkgs.linuxPackages_latest.${zfsModule}.meta.broken or false)
    then pkgs.linuxPackages_latest
    else pkgs.linuxPackages;

  # Shared by both NVIDIA entries. nixpkgs' module adds nvidia-smi
  # (nvidia_x11.bin) to the system path when "nvidia" is in videoDrivers,
  # which stresstest's sampler needs; xserver itself stays off.
  nvidiaEntry = { label, open, branch }: {
    configuration = {
      isoImage.configurationName = lib.mkForce label;
      services.xserver.videoDrivers = [ "nvidia" ];
      hardware.nvidia = {
        inherit open;
        package = config.boot.kernelPackages.nvidiaPackages.${branch};
        # nvidia-drm KMS is what glmark2-drm and vkmark's kms winsys draw on
        modesetting.enable = true;
        nvidiaSettings = false;
        powerManagement.enable = false;
        # VA-API pulls in GStreamer (about 300 MB) for video decoding that
        # nothing on a console stick uses
        videoAcceleration = false;
      };
      # nixpkgs loads nvidia_drm only with services.xserver.enable, which a
      # console image does not set (as modules/hardware/intel-nvidia-desktop.nix)
      boot.kernelModules = [ "nvidia" "nvidia_modeset" "nvidia_uvm" "nvidia_drm" ];
    };
  };

  banner = ''

    ==================== Stress-test and rescue USB ====================

    Stress testing (logs in ~/.local/state/stresstest/):
      stresstest              CPU and GPU together, 10 minutes, then a summary
      stresstest --cpu        CPU only (stress-ng --cpu 0 -t 10m)
      stresstest --gpu        GPU only (glmark2, then vkmark, full screen)
      stresstest --duration 2m   any mode, shorter or longer
      sensors | s-tui | nvtop    temperatures, CPU monitor, GPU monitor
      sudo memtester 2G 1     RAM from Linux (Memtest86+ is in the boot menu)

    Boot entry per GPU (reboot to change):
      (any GPU, open drivers)  Intel and AMD (Mesa); NVIDIA through nouveau
      NVIDIA open              RTX 20 / GTX 16 and newer, including RTX 50
      NVIDIA closed            GTX 900 / GTX 10 / Titan V (Maxwell, Pascal, Volta)
      nvidia-smi only exists in the NVIDIA entries.

    Rescue: lsblk, cryptsetup open, mount, btrfs, zpool import, xfs_repair,
      fsck.*, ntfsfix, parted, gdisk, smartctl, nvme, hdparm, ddrescue,
      testdisk, photorec, nwipe, rsync, git, nvim, curl. Network: nmtui.
      `sudo -i` for root (no password). Keyboard is UK: `sudo loadkeys us`.

    Secure Boot must be off: this image is unsigned.
    Run `stick-help` to show this again.

  '';
in
{
  imports = [ "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix" ];

  networking.hostName = "stresstest";
  # ZFS refuses to start without a host id; any fixed value does for a live
  # image that imports pools by hand (`zpool import -f` on another host's pool)
  networking.hostId = "5e5e7e57";

  # ---------------------------------------------------------------- image
  # nixos-stresstest-<version>-x86_64-linux.iso; the label stays under the
  # 32 characters ISO 9660 allows and is what stage 1 mounts the stick by
  isoImage.edition = lib.mkForce "stresstest";
  isoImage.volumeID = "NIXOS_STRESSTEST";
  # Short labels: syslinux (legacy BIOS) cuts menu entries off at the screen
  # width, after the NixOS version that comes first
  isoImage.appendToMenuLabel = " stresstest";
  isoImage.configurationName = "(any GPU, open drivers)";
  # zstd at a low level: a fraction of the build time of the default level
  # 19, for a slightly larger image
  isoImage.squashfsCompression = "zstd -Xcompression-level 6";

  # No installer here: drop the nixpkgs channel copy and the NixOS manual
  # that the installation profile adds (man pages stay)
  system.installer.channel.enable = false;
  documentation.nixos.enable = lib.mkForce false;
  # nor the copy of nixpkgs (about 200 MB) that nixosSystem pins in the flake
  # registry and NIX_PATH
  nixpkgs.flake.setFlakeRegistry = false;
  nixpkgs.flake.setNixPath = false;

  # ---------------------------------------------------------------- kernel
  boot.kernelPackages = kernelPackages;
  boot.supportedFilesystems = {
    zfs = true;
    btrfs = true;
    xfs = true;
    ntfs = true;
    exfat = true;
    vfat = true;
  };

  # ---------------------------------------------------------------- CPU
  hardware.cpu.intel.updateMicrocode = true;
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true; # amdgpu, Intel GuC/HuC, nouveau GSP

  # coretemp and k10temp load from the CPU's modalias on their own; the
  # motherboard Super I/O chips (fan speeds, voltages) have no modalias, so
  # probe the two common families and ignore the one that is not there.
  # Done in a unit rather than boot.kernelModules so a missing chip is not
  # reported as a failed boot step. zenpower is left out: it needs k10temp
  # blacklisted, which would cost the Ryzen temperature reading if it failed.
  systemd.services.load-sensor-drivers = {
    description = "Probe Super I/O hardware-monitoring drivers";
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.kmod ];
    script = ''
      for m in nct6775 it87; do modprobe -q "$m" || true; done
    '';
  };

  # ---------------------------------------------------------------- GPU
  # Mesa covers Intel (iris, ANV), AMD (radeonsi, RADV), NVIDIA through
  # nouveau and NVK, and llvmpipe/lavapipe when there is no usable GPU
  hardware.graphics.enable = true;

  # Proprietary NVIDIA only, nothing else unfree
  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [ "nvidia-x11" "nvidia-kernel-modules" "nvidia-settings" "nvidia-persistenced" ];

  # Boot entries follow the attribute names, hence the numbers: open first
  specialisation = {
    nvidia-1-open = nvidiaEntry {
      label = "NVIDIA open (RTX 20, GTX 16, newer)";
      open = true;
      branch = "production";
    };
    nvidia-2-closed = nvidiaEntry {
      label = "NVIDIA closed (GTX 900, GTX 10)";
      open = false;
      branch = "legacy_580";
    };
  };

  # ---------------------------------------------------------------- console
  # The installation profile already auto-logs "nixos" in on every VT with
  # passwordless sudo; show what the stick is for as soon as it does
  console.keyMap = "uk";
  users.motd = banner;
  security.pam.services.login.showMotd = true;
  services.getty.helpLine = lib.mkAfter ''

    Stress-test and rescue USB: `stick-help` lists the tools.
  '';

  environment.systemPackages = with pkgs; [
    (writeShellScriptBin "stick-help" ''cat ${writeText "stick-help" banner}'')

    # Stress testing (stresstest pins its own copies of most of these; they
    # are here to be run on their own too)
    (callPackage ../../pkgs/stresstest.nix { })
    stress-ng s-tui glmark2 vkmark nvtop lm_sensors memtester
    pciutils usbutils dmidecode tmux

    # Disks and filesystems
    cryptsetup btrfs-progs xfsprogs e2fsprogs dosfstools exfatprogs ntfs3g
    parted gptfdisk smartmontools nvme-cli hdparm

    # Recovery and wiping
    ddrescue testdisk nwipe

    # General
    rsync git neovim vim curl
  ];
}
