# usb-share (laptop) and usb-remote (desktop): USB devices plugged into
# laptop-intel, used on devtower-intel through `ssh devtower`
# (modules/hardware/usbip.nix, docs/LAPTOP-TUNNEL.md).
#
# usbip must match the running kernel (its userspace speaks to usbip-host /
# vhci-hcd through sysfs), so the module passes config.boot.kernelPackages.usbip
# rather than any fixed version. Its path is baked in as an absolute store path
# so that `sudo` runs exactly this binary whatever sudo's PATH is.
{
  lib,
  writeShellApplication,
  symlinkJoin,
  usbip,
  coreutils,
  gawk,
  gnugrep,
  util-linux,
  openssh,
  sshHost ? "devtower",
  usbipdPort ? 3240,
  forwardPort ? 33240,
}:

let
  usb-share = writeShellApplication {
    name = "usb-share";
    runtimeInputs = [ usbip coreutils gawk gnugrep util-linux openssh ];
    # systemctl and sudo come from the running system (/run/current-system,
    # /run/wrappers): a store systemd could differ from the running manager,
    # and sudo has to be the setuid wrapper.
    text = ''
      USBIP=${usbip}/bin/usbip
      USBIPD_PORT=${toString usbipdPort}
      FORWARD_PORT=${toString forwardPort}
      SSH_HOST=${lib.escapeShellArg sshHost}
      SYSTEMCTL=/run/current-system/sw/bin/systemctl
    '' + builtins.readFile ./usb-share.sh;
  };

  usb-remote = writeShellApplication {
    name = "usb-remote";
    runtimeInputs = [ usbip coreutils gawk gnugrep util-linux ];
    text = ''
      USBIP=${usbip}/bin/usbip
    '' + builtins.readFile ./usb-remote.sh;
  };
in
symlinkJoin {
  name = "usb-share";
  paths = [ usb-share usb-remote ];
  passthru = { inherit usb-share usb-remote; };
  meta = {
    description = "Share a laptop USB device with devtower-intel over USB/IP via SSH";
    platforms = lib.platforms.linux;
  };
}
