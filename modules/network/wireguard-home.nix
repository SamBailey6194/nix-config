{
  config,
  options,
  lib,
  pkgs,
  ...
}:

# Home WireGuard server (independent tunnels, one peer each)
#
# Small WireGuard endpoints on this machine so single devices can reach it from
# anywhere (home Wi-Fi, mobile data, other networks) without exposing anything
# else. Each tunnel under networking.wireguard-home.tunnels.<name> is fully
# separate: its own interface, UDP port, subnet, private key and PSK, so a
# leaked key means rotating that one tunnel only. Each has exactly one peer,
# and the only thing that peer may open through the tunnel is
# peer.allowedTCPPorts on this end's tunnel address.
#
# Current tunnels (host files):
#   phone   wg-home    UDP 51821  Syncthing only     (hosts/devtower-intel/photo-sync.nix,
#                                                     docs/PHONE-PHOTO-SYNC.md)
#   laptop  wg-laptop  UDP 51822  SSH + Syncthing    (hosts/devtower-intel/laptop-tunnel.nix,
#                                                     docs/LAPTOP-TUNNEL.md)
#
# Keys are agenix secrets (secrets/*.age, the same model as
# wireguard-arwyn.nix), decrypted at activation to /run/agenix/<name>, root
# 0400:
#   privateKeyAge          this end's private key for the tunnel (wg genkey)
#   peer.presharedKeyAge   PSK shared with the peer             (wg genpsk)
# privateKeyFile / peer.presharedKeyFile are optional root-only runtime files
# that override the .age file when set. The peer's PUBLIC key is not secret and
# is set as peer.publicKey.
#
# A tunnel is left out, with a rebuild warning saying what to do, while
# peer.publicKey or a private key is unset, while one of its .age files is
# missing or not git-tracked (flakes only see tracked files), or while this
# stage has no agenix identity (age.identityPaths, set by the full stage).
# Re-encrypting a .age file restarts the tunnel on the next switch
# (restartTriggers hash the encrypted files). If a key file is not on disk at
# boot, the units are skipped (ConditionPathExists) rather than failed.
#
# Reaching a tunnel from outside needs a router UDP port forward of its
# listenPort to this machine (and dynamic DNS if the public IP changes).
# Nothing here assumes that exists; without it the tunnel only works on the
# home LAN.
#
# Firewall: iptables backend only (this host; networking.nftables is off).
#   - each listenPort/UDP is opened on every interface (WireGuard answers
#     nothing without a valid key, so the port is silent to scanners)
#   - tunnel interfaces are NOT trusted: in mangle PREROUTING (ahead of filter
#     INPUT/FORWARD, Docker's DNAT and Tailscale's chains) everything arriving
#     on one is dropped except replies and new TCP connections from its peer to
#     this end's address on peer.allowedTCPPorts
#   - with Mullvad, a separate nft table per tunnel marks its traffic as
#     excluded (split-tunnel marks) so Mullvad's own firewall lets it through

with lib;

