{
  config,
  lib,
  pkgs,
  ...
}:

# devtower-intel thin-client tunnel (split tunnel, client side)
#
# WireGuard link from this device (laptop-intel) to devtower-intel's wg-laptop
# tunnel (hosts/devtower-intel/laptop-tunnel.nix, UDP 51822). Only the
# desktop's tunnel address goes through it, and the desktop lets this device
# open only SSH (22), its SFTP jail (2222) and Syncthing (22000) there. The laptop is a thin client:
# kitty + neovim over `ssh devtower`, heavy apps and storage on the desktop.
# Setup and rotation: docs/LAPTOP-TUNNEL.md.
#
# Secrets (per-device, root-only, decrypted by agenix at activation):
#   secrets/wireguard-devtower-<device>-private.age   - this device's private key
#   secrets/wireguard-devtower-<device>-psk.age       - PSK shared with the desktop
#   secrets/wireguard-devtower-endpoint-<device>.age  - the desktop's endpoint,
#     one line "<WAN IPv4 or DDNS name>:<port>" (endpointFromSecret, the
#     default), so the home IP never appears in this public repo
# The desktop's copy of the PSK is its own agenix file
# (wireguard-laptop-devtower-intel-psk.age), encrypted from the same PSK.
#
# Until all of them exist and are git-tracked, and serverPublicKey is set, the
# tunnel is left out and the rebuild prints a warning instead of failing
# evaluation.
#
# wg-quick needs a literal Endpoint when it generates its config, which a
# secret cannot provide, so with endpointFromSecret the peer is configured
# without one; postUp reads /run/agenix/wireguard-devtower-endpoint, checks
# its format and port, resolves it (IPv4), adds the Mullvad bypass rule and
# then sets the endpoint and keepalive with `wg set`. The endpoint is
# re-checked every 5 minutes while the tunnel is up
# (wg-devtower-endpoint.timer; also for a literal DDNS endpoint), and
# wg-quick-wg-devtower retries every 30 s if it fails to start (DNS not yet
# working at boot, a malformed endpoint file).
#
# Two SSH keys of this device for the desktop's sam-desktop (authorised in
# hosts/devtower-intel/laptop-tunnel.nix), each used once its .age file is
# git-tracked (missing: left out with a warning) and only with the tunnel:
#   secrets/ssh-devtower-login-<device>.age  -> ~<user>/.ssh/ssh-devtower-login-<device>
#     passphrase-protected login key for `ssh devtower`
#   secrets/ssh-devtower-sshfs-<device>.age  -> /run/agenix/ssh-devtower-sshfs (root, 0400)
#     no passphrase: the ~/devtower sshfs automount. The desktop accepts it
#     only on port 2222, chrooted to the data drive with forced SFTP.

with lib;

