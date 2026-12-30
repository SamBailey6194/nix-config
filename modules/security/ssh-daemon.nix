# Hardened sshd for every NixOS host (docs/SECURITY-HARDENING.md, Phase 1).
#
# What it changes from NixOS's defaults, and why:
#   - Keys only: no password or keyboard-interactive login, no root login.
#     devtower-intel's login keys are declared (laptop-tunnel.nix,
#     mac-tunnel.nix), so nothing relies on a password there.
#   - fail2ban's sshd jail (systemd journal backend; NixOS has no
#     /var/log/auth.log), with this repo's own WireGuard peers never
#     banned (the tailnet is not exempt): a laptop agent offering several keys
#     must not lock its owner out of the desktop it works on remotely.
#   - Dead-peer detection (ClientAlive*), so a laptop that drops off the
#     tunnel does not leave a session, or usb-share's reverse forward, bound
#     for hours. It is NOT an idle timeout: a live client answers every probe.
#   - Only ed25519-based host keys (no RSA or ECDSA). The ed25519 key is
#     agenix's identity on every host and the key the laptop and Mac pin; the
#     post-quantum mldsa44-ed25519 key NixOS now generates is kept.
#   - No agent forwarding: nothing here forwards an agent to these hosts, and
#     a forwarded agent lets root on the far end use every key in it.
#
# Left at OpenSSH/NixOS defaults on purpose:
#   - Ciphers, MACs and KexAlgorithms: NixOS's recommended lists are already
#     modern (chacha20/AES-GCM, EtM MACs) and include the post-quantum
#     mlkem768x25519 and sntrup761x25519 key exchanges, which a hand-written
#     list would freeze out as OpenSSH adds more.
#   - AllowTcpForwarding (yes) on port 22: usb-share's reverse forward and the
#     laptop's LocalForwards (3000/5173/8000/8443) need it. The SFTP jail on
#     devtower-intel's port 2222 turns it off in its own Match block, and
#     usbip.nix warns if it is ever refused here. GatewayPorts stays no
#     (usbip.nix asserts that).
#   - PubkeyAcceptedAlgorithms: every key here is ed25519, but a later
#     Secure Enclave (Mac, ECDSA P-256) or FIDO key would be refused by a
#     restriction that buys nothing over OpenSSH's defaults (which already
#     drop SHA-1 ssh-rsa). Restrict it per host with
#     security.sshDaemon.pubkeyAcceptedAlgorithms if wanted.
#
# Nothing here can block boot: sshd, fail2ban and the optional audit rules
# are ordinary units, and the host-key clean-up never fails activation.
{ config, lib, pkgs, options, ... }:

let
  inherit (lib) mkEnableOption mkIf mkMerge mkOption types;

  cfg = config.security.sshDaemon;

  # The key agenix decrypts with (age.identityPaths on every host) and that
  # clients pin. It must survive whatever this module does to host keys.
  agenixHostKey = "/etc/ssh/ssh_host_ed25519_key";

  hostKeyPaths = map (k: k.path) config.services.openssh.hostKeys;

  # Host key types this module never generates. Only these are ever
  # deleted, and only when no hostKeys entry still points at them; ed25519
  # and mldsa44-ed25519 are not in the list at all.
  obsoleteHostKeys = lib.filter (p: !(lib.elem p hostKeyPaths)) [
    "/etc/ssh/ssh_host_dsa_key"
    "/etc/ssh/ssh_host_ecdsa_key"
    "/etc/ssh/ssh_host_ecdsa_nistp384_key"
    "/etc/ssh/ssh_host_rsa_key"
  ];

  # This repo's own devices, which must never be banned. On devtower-intel
  # these are the wireguard-home peers that may reach SSH (laptop-intel on
  # wg-laptop, 10.201.0.2; the Mac on wg-mac, 10.202.0.2), read from their
  # tunnel definitions so they follow any renumbering. The phone (wg-home)
  # cannot reach port 22, so it is not listed. Other hosts have no such
  # tunnels and get an empty list.
  wgHomeTunnels = lib.attrByPath [ "networking" "wireguard-home" "tunnels" ] { } config;
  sshPeers = lib.mapAttrsToList (_: t: t.peer.address) (
    lib.filterAttrs (
      _: t: t.enable && lib.any (p: lib.elem p config.services.openssh.ports) t.peer.allowedTCPPorts
    ) wgHomeTunnels
  );

  # Normal users' ~/.ssh, where sshd also reads authorized_keys
  # (%h/.ssh/authorized_keys): the usual place to plant a persistent key.
  userSshDirs = lib.mapAttrsToList (_: u: "${u.home}/.ssh") (
    lib.filterAttrs (_: u: u.isNormalUser) config.users.users
  );