let
  cfg = config.networking.wireguard-home;

  # "10.200.0.1/24" -> "10.200.0.1"; "10.200.0.2/32" -> "10.200.0.2"
  hostOf = cidr: head (splitString "/" cidr);

  # "10.200.0.1/24" -> "10.200.0.0/24" (only /24 and /32 are needed here)
  subnetOf =
    cidr:
    let
      parts = splitString "/" cidr;
      octets = splitString "." (head parts);
      len = last parts;
    in
    if len == "24" then "${concatStringsSep "." (take 3 octets)}.0/24" else "${head parts}/${len}";

  # Mullvad (talpid-core firewall/linux.rs): connections with ct mark 0xf41
  # are accepted by its input/output/forward chains (priority 0), and packets
  # carrying meta mark 0x6d6f6c65 skip its "not fwmark ... lookup 1836018789"
  # policy route. Marking at priority -100 runs before Mullvad's filter
  # chains. Incoming connections need the input hook too: the peers dial in.
  stMark = "0x00000f41";
  fwMark = "0x6d6f6c65";

  # agenix is imported by every stage that uses this module, but only the full
  # stage gives it an identity to decrypt with (age.identityPaths, from
  # services.openssh or hosts/devtower-intel/secrets.nix).
  agenixUsable = options ? age && config.age.identityPaths != [ ];

  # One key: a runtime file overrides the .age file. `secret` is the
  # age.secrets entry to declare (null for a runtime file).
  keySource =
    runtime: ageFile:
    if runtime != null then
      {
        path = runtime;
        secret = null;
        problems = [ ];
      }
    else if ageFile == null then
      null
    else
      let
        fileName = baseNameOf (toString ageFile);
        name = removeSuffix ".age" fileName;
        present = builtins.pathExists ageFile;
      in
      {
        path = if agenixUsable then config.age.secrets.${name}.path else "/run/agenix/${name}";
        secret = {
          inherit name;
          file = ageFile;
        };
        # Flakes only see git-tracked files, so an encrypted-but-unstaged
        # secret counts as missing here too.
        problems = optional (!present) ''
          secrets/${fileName} is missing or not git-tracked. If it exists: git add secrets/${fileName}
              Otherwise create it from the repo root (key on tmpfs; piped input skips the editor):
                TMPDIR=$XDG_RUNTIME_DIR just edit-secret ${name} < <key file>
                git add secrets/${fileName}'';
      };

  ipt = "iptables -w";
  ip6t = "ip6tables -w";

  # Everything derived from one tunnel definition. Names come from the
  # interface, so wg-home keeps the chain, nft table and unit names it has
  # always had (wg-home-pre, wg_home_mullvad_bypass, wg-home-mullvad-bypass).
  mkTunnel =
    name: t:
    let
      iface = t.interface;
      peerName = name;
      serverIP = hostOf t.address;
      peerIP = hostOf t.peer.address;
      subnet = subnetOf t.address;

      privateKey = keySource t.privateKeyFile t.privateKeyAge;
      psk = keySource t.peer.presharedKeyFile t.peer.presharedKeyAge;
      keys = filter (k: k != null) [
        privateKey
        psk
      ];

      missing =
        optional (t.peer.publicKey == null) "peer.publicKey (the ${name}'s WireGuard public key)"
        ++ optional (privateKey == null) "privateKeyAge (this machine's private key for ${iface})"
        ++ concatMap (k: k.problems) keys
        ++ optional (
          secrets != [ ] && !agenixUsable
        ) "agenix cannot decrypt in this stage (age.identityPaths is empty; the full stage sets it)";
      seeDocs = optionalString (t.documentation != null) "See ${t.documentation}, then rebuild.";
      configured = missing == [ ];

      keyFiles = map (k: k.path) keys;
      secrets = filter (s: s != null) (map (k: k.secret) keys);
      # Hash the encrypted files, not their paths: the paths sit in the
      # whole-flake source, which changes on every commit.
      triggers = map (s: builtins.hashFile "sha256" s.file) secrets;

      bypassTable = "${replaceStrings [ "-" ] [ "_" ] iface}_mullvad_bypass";
      bypassService = "${iface}-mullvad-bypass";
      bypassRules = pkgs.writeText "${iface}-mullvad-bypass.nft" ''
        table inet ${bypassTable}
        delete table inet ${bypassTable}
        table inet ${bypassTable} {
          chain input {
            type filter hook input priority -100; policy accept;
            # Encrypted WireGuard from the ${name}, on the physical interface.
            udp dport ${toString t.listenPort} ct mark set ${stMark} meta mark set ${fwMark}
            # Decrypted traffic from the ${name} (the iptables mangle rules have
            # already dropped anything other than the allowed ports and replies).
            iifname "${iface}" ip saddr ${subnet} ct mark set ${stMark} meta mark set ${fwMark}
          }
          chain output {
            type route hook output priority -100; policy accept;
            # WireGuard's own packets to the ${name} (handshake replies, data). They
            # already carry fwMark from the interface's socket mark, which ordinary
            # unprivileged sockets cannot set, so another program that happened to
            # use this port could not slip out past Mullvad.
            udp sport ${toString t.listenPort} meta mark ${fwMark} ct mark set ${stMark}
            # Traffic to the ${name} inside the tunnel.
            oifname "${iface}" ip daddr ${subnet} ct mark set ${stMark} meta mark set ${fwMark}
          }
        }
      '';

      chain = "${iface}-pre";
      allowRules = concatMapStrings (port: ''
        ${ipt} -t mangle -A ${chain} -s ${peerIP}/32 -d ${serverIP}/32 -p tcp --dport ${toString port} -m conntrack --ctstate NEW -j RETURN
      '') t.peer.allowedTCPPorts;
      removeRules = ''
        ${ipt} -t mangle -D PREROUTING -i ${iface} -j ${chain} 2>/dev/null || true
        ${ipt} -t mangle -F ${chain} 2>/dev/null || true
        ${ipt} -t mangle -X ${chain} 2>/dev/null || true
        ${optionalString config.networking.enableIPv6 ''
          ${ip6t} -t mangle -D PREROUTING -i ${iface} -j DROP 2>/dev/null || true
        ''}
      '';
      addRules = ''
        ${removeRules}
        ${ipt} -t mangle -N ${chain}
        ${ipt} -t mangle -A ${chain} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
        ${allowRules}
        ${ipt} -t mangle -A ${chain} -j DROP
        ${ipt} -t mangle -I PREROUTING -i ${iface} -j ${chain}
        ${optionalString config.networking.enableIPv6 ''
          ${ip6t} -t mangle -I PREROUTING -i ${iface} -j DROP
        ''}
      '';
    in
    {
      inherit
        name
        t
        iface
        peerName
        missing
        seeDocs
        configured
        privateKey
        psk
        keyFiles
        secrets
        triggers
        bypassTable
        bypassService
        bypassRules
        addRules
        removeRules
        ;
    };

  tunnels = mapAttrsToList mkTunnel (filterAttrs (_: t: t.enable) cfg.tunnels);
  configuredTunnels = filter (x: x.configured) tunnels;
  anyConfigured = configuredTunnels != [ ];
  useIptables = !config.networking.nftables.enable;

  tunnelModule =
    { name, ... }:
    {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Whether to set up this tunnel.";
        };

        interface = mkOption {
          type = types.str;
          default = "wg-${name}";
          defaultText = literalExpression ''"wg-''${name}"'';
          description = "WireGuard interface name (also names its iptables chain, nft table and bypass unit).";
        };

        listenPort = mkOption {
          type = types.port;
          example = 51821;
          description = "UDP port this tunnel listens on (51820 is left to the arwyn client tunnel). The router forwards this port here.";
        };

        address = mkOption {
          type = types.str;
          example = "10.200.0.1/24";
          description = "This machine's tunnel address (CIDR). Only /24 or /32 prefixes are supported.";
        };

        privateKeyAge = mkOption {
          type = types.nullOr types.path;
          default = null;
          example = literalExpression "../../secrets/wireguard-home-devtower-intel-private.age";
          description = ''
            agenix file with this machine's private key for this tunnel (wg genkey),
            decrypted to /run/agenix/<file name without .age>, root 0400. The tunnel
            is left out (with a warning) while the file is missing or untracked.
          '';
        };

        privateKeyFile = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "/root/wg-keys/home-private.key";
          description = "Optional root-only runtime private key file; overrides privateKeyAge. Never a Nix path.";
        };

        documentation = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "docs/PHONE-PHOTO-SYNC.md";
          description = "Setup guide named in this tunnel's rebuild warnings (none if null).";
        };

        mullvadBypass = mkOption {
          type = types.bool;
          default = config.services.mullvad-vpn.enable;
          defaultText = literalExpression "config.services.mullvad-vpn.enable";
          description = "Mark the tunnel's traffic as excluded from Mullvad so its firewall and routing leave it alone.";
        };

        peer = {
          publicKey = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=";
            description = "The peer's WireGuard public key. The interface is left out while this is null.";
          };

          presharedKeyAge = mkOption {
            type = types.nullOr types.path;
            default = null;
            example = literalExpression "../../secrets/wireguard-home-devtower-intel-phone-psk.age";
            description = "agenix file with the PSK shared with the peer (wg genpsk); null (and no presharedKeyFile) for no PSK.";
          };

          presharedKeyFile = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "/root/wg-keys/home-phone-psk.key";
            description = "Optional root-only runtime PSK file; overrides presharedKeyAge.";
          };

          address = mkOption {
            type = types.str;
            example = "10.200.0.2/32";
            description = "The peer's tunnel address; WireGuard only accepts packets from it with this source.";
          };

          allowedTCPPorts = mkOption {
            type = types.listOf types.port;
            default = [ ];
            example = [ 22000 ];
            description = "TCP ports the peer may open on this machine's tunnel address. Everything else from the tunnel is dropped.";
          };
        };
      };
    };
