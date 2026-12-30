{ lib, pkgs, inputs, ... }:

# Employer-issued MacBook (Apple silicon). Bare minimum: development, browsers
# and Microsoft 365. No agenix secrets, VPNs, accountability stack or creative
# apps. Setup steps: docs/MACOS.md
let
  # Must match the macOS account's short name (`whoami` on the Mac).
  username = "sam-mac";
in
{
  imports = [
    inputs.home-manager.darwinModules.home-manager
    ./aerospace.nix # tiling window manager
    ../../modules/software/speedtest.nix # `just speedtest`
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";
  nixpkgs.config.allowUnfree = true;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.optimise.automatic = true;
  nix.gc = {
    automatic = true;
    options = "--delete-older-than 14d";
  };

  system.primaryUser = username;
  users.users.${username}.home = "/Users/${username}";

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "hm-backup";
    users.${username} = import ../../home/work-mac.nix;
  };

  # nix-darwin normally refuses to activate at all until Homebrew is installed.
  # This makes it skip the apps instead, so the first rebuild can go without.
  system.activationScripts.preActivation.text = "export INSTALLING_HOMEBREW=1";

  # GUI apps. nix-darwin does not install Homebrew itself. A failed app install
  # stops the rebuild before Home Manager runs, so do the first rebuild without
  # Homebrew (docs/MACOS.md).
  homebrew = {
    enable = true;
    enableZshIntegration = true;
    # Never remove apps the employer (or you) installed outside this list.
    onActivation.cleanup = "none";

    # Delete any line the employer already installs through device management.
    casks = [
      "microsoft-office" # Outlook, Word, Excel, PowerPoint, OneNote
      "onedrive"         # not part of the microsoft-office cask
      "microsoft-teams"
      "replit"
      # Browsers (Safari comes with macOS)
      "zen"
      "brave-browser"
      "firefox@developer-edition"
      "librewolf"
    ];

    # Need an App Store sign-in first.
    masApps = {
      Xcode = 497799835;
      WireGuard = 1451685025; # tunnel for `ssh devtower`; holds its own keys
    };
  };

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono # kitty
    ubuntu-classic            # Zed (Ubuntu Mono)
  ];

  # GitHub with the Premier account's key, and `ssh devtower`
  # over the WireGuard app's tunnel (hosts/devtower-intel/mac-tunnel.nix)
  programs.ssh = {
    extraConfig = ''
      Host github.com
        IdentityFile ~/.ssh/github-work-mac-premier
        IdentitiesOnly yes

      Host devtower
        HostName 10.202.0.1
        User sam-desktop
        IdentityFile ~/.ssh/ssh-devtower-login-work-mac
        IdentitiesOnly yes

      Host *
        IgnoreUnknown UseKeychain
        UseKeychain yes
        AddKeysToAgent yes
        ServerAliveInterval 60
    '';
    knownHosts = import ../../modules/core/github-known-hosts.nix { inherit lib; } // {
      # devtower-intel's host key (secrets/secrets.nix)
      devtower = {
        hostNames = [ "devtower" "10.202.0.1" ];
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKaigOYGwcCh1ULTD94VhW76hJ3mffg9vkaqmoZC218d";
      };
    };
  };

  # Touch ID for sudo, including inside tmux
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
  };

  system.defaults = {
    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      AppleShowAllExtensions = true;
      ApplePressAndHoldEnabled = false; # hold a key to repeat it, not the accent menu
      # These corrupt code and commands typed into ordinary text fields
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
    };
    finder.ShowPathbar = true;
  };

  # nix-darwin's own version number, not the macOS one. Do not bump.
  system.stateVersion = 7;
}
