{ config, pkgs, ... }:

{
  # Stage 6: Full configuration for laptop-intel
  # User: sam-laptop
  # Hardware: Intel i5-10210U, 32GB RAM, Intel UHD Graphics

  imports = [
    ./stages/full.nix
  ];

  # Device-specific Hyprland configuration (Lua config provider)
  #
  # Declared through extraLuaFiles rather than home.file so Home Manager emits the
  # matching `require("90-device")` in the generated hyprland.lua. A plain
  # home.file drop would land in ~/.config/hypr but would never be required, so
  # the device overrides would silently do nothing.
  #
  # Home Manager sorts the autoLoad requires alphabetically, so the 90- prefix
  # guarantees this file is required LAST — after 10-base .. 80-autostart — and
  # therefore wins over the shared defaults.
  # Device-specific settings (monitors, extra workspaces, power tuning, etc.)
  # live in config/hypr/devices/laptop-intel.lua
  wayland.windowManager.hyprland.extraLuaFiles."90-device" = {
    content = ../config/hypr/devices/laptop-intel.lua;
    autoLoad = true;
  };

  # Copy D&D session recordings (meeting-notes dndDir) to devtower-intel over
  # the wg-devtower tunnel, using the `devtower` ssh alias
  # (modules/network/wireguard-devtower.nix). Only new or changed files are
  # sent; no --delete, so recordings cleared off the laptop stay on the
  # desktop. --mkpath creates ~/Documents/DnD there on the first run;
  # --partial lets an interrupted run resume a large recording.
  # Tint kitty's background while an `ssh devtower` session is open, so a
  # desktop shell (or nvim) is obvious at a glance; the prompt there also
  # starts with "[ssh devtower-intel]" (home/modules/shell.nix). OSC 11 sets
  # the background, OSC 111 restores kitty's theme colour once ssh exits,
  # including after a dropped connection. Any ssh with `devtower` among its
  # arguments counts; other hosts and non-kitty terminals are untouched.
  # Hooks into the shared ssh() wrapper (tmux on login: home/modules/shell.nix).
  programs.zsh.initContent = ''
    _ssh_before() {
      local arg
      _ssh_tinted=0
      [[ -t 1 && $TERM == xterm-kitty ]] || return 0
      for arg in "$@"; do
        if [[ $arg == devtower ]]; then
          printf '\e]11;#2a1b36\e\\'
          _ssh_tinted=1
          return 0
        fi
      done
    }
    _ssh_after() {
      (( _ssh_tinted )) && printf '\e]111\e\\'
      _ssh_tinted=0
    }
  '';

  programs.zsh.shellAliases.dndsync =
    "rsync -avh --progress --partial --mkpath ~/Documents/DnD/ devtower:Documents/DnD/";
}
