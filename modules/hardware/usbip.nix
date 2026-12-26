# USB/IP: a USB device plugged into one machine (the server, laptop-intel)
# used on another (the client, devtower-intel) while working through
# `ssh devtower` (docs/LAPTOP-TUNNEL.md, "USB devices from the laptop
# (USB/IP)").
#
#   laptop-intel                                       devtower-intel
#   usbip bind -b <busid>  (usbip-host takes it)
#   usbipd 127.0.0.1:3240 <── ssh -R 127.0.0.1:33240:127.0.0.1:3240 ──  127.0.0.1:33240
#                             (SSH, TCP 22, inside wg-devtower)         usbip attach (vhci-hcd)
#
# No firewall port is opened anywhere: the only path to usbipd is the SSH
# reverse forward, which the desktop's sshd binds to its loopback
# (GatewayPorts no). usbipd itself has no listen-address option and binds
# every interface, and lo (plus tailscaled's ts-input chain for tailscale0,
# if the tailnet allow-list in tailscale.nix is off) is accepted ahead of any
# per-port rule, so its unit is also fenced with IPAddressDeny=any /
# IPAddressAllow=localhost (eBPF on the unit's cgroup): only loopback peers
# reach it whatever the firewall or interface. It runs only while
# `usb-share` is sharing something (started and stopped by it, not at boot).
#
# nixpkgs has no NixOS module for usbip (only the kernelPackages.usbip tool),
# hence this one. The tool must match the running kernel, so it comes from
# config.boot.kernelPackages.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.usbipShare;
  usbip = config.boot.kernelPackages.usbip;
  tools = pkgs.callPackage ../../pkgs/usb-share.nix {
    inherit usbip;
    inherit (cfg.server) sshHost usbipdPort forwardPort;
  };
  sshd = config.services.openssh.settings;
in
{
  options.services.usbipShare = {
    server = {
      enable = lib.mkEnableOption ''
        exporting local USB devices over USB/IP with `usb-share` (usbip-host,
        an on-demand loopback-only usbipd, and the usb-share command)
      '';

      sshHost = lib.mkOption {
        type = lib.types.str;
        default = "devtower";
        description = "ssh alias of the machine that gets the device (it needs services.usbipShare.client)";
      };

      usbipdPort = lib.mkOption {
        type = lib.types.port;
        default = 3240;
        description = ''
          usbipd's TCP port on this machine. Never opened in the firewall: only
          loopback peers (the SSH reverse forward) may connect.
        '';
      };

      forwardPort = lib.mkOption {
        type = lib.types.port;
        default = 33240;
        description = ''
          First loopback port tried on the client for the reverse forward
          (the next nine are tried if it is taken, e.g. by a second usb-share).
          Unprivileged, so no root is needed on the client to bind it.
        '';
      };
    };

    client = {
      enable = lib.mkEnableOption ''
        attaching USB devices shared by `usb-share` (vhci-hcd and the
        usb-remote command)
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.server.enable || cfg.client.enable) {
      # The same tool on both ends: usbip --help, usbip list/port by hand.
      environment.systemPackages = [ tools usbip ];
    })

    (lib.mkIf cfg.server.enable {
      # Loaded at boot: harmless (it claims only devices `usbip bind` hands
      # it) and lets usb-share bind without a modprobe step.
      boot.kernelModules = [ "usbip-host" ];

      systemd.services.usbipd = {
        description = "USB/IP server for usb-share (loopback only)";
        after = [ "network.target" ];
        # No wantedBy: started by usb-share, stopped once nothing is bound.
        serviceConfig = {
          # IPv4 only: the forward targets 127.0.0.1, so ::1 is not needed.
          ExecStart = "${usbip}/bin/usbipd -4 --tcp-port ${toString cfg.server.usbipdPort}";
          Restart = "on-failure";
          # The real fence (see the header): drops traffic from or to any
          # non-loopback address on this unit's sockets, including
          # tailscale0 and this machine's own LAN address.
          IPAddressAllow = "localhost";
          IPAddressDeny = "any";
          # usbipd needs root and write access to /sys (usbip_sockfd); keep the
          # rest of the filesystem read-only and out of /home.
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
          RestrictAddressFamilies = [ "AF_INET" "AF_UNIX" "AF_NETLINK" ];
        };
      };

      assertions = [
        {
          assertion = !(lib.elem cfg.server.usbipdPort config.networking.firewall.allowedTCPPorts);
          message = "services.usbipShare: usbipd's port ${toString cfg.server.usbipdPort} must stay closed in the firewall; it is reached only through the SSH reverse forward.";
        }
      ];
    })

    (lib.mkIf cfg.client.enable {
      # Loaded at boot so an attach works without a modprobe step.
      boot.kernelModules = [ "vhci-hcd" ];

      # The reverse forward needs remote forwarding, and must stay on loopback:
      # with GatewayPorts on, anyone who can reach this machine could talk to
      # the laptop's usbipd (and attach the device) while a share is open.
      assertions = [
        {
          assertion = !config.services.openssh.enable || lib.elem (sshd.GatewayPorts or "no") [ "no" null ];
          message = "services.usbipShare.client: services.openssh.settings.GatewayPorts must stay \"no\", or usb-share's reverse forward would be reachable from other machines.";
        }
      ];
      # A warning, not an assertion: this only sees services.openssh.settings.
      # A Match block or a forwarding option in services.openssh.extraConfig
      # (free text, order-dependent, possibly per user) cannot be inspected
      # reliably here, so a clean evaluation does not prove forwarding works;
      # the VM test (tests/usbip.nix) does.
      warnings =
        lib.optional
          (config.services.openssh.enable && lib.elem (sshd.AllowTcpForwarding or null) [ false "no" "local" ])
          "services.usbipShare.client: sshd's AllowTcpForwarding refuses remote forwards, so usb-share cannot reach this machine."
        ++ lib.optional
          (config.services.openssh.enable && lib.elem (sshd.DisableForwarding or null) [ true "yes" ])
          "services.usbipShare.client: sshd's DisableForwarding turns off all forwarding, so usb-share cannot reach this machine.";
    })
  ];
}
