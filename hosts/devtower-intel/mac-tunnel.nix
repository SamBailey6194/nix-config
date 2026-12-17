# work-mac -> this PC over its own WireGuard tunnel (docs/MACOS.md, "ssh devtower").
#
#   work-mac  --wg-mac, UDP 51823-->  this PC
#   10.202.0.2                        10.202.0.1: SSH (22) only
#
# Same design as laptop-tunnel.nix, but SSH only. The Mac is the employer's, so
# it gets no data-drive mount or Syncthing, and its tunnel can be dropped without
# touching the laptop's or the phone's. Note that SSH is still a full login as
# sam-desktop.
#
# Off, with nothing opened and no warnings, until macPublicKey is set.
{ lib, ... }:

let
  # Both public (not secret), copied from the Mac when it arrives.
  macPublicKey = null; # WireGuard app, "Public key"
  sshLoginPublicKey = null; # ~/.ssh/ssh-devtower-login-work-mac.pub

  macIP = "10.202.0.2";
in
{
  imports = [ ../../modules/network/wireguard-home.nix ];

  networking.wireguard-home.tunnels.mac = {
    enable = macPublicKey != null;
    interface = "wg-mac";
    listenPort = 51823;
    address = "10.202.0.1/24";
    privateKeyAge = ../../secrets/wireguard-mac-devtower-intel-private.age;
    documentation = "docs/MACOS.md";
    peer = {
      publicKey = macPublicKey;
      presharedKeyAge = ../../secrets/wireguard-mac-devtower-intel-psk.age;
      address = "${macIP}/32";
      allowedTCPPorts = [ 22 ];
    };
  };

  # Accepted from the Mac's tunnel address only, like the laptop's login key
  users.users.sam-desktop.openssh.authorizedKeys.keys =
    lib.optional (sshLoginPublicKey != null) ''from="${macIP}" ${sshLoginPublicKey}'';
}
