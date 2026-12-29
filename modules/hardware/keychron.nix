{ config, lib, ... }:

# Keychron keyboards and mice (docs/KEYCHRON.md)
#
#   desktops (devtower, devtower-intel): Q6 Max keyboard + M6 mouse, each on
#     its own 2.4 GHz receiver
#   laptops (laptop-intel, framework): K8 Max keyboard + M3 mouse, by cable,
#     2.4 GHz receiver or Bluetooth
#
# Which stage of boot can use which link:
#
#   firmware setup / rEFInd / systemd-boot  cable or receiver: the firmware's
#                                           own USB stack (keyboard always;
#                                           the mouse only where rEFInd's
#                                           enable_mouse works, see
#                                           bootloader.refind.mouse)
#   LUKS passphrase prompt (initrd)         cable or receiver: usbhid +
#                                           hid_generic, loaded below
#   greetd login screen and the desktop     all three; Bluetooth once
#                                           bluetoothd has reconnected the
#                                           paired, trusted device
#
# Bluetooth never reaches the firmware or the initrd, so keep a receiver or
# cable for the LUKS prompt when the TPM does not unlock the disk.
#
# Nothing is keyed to a product ID: every Keychron keyboard, mouse and
# receiver reports USB vendor 0x3434 and is a standard HID device.

let
  cfg = config.hardware.keychron;
in
{
  options.hardware.keychron = {
    enable = lib.mkEnableOption "Keychron keyboards and mice over cable or their 2.4 GHz receivers, from the boot menu onwards";

    bluetooth = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Turn on Bluetooth (bluez) for the keyboard and mouse, powered at boot
        so paired devices reconnect before anyone logs in. Pair each device
        once with bluetoothctl (docs/KEYCHRON.md); pairings live in
        /var/lib/bluetooth and are shared by the greeter and every user.
      '';
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      # Explicit rather than relying on boot.initrd.includeDefaultModules:
      # the receivers and cables are plain USB HID, and the LUKS prompt
      # needs a keyboard. Loaded unconditionally (kernelModules) so the
      # driver is there before udev settles and the prompt appears.
      boot.initrd.availableKernelModules = [ "xhci_pci" "xhci_hcd" "usbhid" "hid_generic" ];
      boot.initrd.kernelModules = [ "usbhid" "hid_generic" ];

      # nixpkgs' qmk + keychron udev rules: hidraw access for the logged-in
      # user (Keychron Launcher and usevia.app over WebHID in Chromium, VIA,
      # QMK flashing), and stop Q/V-series boards showing up as a joystick.
      hardware.keyboard.qmk = {
        enable = true;
        keychronSupport = true;
      };
    }

    (lib.mkIf cfg.bluetooth {
      hardware.bluetooth = {
        enable = true;
        # Power the controller at boot (Policy.AutoEnable) so the keyboard
        # and mouse are back before the greeter, not after login.
        powerOnBoot = true;
        settings = {
          General = {
            # Quicker reconnects after wake for a little more idle power
            FastConnectable = true;
            # Battery levels of the keyboard and mouse in upower / waybar
            Experimental = true;
          };
          Policy.ReconnectAttempts = 7;
        };
      };

      # blueman (installed with Hyprland) needs its D-Bus mechanism for
      # pairing and trust from the tray applet.
      services.blueman.enable = lib.mkDefault (config.programs.hyprland.enable or false);
    })
  ]);
}
