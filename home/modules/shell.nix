{ config, pkgs, lib, ... }:

let
  inherit (pkgs.stdenv.hostPlatform) isLinux;

  # Android Studio's default SDK location on each system
  androidSdk = if isLinux then "$HOME/Android/Sdk" else "$HOME/Library/Android/sdk";
in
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
      export PATH="$HOME/.local/bin:$HOME/.cargo/bin:${androidSdk}/emulator:${androidSdk}/platform-tools:$PATH"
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

      # Interactive `ssh <host>` lands in a persistent tmux session ("main")
      # on the far end, so a dropped Wi-Fi or tunnel never kills a long job:
      # reconnect and you are back where you were. Works for any host with
      # tmux (all of ours: modules/core/tmux.nix) and falls back to a plain
      # login shell where tmux is missing or rejects $TERM. Only this zsh
      # function changes; git, rsync, scp, sshfs and Zed call the ssh binary
      # directly, and `ssh host cmd`, -N, -T, -W, -f, -s and friends pass
      # through untouched. Bypass once with `command ssh host` or
      # SSH_NO_TMUX=1. Detach with Ctrl-b d.
      _ssh_tmux_cmd='if command -v tmux >/dev/null 2>&1; then tmux new-session -A -s main || TERM=xterm-256color tmux new-session -A -s main || exec "$SHELL" -l; else exec "$SHELL" -l; fi'

      # True for a plain login, `ssh [options] host`: no remote command and
      # no option that never wants a shell.
      _ssh_wants_shell() {
        local arg rest c
        while (( $# )); do
          arg=$1; shift
          case $arg in
            --) (( $# == 1 )); return ;;
            -?*)
              rest=$arg[2,-1]
              while [[ -n $rest ]]; do
                c=$rest[1]; rest=$rest[2,-1]
                case $c in
                  [NTWOQGVfs]) return 1 ;;
                  # Options taking a value: attached (-p22) or the next word
                  [BbcDEeFIiJLlmoPpRSw]) [[ -z $rest ]] && (( $# )) && shift; break ;;
                esac
              done ;;
            *) (( $# == 0 )); return ;;
          esac
        done
        return 1
      }

      # Hosts can hook in with _ssh_before/_ssh_after (home/laptop.nix tints
      # kitty for devtower); both get the final ssh arguments.
      ssh() {
        if [[ -t 0 && -t 1 && -z $SSH_NO_TMUX ]] && _ssh_wants_shell "$@"; then
          set -- -t "$@" "$_ssh_tmux_cmd"
        fi
        (( $+functions[_ssh_before] )) && _ssh_before "$@"
        command ssh "$@"
        local rc=$?
        (( $+functions[_ssh_after] )) && _ssh_after "$@"
        return $rc
      }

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
      # Zed editor (nixpkgs installs as 'zeditor' to avoid name conflict)
      zed = "zeditor";
    }
    # The Mac (home/work-mac.nix) has no Claude Code setup or data drive
    // lib.optionalAttrs isLinux {
      # Claude Code with custom TMPDIR
      claude = "TMPDIR=${config.home.homeDirectory}/.claude/tmp claude";
      code = "TMPDIR=${config.home.homeDirectory}/.claude/tmp code";

      # Claude Code Monitor — start the local monitor server in a clean terminal
      ccm = "cd ${config.home.homeDirectory}/Repos/claude-code-monitor && clear && npm start";
    };

    # Session variables
    sessionVariables = {
      # UV package manager - use copy mode for cross-filesystem installs
      UV_LINK_MODE = "copy";

      # Justfile - accessible from any directory
      JUST_JUSTFILE = "$HOME/Repos/personal/nix-config/justfile";
      JUST_WORKING_DIRECTORY = "$HOME/Repos/personal/nix-config";

      # Android SDK (if you use React Native or Android development)
      ANDROID_HOME = androidSdk;

      # Claude Code - context window size for the context-threshold handoff hook
      CLAUDE_CONTEXT_WINDOW = "1000000";


      # Claude Code OAuth Token
      # Note: In Phase 2, this should be moved to secrets management
      # For now, set it manually or via environment.d
      # CLAUDE_CODE_OAUTH_TOKEN will be set via systemd user environment
    }
    // lib.optionalAttrs isLinux {
      # Browser (Zen is the default browser; macOS has its own setting)
      BROWSER = "zen-beta";

      # Syntek - root directory for large local data
      SYNTEK_DATA_ROOT = "/mnt/data";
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
