# Keychron keyboards and mice

The Keychron devices are for NixOS development. SteelSeries gear stays on
Windows and gaming.

| Machine | Keyboard | Mouse | Links |
| --- | --- | --- | --- |
| devtower, devtower-intel | Q6 Max (ISO) | M6 | 2.4 GHz receivers |
| laptop-intel, framework | K8 Max (ISO) | M3 | cable, 2.4 GHz receiver or Bluetooth |

Module: `modules/hardware/keychron.nix` (`hardware.keychron`), imported by
every hardware module, so every stage from `-minimal` up has it.

## What works where

| Stage | Cable | 2.4 GHz receiver | Bluetooth |
| --- | --- | --- | --- |
| Firmware setup, systemd-boot, rEFInd | yes | yes (see below) | no |
| LUKS passphrase prompt (initrd) | yes | yes | no |
| greetd login, desktop | yes | yes | yes, once reconnected |

- The firmware, not Linux, drives the keyboard in the boot menus. Keychron
  does not document that receivers work there, but receiver firmware d.2.4
  and d.3.0 fixed "keys non-functional in boot mode", so they speak the
  boot protocol. Test it once per machine. If the board ignores the
  receiver, use the cable in the boot menu.
- The mouse in rEFInd needs `bootloader.refind.mouse.enable` (on for
  devtower-intel). It also needs the firmware to expose USB mice, which not
  every board does. With no pointer, the arrow keys and Enter work as before.
- The initrd force-loads `usbhid` and `hid_generic`, so a receiver or cable
  can type the LUKS passphrase when the TPM does not unlock the disk.
- Bluetooth is laptops only (`hardware.keychron.bluetooth`). bluez powers
  the controller at boot, so paired and trusted devices reconnect before the
  greeter. Pairings live in `/var/lib/bluetooth` and are shared by every user.
- USB autosuspend: TLP (laptops) never suspends HID devices, and the
  desktops do not autosuspend USB. No extra rule is needed.

## First-time setup

Plug each receiver into a rear port or a powered hub, not a front-panel
extension far from the device. The keyboard and the mouse each have their
own receiver; separately bought Keychron devices cannot share one.

**Q6 Max / K8 Max, 2.4 GHz:** set the side switch to 2.4G. If it does not
connect, hold Fn+4 for 4 seconds, then plug in the receiver.

**K8 Max, Bluetooth:** switch to BT, then hold Fn+1 (or 2 or 3) for 4–6
seconds to choose a host slot and pair. The keyboard stores three hosts. Then:

```sh
bluetoothctl
  scan on
  pair XX:XX:XX:XX:XX:XX
  trust XX:XX:XX:XX:XX:XX    # needed to reconnect without a login session
  connect XX:XX:XX:XX:XX:XX
```

Or use the blueman tray applet, and tick "Trusted".

**M3:** the switch has OFF, B (Bluetooth) and G (2.4 GHz). A connected cable
overrides it. To re-pair the receiver, unplug it, hold Left button + RGB
button for 4 seconds, then plug the receiver back in. It shows as
"Keychron M3" over Bluetooth.

**M6:** switch to 2.4G with its receiver plugged in.

On a dual-boot laptop, pairing the same Bluetooth slot from Windows
replaces the key Linux stored. Use a different slot (Fn+2) for Windows.

## Remapping keys and buttons

The udev rules (nixpkgs' `hardware.keyboard.qmk.keychronSupport`) give the
logged-in user hidraw access to vendor 0x3434. Keychron Launcher
(launcher.keychron.com) and usevia.app then work in Chromium (WebHID), over
the cable or the receiver; the web apps do not work over Bluetooth.
Changes are stored on the device.

Mouse side buttons can be changed in two places:

1. **On the mouse, in Keychron Launcher.** Changes are stored on the device,
   so they work on any computer. Because these mice stay on NixOS, that
   matters little here. I have not checked the per-button options for the
   M3 and M6.
2. **In Hyprland (recommended).** Leave the buttons as Back/Forward and bind
   them in `config/hypr/60-keybinds.lua`. That keeps the mapping in this
   repo. The side buttons arrive as `mouse:275` (back) and `mouse:276`
   (forward):

   ```lua
   -- with SUPER, so browser back/forward still work without it
   hl.bind(mod .. " + mouse:275", hl.dsp.exec_cmd("..."))
   hl.bind(mod .. " + mouse:276", hl.dsp.exec_cmd("..."))
   ```

   Check button codes with `wev` or `libinput debug-events`.

### Q6 Max microphone key

The key between Print Screen and the backlight key sent Keychron's Cortana
shortcut, `SUPER + C` (Zoom here). On the Windows layer it is now remapped, on
the keyboard itself, to F20, which XKB names `XF86AudioMicMute`: the existing
mic mute bind. This lives in the keyboard, not this repo, so set it again in
Launcher after a factory reset.

### Q6 Max keys above the numpad

Circle, triangle, square and cross send F13-F16 (evdev 183-186, XKB keycodes
191-194) from the stock keymap. They are bound in
`config/hypr/devices/devtower-intel.lua`, so nothing is remapped on the
keyboard; `config/hypr/KEYBINDS-devtower-intel.md` lists what each one does.

## Battery in Waybar

- **M6 8K:** `scripts/keychron-battery.py` asks the mouse every 5 minutes. `+`
  and green mean cable power; grey means it did not answer (asleep or out of
  range) and the last value is shown. Tested by cable (3434:D049) and
  through its Ultra-Link 8K receiver (3434:D028).
- **Q6 Max:** not possible on stock firmware 1.1.0, which has no battery query
  over the cable and ignores requests through the receiver. Fn+B shows the level
  on the keyboard's own lights. The ways round it are Bluetooth (devtower-intel
  has no adapter) or custom firmware (Keychron/qmk_firmware PR #576, unmerged and
  not reported on this board).

## Receiver firmware

Do not update a receiver that works: after d.3.0, some Linux users saw the
receiver appear as a joystick and lose input, which going back to d.2.4
fixed. The nixpkgs rules also strip the joystick flag from vendor 0x3434
input devices. The receiver flasher is a Windows tool, so run it on the
Windows side if an update is ever needed.

## Checks

```sh
lsusb -d 3434:                          # keyboard, mouse and receivers
ls -l /dev/hidraw*                      # the logged-in user should have access via ACL
bluetoothctl devices Trusted            # laptops: paired and trusted
journalctl -b -u bluetooth              # laptops: reconnects at boot
```

Known IDs (vendor 0x3434): Q6 Max ISO encoder 0x0861, K8 Max ISO 0x0A81
(RGB) / 0x0A84 (white). Mouse and receiver product IDs vary by model and
polling version.
