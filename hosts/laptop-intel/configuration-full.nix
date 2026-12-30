{
  config,
  pkgs,
  inputs,
  ...
}:

{
  # FULL CONFIGURATION (laptop-intel)
  # Comprehensive configuration after all staged installations complete
  # This is the primary configuration used by .#laptop-intel

  imports = [
    # Hardware
    ./hardware-configuration.nix

    # Core modules
    ../../modules/core/base-configuration.nix
    ../../modules/core/common.nix
    ../../modules/core/nix-settings.nix
    ../../modules/storage/disk-health.nix  # smartd on every drive, smartctl/nvme, just disk-health

    # Secrets management (agenix decrypts at boot)
    ../../modules/core/secrets-laptop.nix

    # SSH configuration (per-device keys for GitHub + servers)
    ../../modules/core/ssh-config.nix

    # Hardware-specific
    ../../modules/hardware/intel-laptop.nix
    ../../modules/hardware/openrgb.nix # RGB control for keyboard/mouse

    # Desktop environment
    ../../modules/desktop/hyprland

    # Software suites
    ../../modules/software/browsers.nix
    ../../modules/software/development.nix
    # Thin client: office, creative and heavy media apps run on devtower-intel
    # (office off, no craft-apps.nix, media.nix without extras).
    ../../modules/software/communication.nix
    ../../modules/software/media.nix
    ./meeting-notes.nix # D&D session recording, transcripts and notes (room mode)

    # Network
    # Declarative Wi-Fi profiles; PSKs come from the wifi-passwords agenix
    # secret, never the Nix store.
    ../../modules/network/wifi-profiles.nix

    # Mullvad VPN with multi-hop rotation via wireguard-helper
    ../../modules/network/wireguard-mullvad.nix

    # arwyn-1 admin VPN (split tunnel, 10.100.0.0/24 only)
    ../../modules/network/wireguard-arwyn.nix

    # devtower-intel thin-client tunnel (split tunnel, 10.201.0.1/32 only)
    ../../modules/network/wireguard-devtower.nix
    # USB/IP: lend a USB device here to devtower-intel over `ssh devtower`
    ../../modules/hardware/usbip.nix

    # Tailscale: Temporary - will be replaced by Defguard + RustDesk (Syntek Infra repo)
    ../../modules/network/tailscale.nix
    ../../modules/network/remote-desktop.nix

    # Malware scanner with real-time protection
    ../../modules/security/malware-scanner.nix

    # Browser accountability posture: locked enterprise policies for Brave,
    # LibreWolf, Firefox Developer Edition, Zen + a QUIC-blocking nftables rule
    ../../modules/security/browser-policies

    # Squid accountability proxy + squid-digest (weekly adult-domain digest +
    # tamper watchers). Reproduces the browser_setup/accountability_script repos.
    ../../modules/security/squid-digest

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

    # User
    ../../modules/users/laptop.nix
  ];

  # Enable SSH to generate host keys for agenix
  services.openssh.enable = true;
  # Hardened sshd: keys only, no root login, fail2ban (never bans this
  # repo's WireGuard peers; the tailnet is not exempt). modules/security/ssh-daemon.nix
  security.sshDaemon.enable = true;
  # Nothing SSHes into the laptop: keep port 22 closed on Wi-Fi and Ethernet.
  # Tailnet peers are governed by networking.tailnetFirewall.allowSsh.
  security.sshDaemon.firewallInterfaces = [ ];
  # Conservative kernel/network sysctl hardening (modules/security/kernel-hardening.nix).
  # Keeps ptrace for your own children (1), loose rp_filter, and forwarding as the WireGuard modules set it.
  security.kernelHardening.enable = true;

  # Device identity
  networking.hostName = "laptop-intel";

  # Browser accountability policies (4 locked browsers) + QUIC firewall backstop
  services.browserPolicies.enable = true;

  # Squid accountability proxy + squid-digest digest/watchers.
  # Requires the agenix squid-digest-env secret (Gmail creds, recipient,
  # heartbeat URL) — create it with: agenix -e secrets/squid-digest-env-laptop-intel.age
  services.squidDigest = {
    enable = true;
    user = "sam-laptop";
    fromName = "Laptop Accountability";
  };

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

  # Mullvad WireGuard VPN with multi-hop rotation
  # STATUS (2026-08-18): DISABLED until the Mullvad subscription is renewed.
  # While enabled-but-down, wg-quick-mullvad0 starts on every rebuild/boot and
  # points /etc/resolv.conf at Mullvad's in-tunnel resolver, which is
  # unreachable without a live tunnel — so all DNS resolution breaks. Flip
  # `enable = true` to restore once the subscription is paid.
  #
  # The kill switch (iptables -A OUTPUT -j REJECT) blocks ALL networking if the
  # VPN can't connect, which makes the system unusable. Enable incrementally:
  #   1. First: enable = true, enableKillSwitch = false (test VPN connects)
  #   2. Then: enableKillSwitch = true (once VPN is confirmed working)
  networking.wireguard-mullvad = {
    enable = false;
    device = "laptop-intel";

    # Mullvad-assigned addresses for "sharp oyster" (laptop-intel public key).
    # Static — only change if the keypair is regenerated (don't regenerate).
    deviceAddress = "10.64.107.64/32";
    deviceAddress6 = "fc00:bbbb:bbbb:bb01::1:6b3f/128";

    # Production servers that bypass VPN (for audit trail)
    bypassIPs = [
      # "203.0.113.5"
    ];

    # Kill switch - KEEP DISABLED until VPN is confirmed working on first boot
    enableKillSwitch = false;

    # Per-app VPN routing via cgroups — every browser goes through the VPN.
    # These are the launch-command names the vpn-app wrapper wraps; verify the
    # zen / firefox-devedition binary names if a browser ever escapes the tunnel.
    cgroupApps = [
      "brave"
      "librewolf"
      "zen"
      "transmission"
    ];

    # Automatic weekly server rotation (entry → UK exit multi-hop)
    autoRotate = {
      enable = true;
      schedule = "Sun *-*-* 03:00:00";
    };

    # VPN metrics logging
    metricsLogging = {
      enable = true;
      interval = "5min";
      logFile = "/var/log/vpn-logs.txt";
    };
  };

  # arwyn-1 admin VPN — peer `sam-laptop` in i-had-dad-deployment, public key
  # Aah+npytIS/ylVDcRiV7oFOO0+mNHvNTFELHM69mil0=. The tunnel is left out (with a
  # rebuild warning) if either wireguard-arwyn-laptop-intel-*.age goes missing.
  # Outbound only: the module drops new inbound connections on wg-arwyn, ahead
  # of the Mullvad kill switch's 10.0.0.0/8 INPUT ACCEPT. The kill switch
  # already allows the outbound side (10.0.0.0/8 and UDP 51820), and wg-arwyn
  # routes its own endpoint outside mullvad0.
  networking.wireguard-arwyn = {
    enable = true;
    address = "10.100.0.7/24";
  };

  # devtower-intel thin-client tunnel (docs/LAPTOP-TUNNEL.md): kitty + neovim
  # over `ssh devtower` (10.201.0.1), heavy apps and storage on the desktop.
  # Its own keys and port (UDP 51822, wg-laptop on the desktop), separate from
  # the phone's wg-home. Left out (with a rebuild warning) until
  # wireguard-devtower-laptop-intel-{private,psk}.age and
  # wireguard-devtower-endpoint-laptop-intel.age are tracked.
  # Outbound only: new inbound connections on wg-devtower are dropped.
  networking.wireguard-devtower = {
    enable = true;
    # devtower-intel's wg-laptop public key (not secret)
    serverPublicKey = "fqowGgjjjBJUziP5+GQMHadFpLmi1+vX121SOLQVOHA=";
    # The endpoint comes from secrets/wireguard-devtower-endpoint-laptop-intel.age,
    # one line "<WAN IPv4 or DDNS name>:51822", so the home address never
    # appears in this public repo. Change it (e.g. to the DDNS name) by
    # re-encrypting that file and rebuilding. Leave `endpoint` null: a
    # literal here would be published.
    endpointFromSecret = true;
    endpointPort = 51822;
    endpoint = null;

    # `ssh devtower` uses this user's passphrase-protected login key
    # (secrets/ssh-devtower-login-laptop-intel.age, passphrase in Dashlane only).
    user = "sam-laptop";

    # The desktop's ~/Data (the encrypted WD) at ~/devtower, mounted on first
    # access over the tunnel with the root-only
    # secrets/ssh-devtower-sshfs-laptop-intel.age key, which the desktop
    # accepts only in its SFTP jail (port 2222, the data drive at /Data).
    # Both keys are left out (with a rebuild warning) until their .age files
    # are tracked.
    sshfs.enable = true;

    # Dev servers started over `ssh devtower` (or in a Zed remote project)
    # open in this laptop's browsers at the same localhost port. DDEV's
    # router listens on the desktop's 443, so DDEV sites are
    # https://<project>.ddev.site:8443 here (the desktop's mkcert CA is
    # trusted below via software.ddevCA.extraCertificates).
    localForwards = [
      { port = 3000; to = "localhost:3000"; } # Next.js, Express, Rails
      { port = 5173; to = "localhost:5173"; } # Vite
      { port = 8000; to = "localhost:8000"; } # Django, PHP built-in server
      { port = 8443; to = "localhost:443"; } # DDEV router (HTTPS)
    ];
  };

  # devtower-intel's DDEV CA, for its sites through the 8443 forward above.
  # This laptop's own CA (certs/mkcert/laptop-intel.pem, if any) stays trusted.
  software.ddevCA.extraCertificates.devtower-intel = ../../certs/mkcert/devtower-intel.pem;

  # USB devices plugged in here, used on devtower-intel: `usb-share` binds
  # one, starts usbipd (loopback only, not at boot) and opens `ssh devtower`
  # with a reverse forward the desktop attaches through; leaving that shell
  # gives the device back (docs/LAPTOP-TUNNEL.md, "USB devices from the
  # laptop (USB/IP)"). Same stage as the wg-devtower tunnel it rides on;
  # no firewall port is opened (usbipd's 3240 stays closed).
  services.usbipShare.server.enable = true;

  # luks-backup-usb / luks-header-verify: age-encrypted LUKS header backups on
  # the KEYS stick and the quarterly restore test (modules/security/luks-backup-usb.nix,
  # docs/SECURITY-HARDENING.md). Manual commands plus a reminder timer only;
  # nothing runs at boot. The device list comes from boot.initrd.luks.devices
  # and /etc/crypttab.
  security.luksBackupUsb.enable = true;

  # LUKS encryption with TPM2 auto-unlock
  # After rebuilding, run: just enroll-tpm2 <LUKS UUID from disks/hardware config>
  security.luksEncryption = {
    enable = true;
    devices.cryptroot = {
      device = "/dev/disk/by-uuid/4cf4afe8-4076-4249-b963-9d29bd918458";
      name = "cryptroot";
      allowDiscards = true; # TRIM for SSD
      fallbackToPassword = true;
      tpm2Device = "auto";
    };
  };

  # TPM2 user-space support (udev rules, tools access)
  security.tpm2 = {
    enable = true;
    abrmd.enable = true; # TPM2 access broker for concurrent access
  };

  # BTRFS subvolume layout (compression, scrub, snapper snapshots)
  # Mounts are merged with hardware-configuration.nix — /boot is preserved.
  filesystem.btrfsLayouts = {
    layout = "laptop";
    rootDevice = "/dev/disk/by-uuid/fc7428cf-f919-46b8-aaae-1a99d927aa93";
  };

  # Zram compressed swap (50% of 32GB RAM, zstd compression)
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
      sam-laptop = {
        vaultsPath = "/home/sam-laptop/vaults";
        mountPath = "/home/sam-laptop/mnt";
      };
    };
  };

  # Boot Loader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Networking
  networking.networkmanager.enable = true;

  # Time Zone & Locale
  time.timeZone = "Europe/London";
  i18n.defaultLocale = "en_GB.UTF-8";

  # Viewers only from media.nix; GIMP, Audacity, Spotify and the disc tools
  # run on devtower-intel.
  software.media.extras.enable = false;
  # LibreOffice runs on devtower-intel too (base-configuration imports office.nix).
  software.office.enable = false;

  # System packages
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

      # Claude Code Nix Package
      claude-code
    ];

  # Enable zsh
  programs.zsh.enable = true;

  # System State Version
  system.stateVersion = "24.11";
}