in
{
  imports = [
    (lib.mkRemovedOptionModule [ "security" "sshDaemon" "idleTimeout" ] ''
      ClientAliveInterval is dead-peer detection, not an idle timeout: a live
      client answers every probe and is never disconnected. Use
      security.sshDaemon.deadPeerInterval and deadPeerCount instead.
    '')
    (lib.mkRemovedOptionModule [ "security" "sshDaemon" "firewallLocalOnly" ] ''
      Its rules were appended after nixos-fw's accept for the SSH port and
      never matched. Use security.sshDaemon.firewallInterfaces instead.
    '')
  ];

  options.security.sshDaemon = {
    enable = mkEnableOption "the hardened SSH daemon (keys only, no root login, fail2ban)";

    port = mkOption {
      type = types.port;
      default = 22;
      description = ''
        SSH port. Other ports added elsewhere (devtower-intel's SFTP jail on
        2222, via extraConfig) are unaffected.
      '';
    };

    allowUsers = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Users allowed to log in over SSH; empty allows every user with an
        authorised key. A Match block's own AllowUsers (the SFTP jail's)
        overrides this for its port.
      '';
    };

    passwordAuthentication = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Allow password (and keyboard-interactive) login. Off: only keys
        declared in users.users.<name>.openssh.authorizedKeys (or a user's
        ~/.ssh/authorized_keys) can log in.
      '';
    };

    maxAuthTries = mkOption {
      type = types.ints.between 1 10;
      default = 6;
      description = ''
        Authentication attempts per connection (OpenSSH's default). Each key
        an agent offers counts as one, so a low value refuses clients whose
        agent holds several keys before the right one is tried.
      '';
    };

    deadPeerInterval = mkOption {
      type = types.ints.positive;
      default = 60;
      description = ''
        Seconds between encrypted keepalive probes (ClientAliveInterval). A
        client that misses deadPeerCount probes in a row is disconnected,
        which frees its session and forwards. Live clients answer every probe,
        so this never disconnects an idle but reachable session (sshfs and
        usb-share stay up).
      '';
    };

    deadPeerCount = mkOption {
      type = types.ints.positive;
      default = 3;
      description = "Unanswered keepalive probes before the client is treated as gone (ClientAliveCountMax).";
    };

    pubkeyAcceptedAlgorithms = mkOption {
      type = types.nullOr (types.listOf types.str);
      default = null;
      example = [
        "ssh-ed25519"
        "ssh-ed25519-cert-v01@openssh.com"
        "sk-ssh-ed25519@openssh.com"
        "sk-ssh-ed25519-cert-v01@openssh.com"
      ];
      description = ''
        Restrict the user key types sshd accepts; null keeps OpenSSH's
        defaults. Include the sk- (FIDO) and -cert variants of any type
        listed, or hardware keys and certificates are refused.
      '';
    };

    banner = mkOption {
      type = types.nullOr types.lines;
      default = null;
      description = "Text sent before authentication (sshd Banner); null sends none.";
    };

    firewallInterfaces = mkOption {
      type = types.nullOr (types.listOf types.str);
      default = null;
      example = [ "enp5s0" ];
      description = ''
        null: open the SSH port on every interface (services.openssh's
        openFirewall, as before). A list: open it only on these interfaces.
        lo is trusted by nixos-fw; tailnet peers reach SSH through
        networking.tailnetFirewall.allowSsh (modules/network/tailscale.nix),
        and wireguard-home tunnels open their own ports, so none of them need
        be listed (with allowSsh off, tailnet SSH closes). An empty list leaves the port closed except through those.
      '';
    };

    fail2ban = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Ban addresses that keep failing SSH authentication (fail2ban's sshd jail).";
      };

      maxRetry = mkOption {
        type = types.ints.positive;
        default = 5;
        description = "Failures within fail2ban's findtime (10 minutes) before an address is banned.";
      };

      bantime = mkOption {
        type = types.str;
        default = "1h";
        description = "First ban length; repeat offenders get longer bans (bantime-increment).";
      };

      ignoreIP = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = ''
          Extra addresses or CIDRs never banned, on top of loopback and
          this host's wireguard-home SSH peers. The tailnet is not exempt.
        '';
      };
    };

    audit = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Run auditd and record writes to the SSH host keys, to every normal
        user's ~/.ssh (authorized_keys) and to the system profile (a new
        NixOS generation, which is what changes sshd_config: /etc/ssh/sshd_config
        is a symlink into /etc/static, so watching it records nothing).
        Search with `ausearch -k ssh_hostkeys`, `-k ssh_userkeys` or
        `-k nixos_generation`. Adds audit=1 to the kernel command line.
      '';
    };

    removeObsoleteHostKeys = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Delete DSA, ECDSA and RSA host keys that no hostKeys entry uses, on
        activation. Never touches ${agenixHostKey} (agenix's identity) or the
        mldsa44-ed25519 key.
      '';
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion = lib.elem agenixHostKey hostKeyPaths;
          message = "security.sshDaemon: services.openssh.hostKeys must keep ${agenixHostKey}; agenix decrypts every secret with it.";
        }
        {
          assertion = !(lib.elem agenixHostKey obsoleteHostKeys);
          message = "security.sshDaemon: refusing to treat ${agenixHostKey} as an obsolete host key.";
        }
      ];

      services.openssh = {
        enable = true;
        # Only when moved: a second definition of 22 alongside NixOS's default
        # would make sshd bind the port twice.
        ports = mkIf (cfg.port != 22) [ cfg.port ];
        openFirewall = cfg.firewallInterfaces == null;

        # From NixOS's defaults, only ed25519 and (where nixpkgs generates it)
        # post-quantum mldsa44-ed25519. An allow-list, so a type nixpkgs adds
        # later (as it did ECDSA P-384) is not picked up unnoticed.
        hostKeys = lib.filter (k: lib.elem k.type [ "ed25519" "mldsa44-ed25519" ]) options.services.openssh.hostKeys.default;

        settings = {
          PasswordAuthentication = cfg.passwordAuthentication;
          KbdInteractiveAuthentication = cfg.passwordAuthentication;
          PermitRootLogin = "no";
          PermitEmptyPasswords = false;
          PubkeyAuthentication = true;
          PubkeyAcceptedAlgorithms = mkIf (cfg.pubkeyAcceptedAlgorithms != null) (
            lib.concatStringsSep "," cfg.pubkeyAcceptedAlgorithms
          );
          StrictModes = true;

          MaxAuthTries = cfg.maxAuthTries;
          # LoginGraceTime stays at OpenSSH's 120 s: the laptop's devtower key
          # has a passphrase kept in Dashlane, asked for during authentication
          # on the first connection after each laptop login, and a 30 s limit
          # cuts that off. Keys-only auth and fail2ban make a shorter one moot.

          ClientAliveInterval = cfg.deadPeerInterval;
          ClientAliveCountMax = cfg.deadPeerCount;

          # Key fingerprints in the journal, which fail2ban also reads.
          LogLevel = "VERBOSE";

          AllowAgentForwarding = false;
          X11Forwarding = false;
          PermitTunnel = false;
          PermitUserEnvironment = false;

          AllowUsers = mkIf (cfg.allowUsers != [ ]) cfg.allowUsers;
          # Interpolated to a string: nixpkgs' sshd_config writer cannot
          # serialise a derivation, only a path or string.
          Banner = mkIf (cfg.banner != null) "${pkgs.writeText "sshd-banner" cfg.banner}";
        };
      };

      networking.firewall.interfaces = mkIf (cfg.firewallInterfaces != null) (
        lib.genAttrs cfg.firewallInterfaces (_: {
          allowedTCPPorts = config.services.openssh.ports;
        })
      );
    }

    (mkIf cfg.fail2ban.enable {
      services.fail2ban = {
        enable = true;
        bantime = cfg.fail2ban.bantime;
        bantime-increment.enable = lib.mkDefault true;
        # Loopback is always in fail2ban's DEFAULT ignoreip.
        # The tailnet is not exempt: nodes shared in from other tailnets are
        # untrusted (tailscale.nix), and our own devices only use keys, whose
        # failures fail2ban does not count. List a device's 100.x address in
        # fail2ban.ignoreIP to exempt it.
        ignoreIP = sshPeers ++ cfg.fail2ban.ignoreIP;
        # nixpkgs defines the jail (port from services.openssh.ports, journal
        # backend from DEFAULT); only the threshold is ours.
        jails.sshd.settings.maxretry = cfg.fail2ban.maxRetry;
      };
    })

    (mkIf cfg.audit {
      security.auditd.enable = true;
      security.audit.enable = true;
      # auditctl -R stops at the first rule that fails, so the paths that are
      # always present come first; a home directory on a file system not yet
      # mounted when the rules load costs only the rules after it. Failing
      # rules never block boot (audit-rules-nixos is only wanted by sysinit).
      security.audit.rules =
        map (k: "-w ${k.path} -p wa -k ssh_hostkeys") config.services.openssh.hostKeys
        ++ [ "-w /nix/var/nix/profiles -p wa -k nixos_generation" ]
        ++ map (d: "-w ${d} -p wa -k ssh_userkeys") userSshDirs;
    })

    (mkIf (cfg.removeObsoleteHostKeys && obsoleteHostKeys != [ ]) {
      system.activationScripts.sshdRemoveObsoleteHostKeys = {
        deps = [ ];
        text = ''
          for key in ${lib.escapeShellArgs obsoleteHostKeys}; do
            if [ -e "$key" ] || [ -e "$key.pub" ]; then
              echo "sshd: removing unused host key $key"
              rm -f -- "$key" "$key.pub" || true
            fi
          done
        '';
      };
    })
  ]);
}
