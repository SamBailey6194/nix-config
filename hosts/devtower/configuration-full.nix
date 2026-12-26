{
  config,
  pkgs,
  inputs,
  ...
}:

{
  # FULL CONFIGURATION (devtower)
  # Comprehensive configuration after all staged installations complete
  # This is the primary configuration used by .#devtower

  imports = [
    # Hardware
    ./hardware-configuration.nix

    # Core modules
    ../../modules/core/base-configuration.nix
    ../../modules/core/common.nix
    ../../modules/core/nix-settings.nix
    ../../modules/storage/disk-health.nix  # smartd on every drive, smartctl/nvme, just disk-health

    # Secrets management (agenix decrypts at boot)
    # TODO: Uncomment once devtower is installed — needs its host key in
    # secrets/secrets.nix and per-device .age secrets to exist (none yet, so
    # importing this fails eval: agenix references non-existent *.age files).
    # ../../modules/core/secrets-desktop.nix

    # SSH configuration (per-device keys for GitHub + servers)
    ../../modules/core/ssh-config.nix

    # Hardware-specific
    ../../modules/hardware/amd-desktop.nix
    ../../modules/hardware/go-xlr.nix   # Go XLR audio interface
    ../../modules/hardware/openrgb.nix  # RGB keyboard/peripherals

    # Desktop environment
    ../../modules/desktop/hyprland

    # Software suites
    ../../modules/software/browsers.nix
    ../../modules/software/development.nix
    ../../modules/software/office.nix
    ../../modules/software/communication.nix
    ../../modules/software/media.nix
    ../../modules/software/creative.nix # DaVinci Resolve Studio + Blender
    ../../modules/software/craft-apps.nix # ArtCraft Craft apps (PhotoCraft, VectorCraft, ...)

    # Network
    # Declarative Wi-Fi profiles; PSKs come from the wifi-passwords agenix
    # secret, never the Nix store.
    ../../modules/network/wifi-profiles.nix

    # TODO: Uncomment when Mullvad keypairs are registered for this device
    # ../../modules/network/wireguard-mullvad.nix

    # Tailscale: Temporary - will be replaced by Defguard + RustDesk (Syntek Infra repo)
    ../../modules/network/tailscale.nix
    ../../modules/network/remote-desktop.nix

    # Malware scanner with real-time protection
    ../../modules/security/malware-scanner.nix

    # Security tools (Phase 9 - Encryption & Hardening)
    ../../modules/security/encryption-tools.nix
    ../../modules/security/folder-encryption.nix
    ../../modules/security/luks-encryption.nix
    ../../modules/security/luks-backup-usb.nix
    ../../modules/security/ssh-daemon.nix
    ../../modules/security/kernel-hardening.nix # Phase 3B: sysctl hardening
    ../../modules/security/aide.nix             # Phase 3C: file integrity (AIDE)
    ../../modules/security/vuln-scan.nix        # Phase 3D: vulnix + grype scans

    # Filesystem
    ../../modules/filesystem/btrfs-layouts.nix # BTRFS subvolume management + snapshots
    ../../modules/filesystem/zram.nix          # Compressed swap in RAM

    # Storage (HDD ZFS pool for media - runtime-configured)
    ../../modules/storage/zfs.nix

    # Browser accountability posture (locked policies + QUIC backstop)
    ../../modules/security/browser-policies
    # Squid accountability proxy + squid-digest (enabled once agenix is wired)
    ../../modules/security/squid-digest

    # User
    ../../modules/users/devtower.nix
  ];

  # Enable SSH to generate host keys for agenix
  services.openssh.enable = true;
  # Hardened sshd: keys only, no root login, fail2ban (never bans this
  # repo's WireGuard peers or the tailnet). modules/security/ssh-daemon.nix
  security.sshDaemon.enable = true;
  # Conservative kernel/network sysctl hardening (modules/security/kernel-hardening.nix).
  # Keeps ptrace for your own children (1), loose rp_filter, and forwarding as the WireGuard modules set it.
  security.kernelHardening.enable = true;

  # Device identity
  networking.hostName = "devtower";

  # Malware scanner (modules/security/malware-scanner.nix). Both services
  # are safe to leave on: nothing waits for either, so boot, greetd, sshd
  # and WireGuard are unaffected. The boot scan runs from a timer 5 minutes
  # after boot over small high-risk folders (Downloads, autostart, user
  # units, desktop files, ~/.local/bin, /tmp, /var/tmp) at idle priority
  # inside a 10-minute budget, and only alerts (desktop notification + wall).
  # The monitor watches the same persistence folders plus the top level of
  # /tmp and /var/tmp and alerts without moving files. ~/Downloads stays
  # with clamonacc (download-antivirus.nix).
  security.malwareScanner = {
    enable = true;
    realTimeMonitoring.enable = true;
    bootScan.enable = true;
  };

  # File integrity monitoring (modules/security/aide.nix, Phase 3C): AIDE
  # 15 minutes after boot and daily at idle priority; changes raise a
  # desktop notification and a wall line. Rebuilds re-baseline /etc, the ESP
  # and the Home Manager links automatically; SSH keys, sudoers, machine-id
  # and the real rc/autostart files in each home only via `just aide-accept`.
  security.aide.enable = true;

  # Phase 3D: weekly vulnix + monthly grype scans of the running system,
  # reports in /var/lib/vuln-scan, desktop alert only for new findings
  # (modules/security/vuln-scan.nix, docs/SECURITY-HARDENING.md).
  security.vulnScan.enable = true;

  # TODO: Mullvad WireGuard VPN with multi-hop rotation
  # Uncomment wireguard-mullvad.nix import above and configure once Mullvad
  # keypairs are registered for this device. Follow laptop-intel as reference.
  # IMPORTANT: Set enableKillSwitch = false initially (blocks ALL networking
  # if VPN can't connect).

  # luks-backup-usb / luks-header-verify: age-encrypted LUKS header backups on
  # the KEYS stick and the quarterly restore test (modules/security/luks-backup-usb.nix,
  # docs/SECURITY-HARDENING.md). Manual commands plus a reminder timer only;
  # nothing runs at boot. The device list comes from boot.initrd.luks.devices
  # and /etc/crypttab, so devtower-intel (which layers devtower's config) also
  # covers crypthome and cryptstore.
  security.luksBackupUsb.enable = true;

  # LUKS encryption with TPM2 auto-unlock (NVMe OS drive only)
  # After rebuilding, run: just enroll-tpm2 <LUKS UUID from disks/hardware config>
  security.luksEncryption = {
    enable = true;
    devices.cryptroot = {
      device = "/dev/disk/by-uuid/REPLACE-WITH-LUKS-PARTITION-UUID";
      name = "cryptroot";
      allowDiscards = true; # TRIM for NVMe
      fallbackToPassword = true;
      tpm2Device = "auto";
    };
  };

  # TPM2 user-space support (udev rules, tools access)
  security.tpm2 = {
    enable = true;
    abrmd.enable = true; # TPM2 access broker for concurrent access
  };

  # BTRFS subvolume layout for NVMe OS drive (no @home — home is on separate SSD)
  # Mounts are merged with hardware-configuration.nix — /boot is preserved.
  filesystem.btrfsLayouts = {
    layout = "devtower-os";
    rootDevice = "/dev/disk/by-uuid/REPLACE-WITH-BTRFS-OS-FILESYSTEM-UUID";
  };

  # ZFS pool for HDD media storage (runtime-configured via zfs-manage)
  # Pool creation: zfs-manage create-pool media /dev/sdX
  # The ZFS module provides the kernel modules and tools; pool management is runtime.

  # Zram compressed swap (50% of 64GB RAM, zstd compression)
  filesystem.zram.enable = true;

  # Encryption tool suite: cryptsetup, GnuPG + paperkey (gpg-agent with
  # curses pinentry, no SSH support - the OpenSSH agent stays in charge),
  # p7zip, gocryptfs, age and tomb. VeraCrypt stays off: cryptsetup opens
  # VeraCrypt volumes, and the veracrypt package is a long local build.
  security.encryptionTools.enable = true;

  # Per-folder encryption: vault directories for gocryptfs
  security.folderEncryption = {
    enable = true;
    users = {
      sam-desktop = {
        vaultsPath = "/home/sam-desktop/vaults";
        mountPath = "/home/sam-desktop/mnt";
      };
    };
  };

  # Browser accountability policies + QUIC firewall backstop (no secrets needed)
  services.browserPolicies.enable = true;

  # squid-digest needs the agenix squid-digest-env secret. Enable once devtower
  # is installed, its host key is in secrets/secrets.nix, secrets-desktop.nix is
  # imported, and secrets/squid-digest-env-devtower.age is created.
  # services.squidDigest = {
  #   enable = true;
  #   user = "sam-desktop";
  #   fromName = "Desktop Accountability";
  # };

  # Boot Loader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Networking
  networking.networkmanager.enable = true;

  # Time Zone & Locale
  time.timeZone = "Europe/London";
  i18n.defaultLocale = "en_GB.UTF-8";

  # System packages + creative tools (AMD GPU - full acceleration)
  environment.systemPackages =
    with pkgs;
    [
      # Core utilities
      vim
      wget
      git
      htop
      tree
      btop
      fastfetch

      # Creative tools (AMD GPU - full acceleration)
      gimp # Image editing
      inkscape # Vector graphics
      krita # Digital painting

      # Claude Code Nix Package
      claude-code
    ]
    ++ [
      # Affinity Apps (via overlay — see nix-settings.nix)
      affinity-designer
      affinity-photo
      affinity-publisher
    ];

  # Enable zsh
  programs.zsh.enable = true;

  # System State Version
  system.stateVersion = "24.11";
}
