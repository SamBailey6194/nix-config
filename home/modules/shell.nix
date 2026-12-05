{ config, pkgs, lib, ... }:

{
  # Zsh shell configuration with Oh My Zsh
  # Integrated from existing .zshrc

  programs.zsh = {
    enable = true;
    dotDir = "${config.xdg.configHome}/zsh";
    enableCompletion = true;
    syntaxHighlighting.enable = true;
    autosuggestion.enable = true;

    # Oh My Zsh integration
    oh-my-zsh = {
      enable = true;
      theme = "robbyrussell";
      plugins = [
        "git"
        "docker"
        "docker-compose"
      ];
    };

    # PATH additions (sourced via .zshenv, works for all shell types)
    envExtra = ''
      export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/Android/Sdk/emulator:$HOME/Android/Sdk/platform-tools:$PATH"
    '';

    # Custom prompt (overrides robbyrussell theme)
    # Green arrow, cyan directory
    initContent = ''
      PROMPT='%F{green}%B→%b %F{cyan}%B%~%b%f '

      # Over SSH, lead with the host, e.g. "[ssh devtower-intel] → ~", so a
      # remote shell never passes for a local one (the laptop also tints
      # kitty while `ssh devtower` runs: home/laptop.nix).
      if [[ -n $SSH_CONNECTION ]]; then
        PROMPT='%F{magenta}%B[ssh %m]%b%f '"$PROMPT"
      fi

      # Cyan input text color
      autoload -U colors && colors
      precmd () { print -Pn "\e[93m" }

      # Keep cyan input color active during editing
      zle-keymap-select() { print -Pn "\e[93m" }
      zle-line-init() { print -Pn "\e[93m" }
      zle -N zle-keymap-select
      zle -N zle-line-init

      # Drop the autosuggestion when pasting. Oh My Zsh's bracketed-paste-magic
      # otherwise restores the suggestion fetched before the paste, so Right
      # arrow appends a stale history line (e.g. an old `rm -rf` target).
      # Appended here, after the plugin has set its default list.
      ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(bracketed-paste)

      # DDEV completions (if ddev is installed)
      if command -v ddev &> /dev/null; then
        eval "$(ddev completion zsh)"
      fi

      # fnm (Fast Node Manager) for per-project Node.js versions
      # Auto-switches when cd-ing into a directory with .node-version or .nvmrc
      if command -v fnm &> /dev/null; then
        eval "$(fnm env --use-on-cd)"
      fi
    '';

    # Shell aliases
    shellAliases = {
      # Claude Code with custom TMPDIR
      claude = "TMPDIR=${config.home.homeDirectory}/.claude/tmp claude";
      code = "TMPDIR=${config.home.homeDirectory}/.claude/tmp code";

      # Zed editor (nixpkgs installs as 'zeditor' to avoid name conflict)
      zed = "zeditor";

      # Claude Code Monitor — start the local monitor server in a clean terminal
      ccm = "cd ${config.home.homeDirectory}/Repos/claude-code-monitor && clear && npm start";
    };

    # Session variables
    sessionVariables = {
      # Browser (Zen is the default browser on this system)
      BROWSER = "zen-beta";

      # UV package manager - use copy mode for cross-filesystem installs
      UV_LINK_MODE = "copy";

      # Syntek - root directory for large local data
      SYNTEK_DATA_ROOT = "/mnt/data";

      # Justfile - accessible from any directory
      JUST_JUSTFILE = "$HOME/Repos/personal/nix-config/justfile";
      JUST_WORKING_DIRECTORY = "$HOME/Repos/personal/nix-config";

      # Android SDK (if you use React Native or Android development)
      ANDROID_HOME = "$HOME/Android/Sdk";

      # Claude Code - context window size for the context-threshold handoff hook
      CLAUDE_CONTEXT_WINDOW = "1000000";


      # Claude Code OAuth Token
      # Note: In Phase 2, this should be moved to secrets management
      # For now, set it manually or via environment.d
      # CLAUDE_CODE_OAUTH_TOKEN will be set via systemd user environment
    };
  };


  # Starship prompt (alternative to Oh My Zsh themes)
  # Disabled by default since you're using custom PROMPT
  # Uncomment to use Starship instead of robbyrussell
  # programs.starship = {
  #   enable = true;
  #   enableZshIntegration = true;
  # };
}