let
  cfg = config.networking.wireguard-devtower;

  interface = "wg-devtower";

  privateKeyFile = ../../secrets + "/wireguard-devtower-${cfg.device}-private.age";
  pskFile = ../../secrets + "/wireguard-devtower-${cfg.device}-psk.age";
  endpointAgeName = "wireguard-devtower-endpoint-${cfg.device}.age";
  endpointAge = ../../secrets + "/${endpointAgeName}";
  fromSecret = cfg.endpointFromSecret;
  endpointReady = !fromSecret || builtins.pathExists endpointAge;

  # Flakes only see git-tracked files, so an encrypted-but-unstaged secret
  # counts as missing here too.
  missingSecrets =
    optional (!builtins.pathExists privateKeyFile) {
      name = "wireguard-devtower-${cfg.device}-private.age";
      source = "private.key";
    }
    ++ optional (!builtins.pathExists pskFile) {
      name = "wireguard-devtower-${cfg.device}-psk.age";
      source = "psk.key";
    };

  runtimeKeys = cfg.privateKeyFile != null && cfg.presharedKeyFile != null;
  secretsPresent = runtimeKeys || missingSecrets == [ ];

  missingSettings =
    optional (cfg.serverPublicKey == null) "serverPublicKey (on the desktop: sudo wg show wg-laptop public-key)"
    ++ optional (!fromSecret && cfg.endpoint == null) ''
      an endpoint: set endpointFromSecret = true (secrets/${endpointAgeName})
          or, only if it may be public, endpoint = "<ddns-host>:${toString cfg.endpointPort}"'';

  configured = secretsPresent && endpointReady && missingSettings == [ ];

  # SSH keys for the desktop (see the header). Unlike
  # modules/core/server-ssh-keys.nix there is deliberately no passphrase
  # escrow file: the login key's passphrase lives only in Dashlane. An agenix
  # copy would sit on this same laptop, decryptable by its host key, so anyone
  # who could read the key file here could read the passphrase too, and the
  # passphrase would protect nothing.
  home = "/home/${cfg.user}";
  loginKeyName = "ssh-devtower-login-${cfg.device}";
  sshfsKeyName = "ssh-devtower-sshfs-${cfg.device}";
  loginKeyAge = ../../secrets + "/${loginKeyName}.age";
  sshfsKeyAge = ../../secrets + "/${sshfsKeyName}.age";
  loginKeyReady = cfg.loginKey.enable && builtins.pathExists loginKeyAge;
  sshfsReady = cfg.sshfs.enable && builtins.pathExists sshfsKeyAge;
  missingKeys =
    optional (cfg.loginKey.enable && !loginKeyReady) {
      name = loginKeyName;
      what = "login key (`ssh devtower`), passphrase-protected";
      source = "login";
    }
    ++ optional (cfg.sshfs.enable && !sshfsReady) {
      name = sshfsKeyName;
      what = "sshfs key (${cfg.sshfs.mountPoint}), no passphrase";
      source = "sshfs";
    };
  identityFile =
    if cfg.sshIdentityFile != null then cfg.sshIdentityFile
    else if loginKeyReady then "~/.ssh/${loginKeyName}"
    else null;

  # sshfs, run by root from the mount unit. ssh options go to ssh as -o:
  # only this key, the desktop's host key from the pinned
  # /etc/ssh/ssh_known_hosts (root's own known_hosts is neither read nor
  # written), never a prompt. allow_other + default_permissions + uid/gid +
  # umask: the files show as the local user's (all rwx------; the NTFS drive
  # has no real Unix modes), and the kernel lets only that user and root in.
  # Root mounts, so /etc/fuse.conf's user_allow_other is not needed.
  sshfsOptions = [
    # systemd: mount on first access, unmount after 10 idle minutes, never
    # part of boot (nofail, and noauto leaves only the automount unit).
    "noauto"
    "nofail"
    "_netdev"
    "x-systemd.automount"
    "x-systemd.idle-timeout=${cfg.sshfs.idleTimeout}"
    "x-systemd.mount-timeout=30s"
    # Starts the tunnel on access if it is down (autostart = false) and
    # unmounts before the tunnel goes away.
    "x-systemd.requires=wg-quick-${interface}.service"
    # sshfs
    "reconnect"
    "idmap=none"
    "allow_other"
    "default_permissions"
    "uid=${toString cfg.sshfs.uid}"
    "gid=${toString cfg.sshfs.gid}"
    "umask=0077"
    "ssh_command=${pkgs.openssh}/bin/ssh"
    # ssh. The desktop's SFTP jail port; ssh then looks the host key up as
    # "[10.201.0.1]:2222", pinned in ssh_known_hosts below.
    "Port=${toString cfg.sshfs.port}"
    "IdentityFile=/run/agenix/ssh-devtower-sshfs"
    "IdentitiesOnly=yes"
    "BatchMode=yes"
    "StrictHostKeyChecking=yes"
    "UserKnownHostsFile=/dev/null"
    "ConnectTimeout=10"
    "ServerAliveInterval=15"
    "ServerAliveCountMax=3"
  ];

  # "203.0.113.1:51822" -> "203.0.113.1"; null for hostname/IPv6 endpoints
  endpointMatch = if cfg.endpoint == null then null else builtins.match "([0-9.]+):([0-9]+)" cfg.endpoint;
  endpointHost = if endpointMatch == null then null else elemAt endpointMatch 0;
  # The UDP port the endpoint listens on (any endpoint form ends in :port).
  # From the secret it cannot be read at evaluation time: endpointPort, which
  # postUp and the re-check insist the file matches.
  endpointPort =
    if fromSecret then toString cfg.endpointPort
    else if cfg.endpoint == null then null
    else
      let
        m = builtins.match ".*:([0-9]+)" cfg.endpoint;
      in
      if m == null then null else head m;

  # "home.example.net:51822" -> "home.example.net"; null for IP endpoints
  endpointName =
    if cfg.endpoint == null || endpointHost != null then
      null
    else
      let
        m = builtins.match "([A-Za-z0-9.-]+):[0-9]+" cfg.endpoint;
      in
      if m == null then null else head m;

  ip = "${pkgs.iproute2}/bin/ip";
  wg = "${pkgs.wireguard-tools}/bin/wg";
  awk = "${pkgs.gawk}/bin/awk";
  # The resolved endpoint ("<address> <port>") the rule was added for, so it
  # can be removed again even if the endpoint is a DDNS name whose address has
  # since changed.
  ruleState = "/run/${interface}-endpoint-rule";

  # `endpoint-rule set <IPv4> <port>` / `endpoint-rule clear`: the one place
  # that adds and removes the main-table rule, used by preUp, postUp, postDown
  # and the DDNS re-resolve service. Only this tunnel's outer UDP to the
  # endpoint skips Mullvad, not every packet to the home IP (anything else to
  # it stays inside mullvad0). `set` replaces the rule for the previous
  # address, so an address change never leaves a stale rule behind.
  endpointRule = pkgs.writeShellScript "${interface}-endpoint-rule" ''
    set -u
    state=${ruleState}

    clear_rule() {
      if [ -f "$state" ]; then
        read -r old_host old_port < "$state" || true
        if [ -n "''${old_host:-}" ] && [ -n "''${old_port:-}" ]; then
          ${ip} rule del to "$old_host" ipproto udp dport "$old_port" lookup main priority 50 2>/dev/null || true
        fi
        rm -f "$state"
      fi
    }

    case "''${1:-}" in
      set)
        host=''${2:-} port=''${3:-}
        if ! [[ $host =~ ^[0-9]+(\.[0-9]+){3}$ && $port =~ ^[0-9]+$ ]]; then
          echo "endpoint-rule: not an IPv4 endpoint: '$host' '$port'" >&2
          exit 1
        fi
        # Add the new rule before removing the old one. If the add fails, the
        # old rule and state stay as they were (wg still uses the old address)
        # and the non-zero exit lets the caller retry.
        ${ip} rule del to "$host" ipproto udp dport "$port" lookup main priority 50 2>/dev/null || true
        ${ip} rule add to "$host" ipproto udp dport "$port" lookup main priority 50 || exit 1
        if [ -f "$state" ] && [ "$(cat "$state")" != "$host $port" ]; then
          clear_rule
        fi
        echo "$host $port" > "$state"
        ;;
      clear)
        clear_rule
        ;;
      *)
        echo "usage: $0 set <IPv4> <port> | clear" >&2
        exit 2
        ;;
    esac
  '';

  # The address wg is currently sending to ("" when none), and the first IPv4
  # address the DDNS name resolves to ("" when it does not resolve).
  currentEndpoint = ''
    ep=$(${wg} show ${interface} endpoints | ${awk} -v k=${escapeShellArg (toString cfg.serverPublicKey)} '$1 == k { print $2 }')
  '';
  resolveName = name: ''
    addr=$(${pkgs.getent}/bin/getent ahostsv4 ${escapeShellArg name} | ${awk} 'NR == 1 { print $1 }')
  '';

  # endpointFromSecret: `endpoint-secret up` (postUp) / `endpoint-secret check`
  # (the timer). Reads "<IPv4 or DNS name>:<port>" from the agenix file
  # (surrounding whitespace and a trailing newline are ignored), refuses
  # anything else or a port other than endpointPort with a message in the
  # unit's journal, and resolves a name to its first IPv4 address. `up` adds
  # the main-table rule first, then sets endpoint and keepalive together
  # (setting a keepalive on a peer that has none sends the first handshake at
  # once; the peer config deliberately has none). `check` moves both when the
  # address differs from what wg uses (a DDNS change, or a re-encrypted file
  # whose restart has not happened yet). Any failure in `up` fails wg-quick,
  # which removes the interface and retries in 30 s.
  endpointSecretPath = "/run/agenix/wireguard-devtower-endpoint";
  endpointSecret = pkgs.writeShellScript "${interface}-endpoint-secret" ''
    set -u
    file=''${ENDPOINT_FILE:-${endpointSecretPath}}
    peer=${escapeShellArg (toString cfg.serverPublicKey)}
    want_port=${toString cfg.endpointPort}

    fail() {
      echo "${interface} endpoint ($file): $*" >&2
      exit 1
    }

    # Sets host, port, addr.
    parse_and_resolve() {
      [ -r "$file" ] || fail "missing or unreadable (did agenix decrypt secrets/${endpointAgeName}?)"
      content=$(${pkgs.coreutils}/bin/tr -d '\r' < "$file") || fail "cannot read"
      # trim surrounding whitespace (incl. newlines)
      content=''${content#"''${content%%[![:space:]]*}"}
      content=''${content%"''${content##*[![:space:]]}"}
      label="<IPv4 or DNS name>:<port>"
      if [[ -z $content ]]; then
        fail "empty; expected one line \"$label\""
      fi
      if [[ $content =~ [[:space:]] ]]; then
        fail "more than one word or line; expected one line \"$label\""
      fi
      if ! [[ $content =~ ^([A-Za-z0-9.-]+):([0-9]{1,5})$ ]]; then
        fail "malformed; expected \"$label\" (IPv6 is not supported)"
      fi
      host=''${BASH_REMATCH[1]} port=''${BASH_REMATCH[2]}
      if (( 10#$port < 1 || 10#$port > 65535 )); then
        fail "port $port is out of range"
      fi
      port=$((10#$port))
      if [[ $port != "$want_port" ]]; then
        fail "port $port differs from networking.wireguard-devtower.endpointPort ($want_port), which the router forward and the kill-switch exception use; fix the file or the option"
      fi
      if [[ $host =~ ^[0-9.]+$ ]]; then
        if ! [[ $host =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
          fail "malformed IPv4 address"
        fi
        addr=
        for o in "''${BASH_REMATCH[@]:1}"; do
          (( 10#$o <= 255 )) || fail "malformed IPv4 address"
          # "010" -> "10": leading zeros could otherwise read as octal
          addr+=''${addr:+.}$((10#$o))
        done
      elif [[ $host =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*\.?$ ]]; then
        addr=$(${pkgs.getent}/bin/getent ahostsv4 "$host" | ${awk} 'NR == 1 { print $1 }')
        if [ -z "$addr" ]; then
          echo "${interface} endpoint: $host does not resolve (IPv4)" >&2
          return 2
        fi
      else
        fail "malformed host name"
      fi
    }

    case "''${1:-}" in
      up)
        parse_and_resolve || exit 1
        ${endpointRule} set "$addr" "$port" || fail "could not add the main-table rule for $addr"
        if ! ${wg} set ${interface} peer "$peer" endpoint "$addr:$port" persistent-keepalive 25; then
          ${endpointRule} clear
          fail "wg set failed"
        fi
        echo "${interface} endpoint: $addr:$port"
        ;;
      check)
        parse_and_resolve
        rc=$?
        # a name that does not resolve right now: keep the current endpoint
        [ "$rc" -eq 2 ] && exit 0
        [ "$rc" -eq 0 ] || exit 1
        ${currentEndpoint}
        if [ -z "$ep" ] || [ "$ep" = "(none)" ]; then
          echo "${interface} has no peer endpoint (tunnel down?); nothing to update" >&2
          exit 0
        fi
        [ "$ep" = "$addr:$port" ] && exit 0
        echo "${interface} endpoint: $ep -> $addr:$port"
        # Without the bypass rule the new address would be unreachable: leave
        # the peer as it is and fail, so the next timer run tries again.
        ${endpointRule} set "$addr" "$port" || exit 1
        ${wg} set ${interface} peer "$peer" endpoint "$addr:$port"
        ;;
      *)
        echo "usage: $0 up | check" >&2
        exit 2
        ;;
    esac
  '';

  # Re-resolve the DDNS name; if the home IP changed, move the main-table rule
  # first (so the next handshake already bypasses Mullvad), then point the
  # peer at the new address. wg-quick only resolves the name once, at start.
  # A resolution failure keeps the current endpoint and retries next time.
  reresolve = pkgs.writeShellScript "${interface}-endpoint-reresolve" (
    ''
      set -u
      ${resolveName (toString endpointName)}
      if [ -z "$addr" ]; then
        echo "${toString endpointName} does not resolve; keeping the current endpoint" >&2
        exit 0
      fi
      ${currentEndpoint}
      if [ -z "$ep" ]; then
        echo "${interface} has no peer endpoint (tunnel down?); nothing to update" >&2
        exit 0
      fi
      if [ "''${ep%:*}" = "$addr" ]; then
        exit 0
      fi
      echo "${toString endpointName}: ''${ep:-none} -> $addr:${toString endpointPort}"
      # Without the bypass rule the new address would be unreachable: leave the
      # peer as it is and fail, so the next timer run tries again.
      ${endpointRule} set "$addr" ${toString endpointPort} || exit 1
      ${wg} set ${interface} peer ${escapeShellArg (toString cfg.serverPublicKey)} endpoint "$addr:${toString endpointPort}"
    ''
  );

  # iptables backend only (this host); nftables would need its own rule
  dropInbound = "INPUT -i ${interface} -m conntrack --ctstate NEW -j DROP";

  # Mullvad kill switch (wireguard-firewall.nix): its OUTPUT chain ends in a
  # REJECT and only lets a few UDP ports out. Allow exactly this tunnel's
  # endpoint (address + port when the endpoint is a literal IP; port only for
  # a DNS name, which is not known when the firewall starts, and for the
  # secret, whose contents are not known at evaluation time: endpointPort).
  killSwitch = (config.networking.wireguard-firewall or { }).enable or false;
  allowEndpoint =
    "OUTPUT -p udp"
    + optionalString (endpointHost != null) " -d ${endpointHost}"
    + " --dport ${toString endpointPort} -j ACCEPT";
in
{
  options.networking.wireguard-devtower = {
    enable = mkEnableOption "split-tunnel WireGuard link to devtower-intel (SSH + Syncthing only)";

    device = mkOption {
      type = types.str;
      default = config.networking.hostName;
      defaultText = literalExpression "config.networking.hostName";
      description = "Device name used in the secret file names";
    };

    privateKeyFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Optional root-only runtime private key on encrypted storage; overrides agenix.";
    };
    presharedKeyFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Optional root-only runtime PSK; must accompany privateKeyFile.";
    };

    address = mkOption {
      type = types.str;
      default = "10.201.0.2/32";
      description = "This device's tunnel address (must match the desktop's peer.address for it)";
    };

    serverPublicKey = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=";
      description = "devtower-intel's wg-laptop public key. The tunnel is left out while this is null.";
    };

    endpointFromSecret = mkOption {
      type = types.bool;
      default = cfg.endpoint == null;
      defaultText = literalExpression "config.networking.wireguard-devtower.endpoint == null";
      description = ''
        Read devtower-intel's WireGuard endpoint at runtime from
        secrets/wireguard-devtower-endpoint-<device>.age: one line
        "<WAN IPv4 or DDNS name>:<endpointPort>" (the router forwards that
        UDP port to the desktop), so the home IP stays out of this public
        repo. The tunnel is left out (with a rebuild warning) while the file
        is missing or untracked. A malformed file or a different port makes
        the tunnel fail to start, with the reason in its journal. The
        endpoint is re-checked (and a name re-resolved, IPv4 only) every 5
        minutes while the tunnel is up; re-encrypting the file and
        rebuilding restarts the tunnel.
      '';
    };

    endpointPort = mkOption {
      type = types.port;
      default = 51822;
      description = ''
        devtower-intel's wg-laptop UDP port. With endpointFromSecret the
        port in the secret must equal this (it is checked at runtime): the
        Mullvad kill-switch exception is built from it at evaluation time.
      '';
    };

    endpoint = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "home.example.net:51822";
      description = ''
        Advanced alternative to endpointFromSecret: a literal endpoint
        "<IP or DDNS name>:<port>" written into the Nix configuration, and so
        into this public repo and the world-readable Nix store. Prefer
        endpointFromSecret. A DNS name (IPv4 only) is resolved when the
        tunnel starts and then every 5 minutes while it is up.
      '';
    };

    serverAddress = mkOption {
      type = types.str;
      default = "10.201.0.1";
      description = "devtower-intel's address inside the tunnel (where sshd is reached)";
    };

    allowedIPs = mkOption {
      type = types.listOf types.str;
      default = [ "10.201.0.1/32" ];
      description = "Routed through the tunnel. The default is a split tunnel: the desktop's tunnel address only";
    };

    autostart = mkOption {
      type = types.bool;
      default = true;
      description = "Bring the tunnel up at boot (otherwise: systemctl start wg-quick-${interface})";
    };

    sshAlias = mkOption {
      type = types.str;
      default = "devtower";
      description = "SSH Host alias for the desktop over the tunnel";
    };

    sshUser = mkOption {
      type = types.str;
      default = "sam-desktop";
      description = "Login user on devtower-intel";
    };

    localForwards = mkOption {
      type = types.listOf (types.submodule {
        options = {
          port = mkOption {
            type = types.port;
            description = "Port on the laptop (bound to 127.0.0.1 only)";
          };
          to = mkOption {
            type = types.str;
            example = "localhost:443";
            description = "host:port as seen from the desktop";
          };
        };
      });
      default = [ ];
      example = [{ port = 3000; to = "localhost:3000"; }];
      description = ''
        LocalForward lines for the SSH alias: while any `ssh devtower`
        session (or Zed's remote connection) is open, the laptop's
        127.0.0.1:<port> reaches <to> on the desktop, so a dev server started
        there opens in the laptop's browsers. They ride on port 22, so the
        wg-laptop firewall needs no change. A port already taken on the laptop
        (a second session, a local dev server) only gets a warning: ssh's
        ExitOnForwardFailure is off by default.
      '';
    };

    sshIdentityFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "~/.ssh/id_ed25519_devtower";
      description = "Key authorised on devtower-intel for sshUser; null leaves the identity to ssh's defaults";
    };

    user = mkOption {
      type = types.str;
      default = "sam-laptop";
      description = "Local user who runs `ssh ${sshAlias}`, owns the login key and sees the sshfs mount as theirs";
    };

    loginKey.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Deploy secrets/ssh-devtower-login-<device>.age (a passphrase-protected
        ed25519 key) to ~/.ssh/ssh-devtower-login-<device> and use it for the
        SSH alias (unless sshIdentityFile is set). Skipped with a warning while
        the file is missing or untracked.
      '';
    };

    sshfs = {
      enable = mkEnableOption "the desktop's ~/Data at mountPoint over sshfs (automount through the tunnel)";

      mountPoint = mkOption {
        type = types.str;
        default = "/home/${cfg.user}/devtower";
        defaultText = literalExpression ''"/home/''${config.networking.wireguard-devtower.user}/devtower"'';
        description = "Local mount point (an automount: mounted on first access)";
      };

      port = mkOption {
        type = types.port;
        default = 2222;
        description = ''
          The desktop's SFTP jail port (hosts/devtower-intel/laptop-tunnel.nix):
          the only port where it accepts the sshfs key, chrooted to the data
          drive.
        '';
      };

      remotePath = mkOption {
        type = types.str;
        default = "/Data";
        description = ''
          Directory to mount, as seen inside the desktop's SFTP jail: /Data is
          its data drive (/mnt/data, the encrypted WD; ~/Data there).
        '';
      };

      # sam-laptop (modules/users/laptop.nix) declares no uid, so NixOS picks
      # one at first activation (normal users from 1000 up, recorded in
      # /var/lib/nixos/uid-map) and evaluation cannot know it: 1000 is the
      # expected value for the only normal user, not a guarantee. Check with
      # `id -u <user>` (docs/LAPTOP-TUNNEL.md) and set this if it differs.
      uid = mkOption {
        type = types.int;
        default = if config.users.users.${cfg.user}.uid != null then config.users.users.${cfg.user}.uid else 1000;
        defaultText = literalExpression "users.users.<user>.uid, or 1000 when that is unset";
        description = "Numeric owner shown for every file (check with `id -u <user>`)";
      };

      gid = mkOption {
        type = types.int;
        default = config.users.groups.users.gid;
        defaultText = literalExpression "config.users.groups.users.gid";
        description = "Numeric group shown for every file";
      };

      idleTimeout = mkOption {
        type = types.str;
        default = "10min";
        description = "Unmount after this long without use (x-systemd.idle-timeout)";
      };
    };

    serverHostKey = mkOption {
      type = types.nullOr types.str;
      # = the devtower-intel host recipient in secrets/secrets.nix (agenix uses
      # /etc/ssh/ssh_host_ed25519_key.pub).
      default = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKaigOYGwcCh1ULTD94VhW76hJ3mffg9vkaqmoZC218d";
      description = "devtower-intel's SSH host key, pinned so the first login is not trust-on-first-use; null to not pin";
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion = (cfg.privateKeyFile == null) == (cfg.presharedKeyFile == null);
          message = "wireguard-devtower: specify both runtime key files or neither.";
        }
        {
          assertion = cfg.endpoint == null || endpointPort != null;
          message = "wireguard-devtower: endpoint must be \"<host>:<port>\", e.g. \"home.example.net:51822\".";
        }
        {
          assertion = !(fromSecret && cfg.endpoint != null);
          message = "wireguard-devtower: set either endpointFromSecret or endpoint, not both.";
        }
      ];
      warnings =
        optional (configured && config.networking.nftables.enable) ''
          networking.wireguard-devtower: nftables is enabled, so the iptables rule that
          drops new inbound connections on ${interface} is not applied.
        ''
        ++ optional (!configured) (
          "networking.wireguard-devtower: ${interface} is NOT configured (docs/LAPTOP-TUNNEL.md).\n"
          + optionalString (missingSettings != [ ]) ''
            Missing settings:
            ${concatMapStrings (m: "  - ${m}\n") missingSettings}''
          + optionalString (!secretsPresent) ''
            Missing or untracked secret(s). From the repo root in the dev shell, with the
            keys on tmpfs (agenix reads stdin when it is not a terminal):
            ${concatMapStrings (s: "  TMPDIR=$XDG_RUNTIME_DIR just edit-secret ${removeSuffix ".age" s.name} < ${s.source}\n") missingSecrets}  git add ${concatMapStringsSep " " (s: "secrets/${s.name}") missingSecrets}
          ''
          + optionalString (!endpointReady) ''
            Missing or untracked endpoint secret secrets/${endpointAgeName}
            (one line "<WAN IPv4 or DDNS name>:${toString cfg.endpointPort}"). On devtower-intel at home,
            from the repo root in the dev shell, with Mullvad disconnected (or the
            curl run under mullvad-exclude) so ifconfig.me sees the router's WAN
            address (docs/LAPTOP-TUNNEL.md, step 3):
              cd secrets
              ip=$(curl -4 -fsS https://ifconfig.me) && echo "$ip"   # the router's WAN IPv4?
              printf '%s:${toString cfg.endpointPort}\n' "$ip" | TMPDIR=$XDG_RUNTIME_DIR agenix -e ${endpointAgeName}
              git add ${endpointAgeName}
          ''
          + "then rebuild.\n"
        )
        ++ optional (missingKeys != [ ]) (
          "networking.wireguard-devtower: SSH key(s) for ${cfg.sshUser}@devtower-intel are\n"
          + "missing or untracked, so they are NOT configured:\n"
          + concatMapStrings (k: "  - secrets/${k.name}.age: ${k.what}\n") missingKeys
          + ''
            Generate them on devtower-intel (docs/LAPTOP-TUNNEL.md, "SSH keys and the
            ~/devtower mount"), then from the repo root in the dev shell:
            ${concatMapStrings (k: "  TMPDIR=$XDG_RUNTIME_DIR just edit-secret ${k.name} < \"$d/${k.source}\"\n") missingKeys}  git add ${concatMapStringsSep " " (k: "secrets/${k.name}.age") missingKeys}
            and paste the .pub line(s) into hosts/devtower-intel/laptop-tunnel.nix
            (laptopTunnel.*PublicKey); rebuild both.
          ''
        );
    }

    (mkIf configured {
      age.secrets = mkMerge [
        (mkIf (!runtimeKeys) {
          wireguard-devtower-private = {
            file = privateKeyFile;
            mode = "0400";
          };

          wireguard-devtower-psk = {
            file = pskFile;
            mode = "0400";
          };
        })
        # -> ${endpointSecretPath}
        (mkIf fromSecret {
          wireguard-devtower-endpoint = {
            file = endpointAge;
            mode = "0400";
          };
        })
      ];

      # No DNS entry on purpose: wg-quick would hand it to resolvconf and
      # repoint system DNS at the desktop, which runs no resolver for the
      # tunnel. Reach it by IP or the SSH alias below.
      networking.wg-quick.interfaces.${interface} = {
        address = [ cfg.address ];
        privateKeyFile = if runtimeKeys then cfg.privateKeyFile else config.age.secrets.wireguard-devtower-private.path;
        inherit (cfg) autostart;

        peers = [
          {
            publicKey = cfg.serverPublicKey;
            presharedKeyFile = if runtimeKeys then cfg.presharedKeyFile else config.age.secrets.wireguard-devtower-psk.path;
            inherit (cfg) allowedIPs;
            # From the secret: no Endpoint here; postUp sets it.
            endpoint = if fromSecret then null else cfg.endpoint;
            # Required behind NAT (both ends) - keeps the mappings open. From
            # the secret, postUp sets it together with the endpoint (going
            # from no keepalive to one sends the first handshake at once).
            persistentKeepalive = if fromSecret then null else 25;
          }
        ];

        # Send the handshake to the endpoint via the main table, so a
        # full-tunnel interface (mullvad0's 0.0.0.0/0 policy routing) never
        # carries it - WireGuard-in-WireGuard, outer packets over the MTU.
        # This lives here because mullvad0 uses configFile, which makes wg-quick
        # ignore that module's postUp (so its bypassIPs rules never run).
        #
        # endpointFromSecret: postUp runs `endpoint-secret up` after the keys
        # are set (NixOS's own postUp lines come first), which adds the rule
        # and only then gives the peer its endpoint; any failure there fails
        # wg-quick (interface removed, retried in 30 s).
        #
        # Literal endpoint: the rule is added in preUp, before the first
        # handshake (persistentKeepalive sends it as soon as the peer is
        # set): a literal IPv4 endpoint as is, a DDNS name resolved here first
        # (best effort; if it does not resolve, wg-quick fails on it too and
        # the unit retries). postUp then re-reads the address wg actually
        # uses (its own resolution may differ) and moves the rule if needed.
        #
        # The re-check timer keeps it current; postDown removes whichever rule
        # is recorded.
        preUp =
          if fromSecret then
            ""
          else if endpointHost != null then
            "${endpointRule} set ${endpointHost} ${endpointPort}"
          else
            optionalString (endpointName != null) ''
              ${resolveName (toString endpointName)}
              if [ -n "$addr" ]; then
                ${endpointRule} set "$addr" ${endpointPort} || true
              fi
            '';
        postUp =
          if fromSecret then
            "${endpointSecret} up"
          else
            ''
              ${currentEndpoint}
              if [ -n "$ep" ] && [ "$ep" != "(none)" ]; then
                ${endpointRule} set "''${ep%:*}" "''${ep##*:}" || true
              fi
            '';
        postDown = "${endpointRule} clear";
      };

      # Unit text only names /run/agenix paths, so re-encrypting a secret
      # (keys, PSK, endpoint) would not otherwise restart the tunnel. Hash the contents: the paths
      # themselves sit in the whole-flake source, which changes on every commit.
      #
      # Retry instead of staying failed. The upstream unit already Requires=
      # and is After= network-online.target, but at boot that can be reached
      # before DNS works, and a DDNS name that does not resolve makes
      # wg-quick fail (its cleanup removes the half-made interface, so a retry
      # starts clean). No start limit: a laptop can be offline for hours.
      systemd.services."wg-quick-${interface}" = {
        restartTriggers = map (builtins.hashFile "sha256") (
          optionals (!runtimeKeys) [ privateKeyFile pskFile ] ++ optional fromSecret endpointAge
        );
        unitConfig.ConditionPathExists = optionals runtimeKeys [ cfg.privateKeyFile cfg.presharedKeyFile ];
        startLimitIntervalSec = 0;
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "30s";
        };
      };

      # Endpoint from the secret (always: it may hold an IP or a name, and
      # may change) or a literal DDNS name: re-check every 5 minutes, only
      # while the tunnel is up (the timer is started and stopped with
      # wg-quick-${interface}). The kill-switch exception for these is
      # port-only (see allowEndpoint), so it needs no change when the
      # address does.
      systemd.services."${interface}-endpoint" = mkIf (fromSecret || endpointName != null) {
        description =
          if fromSecret then
            "Re-check the ${interface} endpoint (${endpointSecretPath})"
          else
            "Re-resolve the ${interface} DDNS endpoint (${endpointName})";
        requisite = [ "wg-quick-${interface}.service" ];
        after = [ "wg-quick-${interface}.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = if fromSecret then "${endpointSecret} check" else "${reresolve}";
        };
      };
      systemd.timers."${interface}-endpoint" = mkIf (fromSecret || endpointName != null) {
        description = "Re-check the ${interface} endpoint every 5 minutes";
        wantedBy = [ "wg-quick-${interface}.service" ];
        partOf = [ "wg-quick-${interface}.service" ];
        after = [ "wg-quick-${interface}.service" ];
        timerConfig = {
          OnActiveSec = "5min";
          OnUnitActiveSec = "5min";
        };
      };

      networking.firewall = mkIf (!config.networking.nftables.enable) {
        # Outbound only: the desktop must not be able to open connections into
        # this machine through the tunnel. Inserted at the top of INPUT so it
        # also beats the Mullvad kill switch's 10.0.0.0/8 ACCEPT, which is
        # appended ahead of nixos-fw. Replies stay ESTABLISHED.
        #
        # With the kill switch on, also let this tunnel's outer UDP reach the
        # endpoint: inserted ahead of its final REJECT, idempotent, and no wider
        # than this one endpoint. (Traffic inside the tunnel to 10.201.0.1 is
        # already covered by the kill switch's 10.0.0.0/8 OUTPUT ACCEPT.)
        extraCommands = ''
          iptables -D ${dropInbound} 2>/dev/null || true
          iptables -I ${dropInbound}
        '' + optionalString killSwitch ''
          iptables -D ${allowEndpoint} 2>/dev/null || true
          iptables -I ${allowEndpoint}
        '';
        extraStopCommands = ''
          iptables -D ${dropInbound} 2>/dev/null || true
        '' + optionalString killSwitch ''
          iptables -D ${allowEndpoint} 2>/dev/null || true
        '';
      };

      # Same reason as mullvad0: NetworkManager must not manage (and rewrite
      # routes on) an interface wg-quick owns.
      networking.networkmanager.unmanaged = [ "interface-name:${interface}" ];

      # Thin-client login: `ssh devtower`. Goes in the NixOS-generated
      # ssh_config itself: it does not Include /etc/ssh/ssh_config.d/*.
      # mkAfter keeps this Host block after any top-level Include lines other
      # modules put in extraConfig. AddKeysToAgent: the Dashlane passphrase is
      # typed once per agent session.
      programs.ssh.extraConfig = mkAfter (''
        # devtower-intel over the ${interface} tunnel
        Host ${cfg.sshAlias}
          HostName ${cfg.serverAddress}
          User ${cfg.sshUser}
      '' + concatMapStrings (f: "  LocalForward ${toString f.port} ${f.to}\n") cfg.localForwards
      + optionalString (identityFile != null) (
        # Separate '' strings each lose their own indentation: indent here.
        concatMapStrings (l: "  ${l}\n") [
          "IdentityFile ${identityFile}"
          "IdentitiesOnly yes"
          "AddKeysToAgent yes"
        ]
      ));

      programs.ssh.knownHosts = mkIf (cfg.serverHostKey != null) {
        ${cfg.sshAlias} = {
          hostNames = [
            cfg.sshAlias
            cfg.serverAddress
          ]
          # ssh looks a non-22 port up as "[host]:port" (the sshfs jail).
          ++ optional cfg.sshfs.enable "[${cfg.serverAddress}]:${toString cfg.sshfs.port}";
          publicKey = cfg.serverHostKey;
        };
      };
    })

    # Login key: the user's, in ~/.ssh (agenix links it there; the file
    # itself is still encrypted with the Dashlane passphrase).
    (mkIf (configured && loginKeyReady) {
      age.secrets.ssh-devtower-login = {
        file = loginKeyAge;
        path = "${home}/.ssh/${loginKeyName}";
        owner = cfg.user;
        group = "users";
        mode = "0600";
      };

      # agenix installs secrets before users exist and makes a missing parent
      # directory as root, which would leave ~/.ssh root-owned. tmpfiles
      # creates it, or fixes its owner and mode, on every boot and switch (as
      # hosts/devtower-intel/secrets.nix does).
      systemd.tmpfiles.rules = [ "d ${home}/.ssh 0700 ${cfg.user} users -" ];
    })

    # sshfs key (root-only) and the automount. Needs the pinned host key:
    # StrictHostKeyChecking=yes has nothing else to check against.
    (mkIf (configured && sshfsReady) {
      assertions = [
        {
          assertion = cfg.serverHostKey != null;
          message = "networking.wireguard-devtower.sshfs needs serverHostKey (StrictHostKeyChecking=yes, no TOFU).";
        }
      ];

      age.secrets.ssh-devtower-sshfs = {
        file = sshfsKeyAge;
        mode = "0400";
      };

      environment.systemPackages = [ pkgs.sshfs ];

      fileSystems.${cfg.sshfs.mountPoint} = {
        device = "${cfg.sshUser}@${cfg.serverAddress}:${cfg.sshfs.remotePath}";
        fsType = "fuse.sshfs";
        noCheck = true;
        options = sshfsOptions;
      };
    })
  ]);
}
