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
    initContent = lib.mkMerge [
      (''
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
      '')
      # After every integration (fzf binds CTRL+R too): atuin owns it.
      (lib.mkOrder 2100 ''
        bindkey '^R' atuin-search
      '')
    ];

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

      # Man pages through bat (syntax colours); MANROFFOPT keeps bold/underline.
      MANPAGER = "sh -c 'col -bx | bat -l man -p'";
      MANROFFOPT = "-c";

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


  # ── Terminal tools: fzf, zoxide, bat, ripgrep, fd ─────────────────────────
  # Installed and wired into zsh here (every host with this module, the work
  # Mac too), not only put on PATH:
  #   fzf     CTRL+R history search, CTRL+T insert files, ALT+C cd into a
  #           directory; file lists come from fd (hidden files, no .git), with
  #           bat previews for files and eza trees for directories. Works the
  #           same in kitty and tmux (no binding of either uses these keys;
  #           tmux passes kitty's true colour on, modules/core/tmux.nix)
  #   zoxide  `z part-of-path` jumps to the best match of directories you
  #           visit, `zi` picks one with fzf; plain `cd` is unchanged
  #   bat     cat with syntax highlighting and git changes; also the man pager
  #           (`cat` itself is left alone, for scripts and pastes)
  #   ripgrep `rg`, smart case (lower case matches any case)
  #   fd      `fd`, a faster find that respects .gitignore
  #   atuin   CTRL+R: full-text history search with directory, exit code and
  #           duration (replaces fzf's CTRL+R; Up arrow stays plain history).
  #           Local only: no account, no sync, no update check
  #   tldr    tealdeer: example-first cheat sheets (`tldr tar`)
  #   dust    `dust`: what uses the space, as a sorted tree (du)
  #   duf     `duf`: filesystems and usage as a table (df)
  #   procs   `procs`: coloured, searchable process list, ports, tree (ps)
  #   sd      `sd 'old' 'new' FILE`: find and replace without sed escaping
  #   glow    `glow README.md`: Markdown rendered in the terminal
  #   yq      `yq`: jq-style queries for YAML, TOML and XML (mikefarah/yq)
  #   watchexec `watchexec -e nix just check`: rerun on file changes
  # Git's own (delta pager, lazygit, difftastic) are in home/modules/git.nix.
  programs.fzf = {
    enable = true;
    enableZshIntegration = true;
    defaultCommand = "fd --type f --hidden --exclude .git";
    fileWidgetCommand = "fd --type f --hidden --exclude .git";
    fileWidgetOptions = [ "--preview 'bat --color=always --style=numbers --line-range=:300 {}'" ];
    # Inside tmux the pickers open as a centred tmux popup over the pane; in a
    # plain kitty window (no $TMUX) they stay inline below the prompt.
    tmux = {
      enableShellIntegration = true;
      shellIntegrationOptions = [ "-p 80%,60%" ];
    };
    changeDirWidgetCommand = "fd --type d --hidden --exclude .git";
    # eza comes with the dev stage; plain ls before that
    changeDirWidgetOptions = [ "--preview '(eza --tree --level=2 --color=always {} 2>/dev/null || ls -A {}) | head -100'" ];
  };

  programs.zoxide = {
    enable = true;
    enableZshIntegration = true;
  };

  programs.bat.enable = true;

  programs.ripgrep = {
    enable = true;
    arguments = [ "--smart-case" ];
  };

  programs.fd.enable = true;

  programs.atuin = {
    enable = true;
    enableZshIntegration = true;
    settings = {
      auto_sync = false;
      update_check = false;
      enter_accept = false;   # Enter puts the command on the prompt to edit; Enter again runs it
      style = "compact";
      bind_up_arrow = false;  # Up arrow keeps zsh's own history
      bind_ctrl_r = true;
    };
  };

  programs.tealdeer = {
    enable = true;
    settings.updates.auto_update = true;  # fetches the pages on first use, then weekly
  };

  home.packages = with pkgs; [ dust duf procs sd glow yq-go watchexec ];

  # Starship prompt (alternative to Oh My Zsh themes)
  # Disabled by default since you're using custom PROMPT
  # Uncomment to use Starship instead of robbyrussell
  # programs.starship = {
  #   enable = true;
  #   enableZshIntegration = true;
  # };
}
