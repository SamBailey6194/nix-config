{ ... }:

# tmux on every host and every install stage (imported from nix-settings.nix,
# which all configurations share). Useful over SSH, e.g. the laptop thin client
# keeping long-running jobs alive on devtower.
{
  programs.tmux = {
    enable = true;
    clock24 = true;
    historyLimit = 50000;
    escapeTime = 10; # no lag on Esc in vim/neovim
    baseIndex = 1;
    terminal = "tmux-256color";
    extraConfig = ''
      set -g mouse on
      set -g renumber-windows on
      set -ga terminal-overrides ",xterm-kitty:RGB,*256col*:RGB"
    '';
  };
}
