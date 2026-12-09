# pymobiledevice3 — the closest thing iOS has to adb, on Linux. Over USB (or
# Wi-Fi once paired) it lists devices, installs and removes .ipa apps, streams
# syslog, pulls crash reports, reads and writes the media area (AFC), forwards
# ports, takes screenshots, simulates location and makes backups. There is no
# shell on a non-jailbroken iPhone, so it only reaches the services Apple
# exposes.
#
#     pymobiledevice3 usbmux list                  adb devices
#     pymobiledevice3 apps install app.ipa         adb install
#     pymobiledevice3 syslog live                  adb logcat
#     pymobiledevice3 usbmux forward 8080 8080     adb forward
#     pymobiledevice3 afc pull/push                adb pull/push (media only)
#     pymobiledevice3 developer dvt screenshot x.png
#     pymobiledevice3 doctor                       what works on this host
#
# Needs usbmuxd running (services.usbmuxd in modules/software/development.nix)
# and "Trust This Computer" accepted on the phone. `developer` commands also
# need Developer Mode on (Settings > Privacy & Security) and the Developer Disk
# Image mounted: `pymobiledevice3 mounter auto-mount`, which downloads it.
# On iOS 17.4+ every command that needs the developer tunnel builds one in
# process with no root. Only iOS 17.0-17.3 needs a privileged one:
# `sudo pymobiledevice3 remote tunneld` (root gets its own uv cache in /root).
#
# Not from nixpkgs: its python3Packages.pymobiledevice3 is 7.7.0 (upstream is
# 11.x; new iOS releases need new versions) and does not evaluate, because
# its pyimg4 dependency is marked broken against asn1 >= 3. So this is the
# pinned-uvx arrangement used for code-review-graph (./code-review-graph.nix):
# the wrapped uv (./uv-manylinux.nix, which supplies libstdc++) fetches exactly
# this release once into its cache and runs it under the nixpkgs Python.
#
# The wheels vendor their native libraries (checked with readelf) except
# libz.so.1, which Pillow and PyAV link against — without it screenshots fail
# to import. zlib goes on LD_LIBRARY_PATH here, for this process tree only,
# not in uv-manylinux (see that file for why session-wide paths break things).
#
# No self-updater to turn off: it does not check PyPI.
#
# To bump: change `version` (https://pypi.org/project/pymobiledevice3/), then
# run `pymobiledevice3 doctor` and a screenshot to check the wheels still load.
{
  callPackage,
  lib,
  python3,
  writeShellApplication,
  zlib,
}:

let
  version = "11.74.0";
  uv = callPackage ./uv-manylinux.nix { };
in
(writeShellApplication {
  name = "pymobiledevice3";
  text = ''
    export LD_LIBRARY_PATH="''${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}${lib.makeLibraryPath [ zlib ]}"
    exec ${uv}/bin/uvx --python ${python3}/bin/python3 --from "pymobiledevice3==${version}" pymobiledevice3 "$@"
  '';
}).overrideAttrs (prev: {
  passthru = (prev.passthru or { }) // { inherit version; };
})
