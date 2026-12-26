{ config, pkgs, lib, ... }:

# Tailscale VPN for secure mesh networking (security Phase 3E: restricted)
#
# Used outbound: Remmina reaches client computers over the tailnet
# (docs/TAILSCALE-REMMINA-SETUP.md). Replies to those connections are
# established traffic and always come back. Inbound, a tailnet peer may now
# reach only:
#
#   - the ports the NixOS firewall opens on every interface (for example SSH
#     through services.openssh.openFirewall),
#   - the ports opened on tailscale0 itself (networking.firewall.interfaces
#     .tailscale0, e.g. VNC 5900 from remote-desktop.nix, and the options
#     below: SSH by default),
#   - ICMP (ping only if networking.firewall.allowPing).
#
# Everything else from tailscale0 is dropped. Before this, tailscale0 was in
# trustedInterfaces, so every peer on the tailnet (including shared-in nodes)
# reached every listening port bound to 0.0.0.0 (devtower-intel's SFTP jail
# on 2222 needed its own mangle rule for exactly that reason).
#
# Why not just drop trustedInterfaces: tailscaled (netfilter mode "on", its
# default) inserts `-j ts-input` at position 1 of filter/INPUT whenever it
# starts, and ts-input ends with `-i tailscale0 -j ACCEPT`
# (util/linuxfw/iptables_runner.go, addBase4). So tailnet traffic is accepted
# before nixos-fw ever sees it, whatever nixos-fw says. The allow-list is
# therefore enforced one step earlier, in mangle PREROUTING (after conntrack,
# before any filter chain), the same place hosts/devtower-intel/laptop-tunnel.nix
# fences the SFTP jail. Packets the list allows carry on to ts-input (or to
# nixos-fw's tailscale0 rules if tailscaled runs with --netfilter-mode
# nodivert/off), so the result is what nixos-fw alone would allow.
#
# Fail-open by design: if any rule cannot be added, the chain is not hooked
# in and tailscale0 behaves as before (a message goes to the firewall unit's
# log). A broken rule must never make firewall.service fail, because a failed
# start or reload leaves the firewall stopped. Only tailscale0 is ever
# matched; LAN, wg-laptop, wg-home and Mullvad traffic never enters the chain.
#
# Not covered: Taildrop receive and other peerAPI features (peers dial a
# random port on this node's tailnet address, now dropped; sending still
# works). Forwarded traffic (subnet router / exit node) is not matched either,
# only packets addressed to this host. The chain runs in mangle PREROUTING,
# before docker/podman DNAT, so container ports published on the host are
# dropped for tailnet peers too: list them in allowedTCPPorts to reach them.

let
  cfg = config.networking.tailnetFirewall;
  fw = config.networking.firewall;
  iface = config.services.tailscale.interfaceName;

  useIptables = !config.networking.nftables.enable;

  # What nixos-fw would accept on tailscale0: the global ("default") lists
  # plus the tailscale0 ones. allInterfaces already merges both sources and
  # applies the port-list canonicalisation.
  ifaceCfgs = [ fw.allInterfaces.default ] ++ lib.optional (fw.allInterfaces ? ${iface}) fw.allInterfaces.${iface};
  collect = attr: lib.unique (lib.concatMap (c: c.${attr} or [ ]) ifaceCfgs);
  tcpPorts = collect "allowedTCPPorts";
  udpPorts = collect "allowedUDPPorts";
  tcpRanges = collect "allowedTCPPortRanges";
  udpRanges = collect "allowedUDPPortRanges";
  rangeArg = r: "${toString r.from}:${toString r.to}";

  chain = "nixos-tailnet-in";

  # Every command ends in `|| ok=0`, so a failure is recorded instead of
  # tripping the firewall script's `sh -e`.
  rules = cmd: icmp: icmpEcho: ''
    ${cmd} -t mangle -N ${chain} || ok=0
    ${cmd} -t mangle -A ${chain} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN || ok=0
    ${lib.optionalString (!fw.allowPing) ''
      ${cmd} -t mangle -A ${chain} -p ${icmp} ${icmpEcho} -j DROP || ok=0
    ''}
    ${cmd} -t mangle -A ${chain} -p ${icmp} -j RETURN || ok=0
    ${lib.concatMapStrings (p: ''
      ${cmd} -t mangle -A ${chain} -p tcp --dport ${toString p} -j RETURN || ok=0
    '') tcpPorts}
    ${lib.concatMapStrings (r: ''
      ${cmd} -t mangle -A ${chain} -p tcp --dport ${rangeArg r} -j RETURN || ok=0
    '') tcpRanges}
    ${lib.concatMapStrings (p: ''
      ${cmd} -t mangle -A ${chain} -p udp --dport ${toString p} -j RETURN || ok=0
    '') udpPorts}
    ${lib.concatMapStrings (r: ''
      ${cmd} -t mangle -A ${chain} -p udp --dport ${rangeArg r} -j RETURN || ok=0
    '') udpRanges}
    ${cmd} -t mangle -A ${chain} -j DROP || ok=0
  '';

  hook = cmd: "${cmd} -w -t mangle -I PREROUTING -i ${iface} -m addrtype --dst-type LOCAL -j ${chain}";

  remove = cmd: ''
    ${cmd} -w -t mangle -D PREROUTING -i ${iface} -m addrtype --dst-type LOCAL -j ${chain} 2>/dev/null || true
    ${cmd} -w -t mangle -F ${chain} 2>/dev/null || true
    ${cmd} -w -t mangle -X ${chain} 2>/dev/null || true
  '';

  families =
    [
      {
        cmd = "iptables";
        icmp = "icmp";
        echo = "--icmp-type echo-request";
      }
    ]
    ++ lib.optional config.networking.enableIPv6 {
      cmd = "ip6tables";
      icmp = "ipv6-icmp";
      echo = "--icmpv6-type echo-request";
    };

  removeAll = lib.concatMapStrings (f: remove f.cmd) families;

  # Build each family's chain; hook it into PREROUTING only if every rule of
  # that family went in.
  setupAll = lib.concatMapStrings (f: ''
    ok=1
    ${rules "${f.cmd} -w" f.icmp f.echo}
    if [ "$ok" = 1 ]; then
      ${hook f.cmd} || echo "tailscale: could not hook ${chain} (${f.cmd}); tailscale0 left unrestricted" >&2
    else
      echo "tailscale: building ${chain} (${f.cmd}) failed; tailscale0 left unrestricted" >&2
      ${remove f.cmd}
    fi
  '') families;
