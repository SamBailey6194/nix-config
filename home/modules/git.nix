{ config, pkgs, lib, ... }:

{
  # Git settings shared by every machine. Identity is set elsewhere:
  # git-accounts.nix (NixOS, one account per directory) or home/work-mac.nix.

  programs.git = {
    enable = true;

    # Git LFS: installs git-lfs and writes the [filter "lfs"] config, so repos
    # that track files with LFS check out real content rather than pointer files.
    lfs.enable = true;

    # Git settings (unified config)
    settings = {
      # Core settings
      core = {
        editor = "zeditor --wait";
        autocrlf = "input";
        # -F quits if output fits one screen, -R keeps colours,
        # -X leaves the output on screen after quitting
        pager = "less -FRX";
      };

      # Init settings
      init = {
        defaultBranch = "main";
        # Repos with no remote yet use SHA-256. Repos with a remote follow it:
        # `git clone` keeps the remote's format, and `git init-remote <url>`
        # (below) probes the remote and initialises with its format. Use that
        # instead of `git init` + `git remote add`: a SHA-256 repo can't push
        # to a SHA-1 remote such as GitHub.
        defaultObjectFormat = "sha256";
      };

      # Commit settings
      commit = {
        template = "~/.gitmessage";
      };

      # Push settings
      push = {
        autoSetupRemote = true;
        default = "current";
      };

      # Pull settings
      pull = {
        rebase = true;
      };

      # Fetch settings
      fetch = {
        prune = true;
      };

      # Diff settings
      diff = {
        colorMoved = "default";
      };

      # Merge settings
      merge = {
        conflictstyle = "diff3";
      };

      # Aliases
      alias = {
        st = "status";
        co = "checkout";
        br = "branch";
        ci = "commit";
        lg = "log --oneline --graph --decorate -20";
        last = "log -1 HEAD";
        unstage = "reset HEAD --";
        amend = "commit --amend --no-edit";
        undo = "reset --soft HEAD~1";
      };
    };
  };

  # `git init-remote <url> [dir]`: init with the remote's object format
  # (sha1/sha256) and add it as origin. Git runs git-<name> from PATH as a
  # subcommand.
  home.packages = [
    (pkgs.writeShellApplication {
      name = "git-init-remote";
      runtimeInputs = [ pkgs.git pkgs.coreutils pkgs.gnugrep ];
      text = builtins.readFile ../../scripts/git-init-remote.sh;
    })
  ];

  # Git commit message template
  home.file.".gitmessage".text = ''

    # Title: Summary, imperative, start upper case, don't end with a period
    # No more than 50 chars. #### 50 chars is here:  #

    # Body: Explain *what* and *why* (not *how*).
    # Wrap at 72 chars. ################################## 72 chars is here: #

    # Files changed:
    #

    # Still to do:
    #

    # Types: feat, fix, docs, style, refactor, test, chore
    # Example: feat: add user authentication

    # Breaking changes: Start body with "BREAKING CHANGE:"

    # At the end: Include Co-authored-by for all contributors.
    # Co-authored-by: name <user@example.com>
  '';

  # Git hooks (if you have pre-commit hooks)
  # Note: These will be managed in Phase 2 via secrets if they contain sensitive data
  # For now, we'll just ensure the directory exists
  home.file.".config/git/hooks/.keep".text = "";
}