in
{
  imports =
    [
      (mkRemovedOptionModule [ "networking" "wireguard-home" "enable" ] "Define networking.wireguard-home.tunnels.<name> instead (each tunnel is enabled by default).")
    ]
    ++ map
      (opt: mkRemovedOptionModule [ "networking" "wireguard-home" opt ] "Use networking.wireguard-home.tunnels.<name> (the phone is tunnels.phone).")
      [
        "interface"
        "listenPort"
        "address"
        "privateKeyFile"
        "phonePublicKey"
        "phonePresharedKeyFile"
        "phoneAddress"
        "phoneAllowedTCPPorts"
        "mullvadBypass"
      ];

  options.networking.wireguard-home.tunnels = mkOption {
    type = types.attrsOf (types.submodule tunnelModule);
    default = { };
    description = "Independent home WireGuard tunnels, each with exactly one peer.";
  };

  # Per-option attribute sets keyed by interface/unit name rather than one
  # mkMerge over the tunnel list: the list itself depends on config, so it
  # cannot decide which top-level options this module defines.
  config = mkIf (tunnels != [ ]) (
    {
      assertions =
        let
          dup =
            f:
            let
              xs = map f tunnels;
            in
            length xs != length (unique xs);
        in
        [
          {
            assertion = !dup (x: x.iface);
            message = "networking.wireguard-home: two tunnels use the same interface.";
          }
          {
            assertion = !dup (x: x.t.listenPort);
            message = "networking.wireguard-home: two tunnels use the same listenPort.";
          }
          {
            assertion = !dup (x: subnetOf x.t.address);
            message = "networking.wireguard-home: two tunnels share a subnet.";
          }
        ]
        # subnetOf and the nft/iptables rules only understand these prefixes.
        ++ concatMap (x: [
          {
            assertion = builtins.match "[0-9]+(\\.[0-9]+){3}/(24|32)" x.t.address != null;
            message = "networking.wireguard-home.tunnels.${x.name}.address must be an IPv4 /24 or /32 (got ${x.t.address}).";
          }
          {
            assertion = builtins.match "[0-9]+(\\.[0-9]+){3}/32" x.t.peer.address != null;
            message = "networking.wireguard-home.tunnels.${x.name}.peer.address must be an IPv4 /32 (got ${x.t.peer.address}).";
          }
        ]) tunnels;

      warnings = concatMap (
        x:
        optional (!x.configured) ''
          networking.wireguard-home.tunnels.${x.name}: ${x.iface} is NOT configured; missing:
          ${concatMapStrings (m: "  - ${m}\n") x.missing}${x.seeDocs}
        ''
        ++ optional (x.configured && !useIptables) ''
          networking.wireguard-home.tunnels.${x.name}: nftables is enabled, so the iptables
          rules that restrict ${x.iface} to TCP ${concatMapStringsSep ", " toString x.t.peer.allowedTCPPorts} are not applied.
          Do not use the tunnel until equivalent nftables rules exist.
        ''
      ) tunnels;

      environment.systemPackages = mkIf anyConfigured [ pkgs.wireguard-tools ];

      networking.wireguard.interfaces = listToAttrs (
        map (
          x:
          nameValuePair x.iface {
            ips = [ x.t.address ];
            inherit (x.t) listenPort;
            privateKeyFile = x.privateKey.path;
            # WireGuard's outer packets carry Mullvad's exclusion mark, so they are
            # routed by the main table (out of the LAN interface) instead of into
            # mullvad's tunnel - the same trick Mullvad uses for its own tunnel.
            fwMark = mkIf x.t.mullvadBypass fwMark;
            peers = [
              {
                name = x.peerName;
                inherit (x.t.peer) publicKey;
                presharedKeyFile = if x.psk == null then null else x.psk.path;
                allowedIPs = [ x.t.peer.address ];
                # No endpoint: the peer roams and always dials in; WireGuard
                # learns its current address from each authenticated packet.
              }
            ];
          }
        ) configuredTunnels
      );

      systemd.services = listToAttrs (
        concatMap (
          x:
          [
            # Skip, not fail, while a key file is missing (e.g. agenix could not
            # decrypt it). The peer unit needs the same condition: a skipped
            # Requires= does not stop it. Unit text only names /run/agenix paths,
            # so re-encrypting a key restarts both units via restartTriggers (a
            # restart of the interface unit also restarts the peer unit, which
            # Requires= it).
            (nameValuePair "wireguard-${x.iface}" {
              unitConfig.ConditionPathExists = x.keyFiles;
              restartTriggers = x.triggers;
            })
            (nameValuePair "wireguard-${x.iface}-peer-${x.peerName}" {
              unitConfig.ConditionPathExists = x.keyFiles;
              restartTriggers = x.triggers;
            })
          ]
          # The exclusion only exists while the tunnel is up and holds its
          # listenPort: started with it, stopped (table deleted) with it, skipped
          # with it. Load order relative to mullvad-daemon does not matter: the
          # tables are independent and nft hook priorities decide which runs
          # first.
          ++ optional x.t.mullvadBypass (
            nameValuePair x.bypassService {
              description = "Exclude the ${x.iface} WireGuard tunnel (${x.name}) from Mullvad";
              wantedBy = [ "wireguard-${x.iface}.service" ];
              bindsTo = [ "wireguard-${x.iface}.service" ];
              partOf = [ "wireguard-${x.iface}.service" ];
              after = [ "wireguard-${x.iface}.service" ];
              unitConfig.ConditionPathExists = x.keyFiles;
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = "${pkgs.nftables}/bin/nft -f ${x.bypassRules}";
                ExecStop = "${pkgs.nftables}/bin/nft delete table inet ${x.bypassTable}";
              };
            }
          )
        ) configuredTunnels
      );

      networking.firewall.allowedUDPPorts = map (x: x.t.listenPort) configuredTunnels;

      # Every listenPort is inside the kernel's ephemeral range (32768-60999).
      # Reserve them so no outgoing socket (wg-arwyn, DNS, QUIC, ...) is ever
      # given one by chance: that would stop the tunnel binding it, and with
      # Mullvad its traffic would match the bypass rules. One sysctl string for
      # all tunnels (comma-separated), so the definitions cannot conflict.
      boot.kernel.sysctl."net.ipv4.ip_local_reserved_ports" = mkIf anyConfigured (
        concatMapStringsSep "," (x: toString x.t.listenPort) configuredTunnels
      );

      # nixos-fw's per-interface allow-list; each mangle chain narrows it to the
      # peer's source and this end's address.
      networking.firewall.interfaces = listToAttrs (
        map (x: nameValuePair x.iface { allowedTCPPorts = x.t.peer.allowedTCPPorts; }) configuredTunnels
      );

      networking.firewall.extraCommands = mkIf (anyConfigured && useIptables) (
        concatMapStrings (x: x.addRules) configuredTunnels
      );
      networking.firewall.extraStopCommands = mkIf (anyConfigured && useIptables) (
        concatMapStrings (x: x.removeRules) configuredTunnels
      );

      # wireguard-<iface> owns each interface; keep NetworkManager off them.
      networking.networkmanager.unmanaged = map (x: "interface-name:${x.iface}") configuredTunnels;
    }
    # Only where the agenix module is imported (the option must exist to be
    # defined at all), and only for tunnels that are otherwise complete.
    // optionalAttrs (options ? age) {
      age.secrets = mkIf agenixUsable (
        listToAttrs (
          map (
            s:
            nameValuePair s.name {
              inherit (s) file;
              owner = "root";
              group = "root";
              mode = "0400";
            }
          ) (concatMap (x: x.secrets) configuredTunnels)
        )
      );
    }
  );
}