in
{
  options.networking.tailnetFirewall = {
    enforce = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Restrict inbound traffic from tailnet peers to the ports the NixOS
        firewall allows (globally or on tailscale0). When false, tailscaled's
        own rules accept everything arriving on tailscale0, as before.
      '';
    };

    allowSsh = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Keep the SSH daemon's ports reachable from tailnet peers even if a host
        stops opening them globally (services.openssh.openFirewall = false).
      '';
    };

    allowedTCPPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      example = [ 3389 ];
      description = "Extra TCP ports tailnet peers may reach on this host.";
    };

    allowedUDPPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      description = "Extra UDP ports tailnet peers may reach on this host.";
    };
  };

  config = {
    services.tailscale = {
      enable = true;

      # Use Mullvad exit nodes when available (optional)
      # useRoutingFeatures = "both";  # Enable subnet routing and exit nodes
    };

    networking.firewall = {
      # tailscale0 is deliberately NOT in trustedInterfaces (see the header).
      interfaces.${iface} = {
        allowedTCPPorts =
          cfg.allowedTCPPorts
          ++ lib.optionals (cfg.allowSsh && config.services.openssh.enable) config.services.openssh.ports;
        allowedUDPPorts = cfg.allowedUDPPorts;
      };

      # WireGuard transport for direct peer connections (arrives on the
      # physical interface, not tailscale0). Tailscale default: 41641.
      allowedUDPPorts = [ config.services.tailscale.port ];

      # Tailscale's replies can arrive on a different interface from the one
      # the route points at; strict reverse-path filtering would drop them.
      checkReversePath = "loose";

      extraCommands = lib.mkIf (cfg.enforce && useIptables) ''
        # tailnet allow-list (modules/network/tailscale.nix)
        ${removeAll}
        ${setupAll}
      '';
      extraStopCommands = lib.mkIf (cfg.enforce && useIptables) removeAll;
    };

    warnings =
      lib.optional (cfg.enforce && !useIptables) (
        "tailscale.nix: nftables is enabled, so the tailnet allow-list is not enforced;\n"
        + "tailscaled's own rules accept everything arriving on ${iface}.\n"
      )
      ++ lib.optional (cfg.enforce && lib.elem iface fw.trustedInterfaces) (
        "tailscale.nix: ${iface} is in networking.firewall.trustedInterfaces, but the tailnet\n"
        + "allow-list still drops ports that are not opened explicitly.\n"
      );

    # Ensure Tailscale starts after network is ready
    systemd.services.tailscaled = {
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
    };

    # Environment packages for Tailscale CLI
    environment.systemPackages = with pkgs; [
      tailscale  # CLI tool for managing Tailscale
    ];
  };
}
