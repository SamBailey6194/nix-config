# laptop-intel -> this PC over its own WireGuard tunnel (docs/LAPTOP-TUNNEL.md).
#
#   laptop-intel (thin client)  --wg-laptop, UDP 51822-->  this PC
#   10.201.0.2                                             10.201.0.1: SSH (22),
#                                                          SFTP jail (2222),
#                                                          Syncthing (22000)
#
# The laptop is a thin client: kitty + neovim over SSH here, heavy apps and the
# storage drives stay on this PC. The tunnel is separate from the phone's
# wg-home (photo-sync.nix): its own interface, port, subnet, private key and
# PSK, so a compromise of either means rotating only that one.
#
# The laptop may open only TCP 22, 2222 and 22000 on 10.201.0.1; everything
# else arriving on wg-laptop is dropped (modules/network/wireguard-home.nix).
# TCP 2222 (the jail) is accepted on wg-laptop only, also not over Tailscale.
#
# SSH: services.openssh (full stage) listens on port 22 on every interface, but
# the firewall accepts it only from the WireGuard tunnels (full.nix), and only
# keys can log in (modules/security/ssh-daemon.nix). The laptop has two keys of its own for sam-desktop, each
# authorised below once its public half is pasted in:
#   - login key (passphrase-protected): `ssh devtower` on port 22, kitty +
#     neovim. A full login, from the tunnel address only.
#   - sshfs key (no passphrase, root-only on the laptop): mounts the data
#     drive at the laptop's ~/devtower. Accepted ONLY on port 2222, where
#     sshd chroots it into /srv/laptop-sftp (just the data drive, bound at
#     /Data) with forced internal-sftp. A forced command alone is not enough:
#     unconfined SFTP as sam-desktop could write ~/.ssh/authorized_keys (or
#     ~/.zshrc, ~/.config/systemd/user/...) and turn the key into a shell.
#     In the jail it can read and write the data drive and nothing else.
# Key generation: docs/LAPTOP-TUNNEL.md, "SSH keys and the ~/devtower mount".
#
# Syncthing: only the port is opened. The phone backup window (photo-sync.nix)
# listens on 10.200.0.1 and knows only the phone, so laptop sync needs its own
# follow-up work.
{ config, lib, ... }:

let
  cfg = config.laptopTunnel;
  laptopIP = lib.head (lib.splitString "/" config.networking.wireguard-home.tunnels.laptop.peer.address);

  # The sshfs jail (see the header). Only with the data drive configured
  # (data-pair.nix: its partUuid in disks.nix), since that is all it serves.
  dataOn = (import ./disks.nix).dataPair.data.partUuid != null;
  sftpPort = 2222;
  jail = "/srv/laptop-sftp";
  jailData = "${jail}/Data";
  # Read by sshd for port 2222 only (Match LocalPort below). Not
  # users.users.sam-desktop.openssh.authorizedKeys: those land in
  # /etc/ssh/authorized_keys.d/sam-desktop, which port 22 reads, where the
  # key would get a normal unconfined session.
  jailKeysDir = "ssh/laptop-sftp-authorized-keys";
  jailOn = cfg.sshfsPublicKey != null && dataOn && config.services.openssh.enable;

  # Belt and braces inside the jail: `restrict` turns off PTY allocation,
  # agent, port and X11 forwarding and ~/.ssh/rc; command="internal-sftp"
  # refuses any shell or command ("This service allows sftp connections
  # only."), and from= limits it to the laptop's tunnel address. The chroot
  # and the per-port key file (sshd Match block below) are what actually keep
  # it away from sam-desktop's home directory.
  useIptables = !config.networking.nftables.enable;
  jailFwRemove = ''
    iptables -w -t mangle -D PREROUTING -p tcp --dport ${toString sftpPort} ! -i wg-laptop -j DROP 2>/dev/null || true
    ${lib.optionalString config.networking.enableIPv6 ''
      ip6tables -w -t mangle -D PREROUTING -p tcp --dport ${toString sftpPort} -j DROP 2>/dev/null || true
    ''}
  '';

  sshfsEntry = key: ''restrict,from="${laptopIP}",command="internal-sftp" ${key}'';

  # Tunnel only: the laptop's `devtower` alias always goes through the tunnel
  # (at home too, see docs/LAPTOP-TUNNEL.md), so the key is never offered from
  # anywhere else, and a stolen copy plus passphrase is still useless without
  # the laptop's WireGuard key. There is no password login to fall back on:
  # if the tunnel or key fails, log in at this PC.
  loginEntry = key: ''from="${laptopIP}" ${key}'';

  missing =
    lib.optional (cfg.sshLoginPublicKey == null) "sshLoginPublicKey  (login key: `ssh devtower`)"
    ++ lib.optional (cfg.sshfsPublicKey == null) "sshfsPublicKey     (sshfs key: the laptop's ~/devtower)";
