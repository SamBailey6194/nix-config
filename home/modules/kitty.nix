{ ... }:

{
  # Kitty terminal (launched via Super+Return — see config/hypr/60-keybinds.lua)
  programs.kitty = {
    enable = true;
    themeFile = "tokyo_night_night";  # Using themeFile instead of deprecated theme
    font = {
      name = "JetBrainsMono Nerd Font";
      size = 14;
    };
    settings = {
      confirm_os_window_close = 0;
      enable_audio_bell = false;
      window_padding_width = 4;
    };

    # Font size controls.
    #
    # kitty's built-in decrease binding is `ctrl+shift+minus`, which does not
    # fire on every layout: holding Shift turns `-` into `_`, and the key is
    # then reported as `underscore` rather than `minus`, so the default map
    # never matches. Increase works because kitty ships both `equal` and
    # `plus`. Bind every spelling so both directions work on the gb laptop
    # keyboard and the us HyperX.
    #
    # `all` applies the change to every kitty window, not just the focused
    # one. ctrl+shift+backspace resets to the configured size above — which is
    # also how to undo a runtime change without restarting, since
    # change_font_size is not persisted.
    keybindings = {
      "ctrl+shift+equal" = "change_font_size all +1.0";
      "ctrl+shift+plus" = "change_font_size all +1.0";
      "ctrl+shift+kp_add" = "change_font_size all +1.0";
      "ctrl+shift+minus" = "change_font_size all -1.0";
      "ctrl+shift+underscore" = "change_font_size all -1.0";
      "ctrl+shift+kp_subtract" = "change_font_size all -1.0";
      "ctrl+shift+backspace" = "change_font_size all 0";

      # Multi-line zsh commands without running them (zsh is in emacs mode):
      #   shift+enter       sends Alt+Enter (\e\r): zsh inserts a newline
      #   ctrl+shift+enter  types `\`, then Ctrl+V Ctrl+J: a literal newline
      #                     after a continuation backslash
      # Only in the normal/application keyboard modes, i.e. a plain shell.
      # Programs that turn on the kitty keyboard protocol (Neovim, Claude
      # Code) still get the real Shift+Enter; Neovim's terminal mode maps
      # it to the same bytes itself (home/modules/neovim.nix). The second
      # map replaces kitty's default kitty_mod+enter (new_window), which
      # Hyprland's own window management makes redundant.
      "shift+enter" = "send_text normal,application \\e\\r";
      "ctrl+shift+enter" = "send_text normal,application \\\\\\x16\\n";
    };
  };
}
