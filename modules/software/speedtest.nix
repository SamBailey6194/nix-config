{ pkgs, ... }:

# Internet speed tests on every machine: imported by modules/core/nix-settings.nix
# (every NixOS host and stage) and hosts/work-mac (nix-darwin has the same
# option). See docs/SPEEDTEST.md.
{
  environment.systemPackages = [
    (pkgs.callPackage ../../pkgs/speedtest.nix { }) # speedtest: `just speedtest`
    # The tools on their own, for their other options
    pkgs.speedtest-go # Speedtest.net servers
    pkgs.cfspeedtest # Cloudflare
    pkgs.librespeed-cli # LibreSpeed servers
  ];
}