in
{
  imports = [
    ../../modules/network/wireguard-home.nix
    ../../modules/hardware/usbip.nix
  ];

  options.laptopTunnel = {
    sshLoginPublicKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "ssh-ed25519 AAAA... sam-laptop@laptop-intel -> devtower";
      description = ''
        Public half of laptop-intel's passphrase-protected login key
        (secrets/ssh-devtower-login-laptop-intel.age on the laptop), authorised
        for sam-desktop from the tunnel address only. Left out while null.
      '';
    };

    sshfsPublicKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "ssh-ed25519 AAAA... root@laptop-intel sshfs -> devtower";
      description = ''
        Public half of laptop-intel's sshfs key
        (secrets/ssh-devtower-sshfs-laptop-intel.age on the laptop), authorised
        for sam-desktop on port ${toString sftpPort} only, from the tunnel
        address only, chrooted into ${jail} (the data drive at /Data) with
        forced internal-sftp. Left out while null.
      '';
    };
  };

  config = lib.mkMerge [
    {
      # laptop-intel's public SSH keys (not secret): the one-line .pub contents
      # printed during key generation (docs/LAPTOP-TUNNEL.md).
      laptopTunnel = {
        sshLoginPublicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHseY/c2uVQe7N9VXH+5nnynP/x4NVEpGDWYUMa2pE9Y sam-laptop@laptop-intel -> devtower";
        sshfsPublicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILz4IFUYc9CQEkoccdiKNbfoSkLxPDpngcT8Izebl996 root@laptop-intel sshfs -> devtower";
      };

      # USB devices plugged into the laptop, attached here while `usb-share`
      # holds an `ssh devtower` session open (docs/LAPTOP-TUNNEL.md, "USB
      # devices from the laptop (USB/IP)"). It rides on the login session's
      # SSH reverse forward to this PC's loopback (sshd: AllowTcpForwarding
      # is OpenSSH's default yes on port 22, GatewayPorts no), so the
      # wg-laptop firewall (below) needs no new port. The sshfs jail's Match
      # block (port 2222) keeps forwarding off.
      services.usbipShare.client.enable = true;

      # Login key only; the sshfs key goes to the jail's own file below.
      users.users.sam-desktop.openssh.authorizedKeys.keys =
        lib.optional (cfg.sshLoginPublicKey != null) (loginEntry cfg.sshLoginPublicKey);

      warnings =
        lib.optional (missing != [ ]) (
          "laptop-tunnel: laptop-intel's SSH key(s) are not authorised for sam-desktop yet.\n"
          + "Paste each public key line into hosts/devtower-intel/laptop-tunnel.nix:\n"
          + lib.concatMapStrings (m: "  laptopTunnel.${m}\n") missing
          + "(generated on this PC: docs/LAPTOP-TUNNEL.md, \"SSH keys and the ~/devtower\n"
          + "mount\"), then rebuild. Until then the laptop cannot use them: password login is off.\n"
        )
        ++ lib.optional (cfg.sshfsPublicKey != null && !jailOn) (
          # Name only the condition(s) that actually fail: in the staged
          # configurations it is sshd (only the full stage enables it), which
          # the old text did not tell apart from a missing data drive.
          "laptop-tunnel: the sshfs key is set but its SFTP jail (port ${toString sftpPort}) is left out:\n"
          + lib.optionalString (!config.services.openssh.enable)
            "  - services.openssh is off in this configuration (the full stage, .#devtower-intel, enables it)\n"
          + lib.optionalString (!dataOn)
            "  - the data drive is not set (dataPair.data.partUuid in hosts/devtower-intel/disks.nix)\n"
          + "The laptop's ~/devtower will not mount.\n"
        );

      networking.wireguard-home.tunnels.laptop = {
        interface = "wg-laptop";
        listenPort = 51822;
        address = "10.201.0.1/24";
        # agenix (devtowerIntelKeys), decrypted to /run/agenix/ in the full stage;
        # other stages leave wg-laptop out with a warning.
        privateKeyAge = ../../secrets/wireguard-laptop-devtower-intel-private.age;
        documentation = "docs/LAPTOP-TUNNEL.md";
        peer = {
          # laptop-intel's wg-devtower public key (not secret)
          publicKey = "qV0H5/7xT2ARiQJEjD0MjM7VbNLiTJViphLObrgorVA=";
          # Same PSK as the laptop's secrets/wireguard-devtower-laptop-intel-psk.age
          presharedKeyAge = ../../secrets/wireguard-laptop-devtower-intel-psk.age;
          address = "10.201.0.2/32";
          allowedTCPPorts = [
            22 # SSH
            sftpPort # SFTP jail for the sshfs key (below)
            22000 # Syncthing
          ];
        };
      };
    }

    # SFTP jail for the laptop's sshfs key (see the header).
    (lib.mkIf jailOn {
      # Its own port so that sshd can tell it apart before authentication: a
      # Match block can select on the port, not on which key is offered. The
      # firewall opens it only on wg-laptop (allowedTCPPorts above): an extra
      # Port line rather than services.openssh.ports, whose openFirewall would
      # open it on every interface. sshd still listens on every address, and
      # nixos-fw accepts anything from its trusted interface (lo), and
      # tailscaled's own ts-input chain accepts tailscale0, before any per-port
      # rule. tailscale.nix's tailnet allow-list now drops 2222 on tailscale0
      # too, but it is skipped when it fails to load, so the mangle rules
      # below still drop TCP 2222 that did not arrive on wg-laptop.
      #
      # mkAfter, as one string: "Port" must come before any Match line, and
      # everything after "Match" belongs to that block until the next Match, so
      # any later extraConfig must start with its own Match line.
      #
      # Port 2222 reads only the jail's key file and accepts only public keys
      # (no password, no keyboard-interactive; AllowUsers limits it to
      # sam-desktop). Port 22 never reads the jail's file, so the sshfs key is
      # refused there. ChrootDirectory needs root-owned, non-group/world-writable
      # directories all the way up (tmpfiles below); the data drive inside it
      # is sam-desktop's (NTFS-3G uid=1000), so the key can read and write it.
      services.openssh.extraConfig = lib.mkAfter ''

        # laptop-intel's sshfs key: SFTP jail (hosts/devtower-intel/laptop-tunnel.nix)
        Port ${toString sftpPort}
        Match LocalPort ${toString sftpPort}
          AllowUsers sam-desktop
          AuthorizedKeysFile /etc/${jailKeysDir}/%u
          AuthenticationMethods publickey
          PasswordAuthentication no
          KbdInteractiveAuthentication no
          ChrootDirectory ${jail}
          ForceCommand internal-sftp
          PermitTTY no
          PermitTunnel no
          PermitUserRC no
          AllowAgentForwarding no
          AllowTcpForwarding no
          AllowStreamLocalForwarding no
          X11Forwarding no
      '';

      # Port 2222 only through wg-laptop. In mangle PREROUTING, ahead of
      # nixos-fw's trusted-interface accept (the same place as wireguard-home's
      # wg-laptop chain); loopback traffic passes PREROUTING too. IPv6: the
      # tunnel is IPv4-only, so 2222 is dropped on every interface.
      networking.firewall.extraCommands = lib.mkIf useIptables ''
        ${jailFwRemove}
        iptables -w -t mangle -I PREROUTING -p tcp --dport ${toString sftpPort} ! -i wg-laptop -j DROP
        ${lib.optionalString config.networking.enableIPv6 ''
          ip6tables -w -t mangle -I PREROUTING -p tcp --dport ${toString sftpPort} -j DROP
        ''}
      '';
      networking.firewall.extraStopCommands = lib.mkIf useIptables jailFwRemove;
      warnings = lib.optional (!useIptables) (
        "laptop-tunnel: nftables is enabled, so TCP ${toString sftpPort} (the SFTP jail) is not\n"
        + "restricted to wg-laptop; lo and (with the tailnet allow-list off under nftables) tailscale0 also reach it.\n"
      );

      # A real file (mode), root-owned, as NixOS does for authorized_keys.d:
      # StrictModes rejects a key file the user could write.
      environment.etc."${jailKeysDir}/sam-desktop" = {
        mode = "0444";
        text = sshfsEntry cfg.sshfsPublicKey + "\n";
      };

      # The jail: root:root 0755 (sshd refuses a chroot any other user can
      # write), with an empty root-owned mountpoint for the data drive. The
      # sftp session starts in / and sees only Data/ (the laptop mounts /Data).
      systemd.tmpfiles.rules = [
        "d ${jail} 0755 root root -"
        "d ${jailData} 0555 root root -"
      ];

      # /mnt/data bound into the jail. An automount: the first SFTP access
      # mounts it, starting /mnt/data first if needed (depends =
      # RequiresMountsFor), so it also works after the WD was mounted by hand
      # later in the day. nofail: never part of boot. Nothing on this PC walks
      # /srv, so the drive is not read twice through here.
      fileSystems.${jailData} = {
        device = "/mnt/data";
        fsType = "none";
        depends = [ "/mnt/data" ];
        options = [
          "bind"
          "nofail"
          "x-systemd.automount"
          "x-systemd.after=systemd-tmpfiles-setup.service"
        ];
      };
    })
  ];
}
