{ lib, inputs, ... }:

let
  disks = import ./disks.nix;
  self = inputs.self;

  # Build badge on the NixOS boot icon: the commit this generation was built
  # from, "<rev>*" when tracked files were uncommitted, or the build date for
  # path: builds (prepare-nix-source.py copies), which carry no Git revision.
  flakeRev =
    if self ? shortRev then { text = self.shortRev; dirty = false; }
    else if self ? dirtyShortRev then { text = lib.removeSuffix "-dirty" self.dirtyShortRev; dirty = true; }
    else {
      text = let d = self.lastModifiedDate or "00000000"; in
        "${builtins.substring 0 4 d}-${builtins.substring 4 2 d}-${builtins.substring 6 2 d}";
      dirty = false;
    };
in
{
  imports = [
    ./secrets.nix
    ./calendar.nix
    ./client-store.nix
    ../../modules/boot/refind
  ];

  # Themed rEFInd menu (modules/boot/refind): one NixOS icon (older
  # generations in its F2/Insert submenu) and Windows from its own ESP on the
  # Crucial P3 (nvme0n1p1, FAT 8C32-B143).
  #
  # On trial as the last systemd-boot entry ("rEFInd", EFI/refind): generation
  # 7, which made rEFInd the firmware's EFI/BOOT/BOOTX64.EFI, left a black
  # screen and needed a rescue USB. systemd-boot stays the default, so a failed
  # rEFInd costs a reboot. Diagnostics for the trial:
  # - logLevel 1: rEFInd writes EFI/refind/refind.log (refind.log-old for the
  #   run before), readable afterwards with sudo
  # - no resolution token: generation 7 had "resolution max", which on the
  #   RTX 2080 Ti and 4K monitor may pick a mode the screen cannot show
  # If the screen stays blank, wait: rEFInd boots NixOS after its timeout and
  # the TPM unlocks cryptroot without a prompt, so reaching the desktop means
  # only the display failed. Never booting means rEFInd hung; no refind.log
  # at all means it stopped before reading refind.conf.
  bootloader.refind = {
    enable = true;
    chainload = true;
    # Straight to rEFInd: systemd-boot hands over at once with its menu hidden
    # (hold Space while booting to reach it, the fallback if rEFInd fails).
    chainloadDefault = true;
    # Memtest86+ in the tools row, and bootable USB sticks while they are
    # plugged in. No single named Ventoy entry: the Rescue stick and the new
    # one share the VTOYEFI label, so the generic scan lists each separately
    # (as "... from VTOYEFI"); the NixOS installer stick shows as EFIBOOT.
    memtest = true;
    usb.enable = true;
    usb.ventoy = false;
    logLevel = 1;
    maxGenerations = 5;
    inherit flakeRev;
    windows.partUuid = "89590b26-8a8f-4bc2-885f-3ba0241256bb";

    # EDK2 UEFI shell in the tools row (EFI/tools/shellx64.efi), for recovery.
    # Accepted trade-off: with Secure Boot off it can start the kernel with
    # init=/bin/sh while PCR 7 still unseals cryptroot - the same exposure as
    # booting a live USB (docs/BACKUP-AND-DATA-ENCRYPTION.md). Revisit when
    # Secure Boot is turned on.
    shell = true;

    # Click entries with the M6 (on its receiver) where the board firmware
    # exposes USB mice; the keyboard works regardless. Larger pointer for
    # the 4K monitor.
    mouse = {
      enable = true;
      size = 32;
    };
  };

  # Full stage only: configuration-full.nix hard-codes REPLACE-* placeholders
  # for the LUKS device and btrfs root at normal priority, so override them
  security.luksEncryption.devices.cryptroot.device = lib.mkForce "/dev/disk/by-uuid/${disks.luksUuid}";
  filesystem.btrfsLayouts.rootDevice = lib.mkForce "/dev/disk/by-uuid/${disks.btrfsUuid}";

  # SSH (22) only through the WireGuard tunnels: laptop-tunnel.nix and
  # mac-tunnel.nix open it on their own interfaces, and every authorised key is
  # limited to a tunnel address anyway. Not open on the LAN or the tailnet, so
  # if the tunnel is down, log in at the PC itself.
  security.sshDaemon.firewallInterfaces = [ ];
  networking.tailnetFirewall.allowSsh = false;

  # OpenRGB probes the SMBus (DIMM SPD EEPROMs live there) and tells us nothing
  # about the AMD board, so keep the service off on this PC. The package is
  # still installed for manual use.
  services.hardware.openrgb.enable = lib.mkForce false;

  # The full stage adds tpm2-device=auto to cryptroot. PCR 7 does not cover
  # the kernel command line, so an editable boot entry (init=/bin/sh) would
  # give a root shell on a TPM-unlocked disk. rEFInd hides its options editor
  # (hideui editor; the EFI shell above is the accepted exception); this keeps
  # systemd-boot locked too if rEFInd is turned off.
  boot.loader.systemd-boot.editor = false;
}
