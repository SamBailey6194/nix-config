{ lib, pkgs, ... }:

# Home Manager for the work Mac (hosts/work-mac): the shared shell, terminal,
# Git and editor setup. It does not use home/stages, which are Hyprland-based.
{
  imports = [
    ./modules/shell.nix   # Zsh + Oh My Zsh
    ./modules/kitty.nix   # Terminal
    ./modules/git.nix     # Git settings
    ./modules/editor.nix  # Zed
    ./modules/neovim.nix
    ../modules/core/tmux.nix # same option names in NixOS and Home Manager
  ];

  home.stateVersion = "26.11";
  xdg.enable = true;

  # Premier is the only GitHub account used here, so it applies to every repo
  programs.git.settings.user = {
    name = "Sam-Premier";
    email = "sam.bailey@premier.org.uk";
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    config.global.hide_env_diff = true;
  };

  # Swift, Git's macOS headers and the iOS simulators come from Xcode.
  home.packages = with pkgs; [
    # CLI
    gh
    just
    eza
    jq

    # JavaScript / TypeScript
    nodejs_26
    fnm
    pnpm

    # Python
    python314
    uv

    # Rust. rustup ships a rust-analyzer proxy too; the real one wins.
    rustup
    (lib.hiPrio rust-analyzer)
    cargo-nextest # Neovim runs Rust tests with it

    # Linters and formatters the editors call by name
    ruff
    prettier
    shellcheck
    shfmt

    # Databases: the clients vim-dadbod shells out to (home/modules/neovim.nix)
    # and lazysql for Zed's ctrl-alt-d task (home/modules/editor.nix). No
    # DBeaver here; the Linux hosts get it from modules/software/development.nix.
    postgresql      # psql
    mariadb.client  # mariadb/mysql client only, no server
    sqlite
    lazysql
  ];

  # On macOS kitty otherwise keeps running after its last window closes, and
  # AeroSpace's terminal key starts a new instance each time.
  programs.kitty.settings.macos_quit_when_last_window_closed = true;

  home.sessionVariables = {
    EDITOR = "zeditor --wait";
    VISUAL = "zeditor --wait";
  };
}
