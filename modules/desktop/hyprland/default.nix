{ config, lib, pkgs, inputs, ... }:

{
  imports = [
    ../../software/transcription.nix
    ../../software/browsers.nix
    ../../security/download-antivirus.nix
  ];

  # Hyprland Wayland Compositor Configuration

  # Enable Hyprland
  #
  # The package comes from our nixpkgs, NOT the `hyprland` flake input. That
  # input does not follow nixpkgs, so its build links an older glibc than
  # the Mesa in /run/opengl-driver. When the nixpkgs bump to e7439b6 moved
  # Mesa to 26.2.4 (built against glibc 2.43+), libgbm inside Hyprland could
  # no longer load the system's dri_gbm.so ("GLIBC_2.43 not found") and
  # Hyprland aborted at start with "Cannot create a GBM Allocator". The
  # nixpkgs build always shares glibc and Mesa with the rest of the system.
  programs.hyprland = {
    enable = true;
    package = pkgs.hyprland;
    xwayland.enable = true;
  };

  # Display Manager (graphical login screen)
  # Using greetd with tuigreet - lightweight and Wayland-native
  services.greetd = {
    enable = true;
    settings = {
      default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd start-hyprland";
        user = "greeter";
      };
    };
  };

  # Secret Service for the session, so agy, Codex, gh and Brave keep sign-ins
  # in the keyring rather than plaintext fallback files. The module enables
  # pam_gnome_keyring for `login`, which greetd's PAM stack includes, so the
  # keyring unlocks with the login password. Its gcr SSH agent stays off:
  # modules/core/ssh-config.nix already runs the OpenSSH agent.
  services.gnome.gnome-keyring.enable = true;
  services.gnome.gcr-ssh-agent.enable = false;

  # XDG Portal configuration
  # NOTE: programs.hyprland.enable already sets up xdg-desktop-portal-hyprland
  # We just need to add GTK portal and configure the portal selection
  #
  # FILE CHOOSER: Yazi via termfilechooser, GTK as the fallback.
  #
  # The list is a preference order that xdg-desktop-portal resolves when IT
  # starts: gtk is used only if termfilechooser is not installed or does not
  # offer FileChooser. It is NOT a runtime fallback — if the Yazi picker
  # fails, the request fails; nothing retries with GTK. To get the GTK
  # dialog back without a rebuild, create
  # ~/.config/xdg-desktop-portal/hyprland-portals.conf containing
  #   [preferred]
  #   default=*
  #   org.freedesktop.impl.portal.FileChooser=gtk
  # then `systemctl --user restart xdg-desktop-portal.service`; delete the
  # file and restart again to undo. For good: drop termfilechooser below.
  #
  # The picker's own config (terminal, start dir) is user-level, in
  # home/modules/file-manager.nix — termfilechooser never reads /etc/xdg.
  #
  # `default = "*"` stays: it is what currently routes Secret to the
  # gnome-keyring portal, which hyprland-portals.conf (hyprland;gtk) would not.
  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
      xdg-desktop-portal-termfilechooser
    ];
    config.common = {
      default = "*";
      "org.freedesktop.impl.portal.FileChooser" = [ "termfilechooser" "gtk" ];
    };
  };

  # Required packages for Hyprland ecosystem
  environment.systemPackages = with pkgs; [
    # Hardware stress testing (see the block after the hyprlock PAM service)
    (callPackage ../../../pkgs/stresstest.nix { })
    stress-ng
    s-tui
    glmark2
    vkmark

    # GSettings schemas (fixes "does not exist" warnings for cursor-theme/cursor-size)
    gsettings-desktop-schemas
    glib

    # Wayland utilities
    wayland
    wayland-protocols
    wayland-utils
    wl-clipboard
    xclip               # X11 clipboard, for XWayland apps and tools that only know xclip

    # Hyprland ecosystem
    hyprpaper           # Wallpaper daemon
    hypridle            # Idle daemon
    hyprlock            # Screen locker
    hyprpicker          # Color picker

    # Screenshot tools
    grim                # Screenshot tool
    slurp               # Region selector
    swappy              # Screenshot editor

    # Status bar
    waybar

    # Application launcher
    wofi

    # Notification daemon
    dunst

    # Terminal emulator
    kitty

    # Image viewer
    imv

    # PDF viewer
    zathura

    # Network management
    networkmanagerapplet

    # Audio control
    pavucontrol

    # Bluetooth
    blueman
  ];

  # Enable required services
  services.dbus.enable = true;
  services.udisks2.enable = true;
  services.gvfs.enable = true;

  # /mnt/usb: removable drives, as udiskie mounts them on plug-in (udisks2
  # mounts under /run/media/<user>/<label>; it has no setting for another
  # base). A link rather than a second mount, so udiskie's notifications, tray
  # icon and LUKS prompts stay. Dangling until the first drive is mounted
  # (udisks2 creates the directory then). `just usb-eject` unmounts and powers
  # a drive off. Only on a host with one login user, whose drives these are.
  systemd.tmpfiles.rules =
    let users = builtins.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
    in lib.optional (builtins.length users == 1) "L+ /mnt/usb - - - - /run/media/${builtins.head users}";

  # Polkit (for privilege escalation)
  security.polkit.enable = true;

  # PAM stack for hyprlock.
  #
  # hyprlock authenticates against the PAM service named "hyprlock". Without an
  # /etc/pam.d/hyprlock, PAM falls through to /etc/pam.d/other, which on NixOS
  # is pam_deny for auth - so the lock screen would come up and then reject the
  # correct password, with no way back into the session except a TTY. An empty
  # attrset gets the NixOS default stack (pam_unix), matching what the swaylock
  # module generates.
  #
  # Deliberately not programs.hyprlock.enable: that also flips on
  # services.hypridle, whose system-level user unit would shadow (and be
  # shadowed by) the one home-manager already writes to ~/.config/systemd/user.
  # The package is in environment.systemPackages above; PAM is the only piece
  # that has to come from the system side.
  security.pam.services.hyprlock = { };

  # Hardware stress testing, on every host's desktop stage and up (this is the
  # module they all import). Each tool loads a different part:
  #   memtest86+   RAM, from the boot menu (nothing else may be running)
  #   stress-ng    CPU, caches and memory from Linux: `stress-ng --cpu 0 -t 10m`
  #   s-tui        terminal graph of load, clocks, temperatures and power, with
  #                its own stress mode: watch for throttling under load
  #   glmark2      OpenGL GPU benchmark: `glmark2-wayland` inside Hyprland
  #   vkmark       Vulkan GPU benchmark: `vkmark --winsys wayland`
  #   stresstest   all of the above in one command (`just stresstest`): CPU
  #                and GPU load together, or --cpu / --gpu alone, beside s-tui
  #                and nvtop in tmux, then a summary of peak temperatures,
  #                clocks, throttling and scores (docs/STRESS-TEST.md). It
  #                pins its own copies of these tools, so it works on its own.
  # nvtop (modules/hardware/*) watches GPU temperature and clocks alongside.
  # The packages are in environment.systemPackages above.

  # Memtest86+ as a systemd-boot menu entry. Tied to systemd-boot because that
  # is what boots these hosts today; devtower-intel's rEFInd menu
  # (modules/boot/refind) is not in use yet and would need its own entry.
  boot.loader.systemd-boot.memtest86.enable = config.boot.loader.systemd-boot.enable;

  # Enable sound
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Fonts
  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    font-awesome
    nerd-fonts.jetbrains-mono
    nerd-fonts.fira-code
    nerd-fonts.hack
  ];

  # Session variables
  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1"; # Hint electron apps to use Wayland
    WLR_NO_HARDWARE_CURSORS = "1"; # Fix cursor rendering on some hardware

    # GTK 3 apps only use the portal file chooser (Yazi, via termfilechooser
    # above) when this is set; GTK 4, Firefox 149+, Chromium/Brave and
    # Electron use the portal by default. It has to be system-wide:
    # greetd starts Hyprland through /bin/sh sourcing /etc/profile, so Home
    # Manager's sessionVariables (sourced only by zsh) never reach apps
    # launched from keybinds or wofi.
    GTK_USE_PORTAL = "1";
  };
}
