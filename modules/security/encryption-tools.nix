{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.security.encryptionTools;
in
{
  options.security.encryptionTools = {
    enable = mkEnableOption "Encryption and security tools suite";

    enableGPG = mkOption {
      type = types.bool;
      default = true;
      description = "Install GPG for email and file encryption";
    };

    enableVeraCrypt = mkOption {
      type = types.bool;
      # Off by default: veracrypt is unfree, is not in the binary cache (so it
      # is a long local source build) and pulls in a wxGTK GUI. cryptsetup
      # opens VeraCrypt volumes without it (`cryptsetup open --type tcrypt
      # --veracrypt`), which is how devtower-intel unlocks its 4TB data pair.
      default = false;
      description = "Install VeraCrypt for creating and opening VeraCrypt containers";
    };

    enable7Zip = mkOption {
      type = types.bool;
      default = true;
      description = "Install 7-Zip for encrypted archives";
    };

    enableGocryptfs = mkOption {
      type = types.bool;
      default = true;
      description = "Install gocryptfs for per-folder encryption";
    };

    enableAge = mkOption {
      type = types.bool;
      default = true;
      description = "Install age for modern file encryption";
    };

    enableTomb = mkOption {
      type = types.bool;
      default = true;
      description = "Install Tomb, a LUKS-based encrypted container wrapper";
    };

    enableYubikey = mkOption {
      type = types.bool;
      default = false;
      description = "Install YubiKey tools for hardware security keys";
    };

    gpg = {
      pinentryFlavor = mkOption {
        # gtk2 is gone: nixpkgs removed pinentry-gtk2 with the GTK2 engine.
        type = types.enum [ "curses" "qt" "gnome3" ];
        default = "curses";
        description = "Pinentry interface for GPG passphrase entry";
      };

      enableSSHSupport = mkOption {
        type = types.bool;
        default = false;
        description = "Use GPG agent for SSH authentication";
      };

    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        # modules/core/ssh-config.nix runs the OpenSSH agent on every host,
        # and only one agent can own SSH_AUTH_SOCK. nixpkgs asserts the same
        # thing, but this message says which option to change.
        assertion = cfg.enableGPG && cfg.gpg.enableSSHSupport -> !config.programs.ssh.startAgent;
        message = "security.encryptionTools.gpg.enableSSHSupport conflicts with programs.ssh.startAgent (set in modules/core/ssh-config.nix); turn one of them off.";
      }
    ];

    # Core encryption tools
    environment.systemPackages = with pkgs; [
      # LUKS management
      cryptsetup
    ]
    # GPG suite; paperkey prints a secret key as text for an offline backup.
    ++ optionals cfg.enableGPG [ gnupg paperkey ]
    # Archive encryption
    ++ optional cfg.enable7Zip p7zip
    # Container encryption (VeraCrypt GUI and CLI)
    ++ optional cfg.enableVeraCrypt veracrypt
    # Per-folder encryption
    ++ optional cfg.enableGocryptfs gocryptfs
    # Modern encryption
    ++ optional cfg.enableAge age
    # LUKS container wrapper (needs sudo for each open/close)
    ++ optional cfg.enableTomb tomb
    # Hardware security
    ++ optionals cfg.enableYubikey [ yubikey-manager yubikey-personalization ];

    # GPG agent. The pinentry choice is written into the agent's settings by
    # the NixOS gnupg module itself, so no gpg-agent.conf is shipped here.
    programs.gnupg.agent = mkIf cfg.enableGPG {
      enable = true;
      enableSSHSupport = cfg.gpg.enableSSHSupport;
      pinentryPackage = pkgs."pinentry-${cfg.gpg.pinentryFlavor}";
    };

    # Hardened per-user gpg.conf settings belong in Home Manager
    # (programs.gpg.settings): NixOS never copies /etc/skel for declarative
    # users, and a system tmpfiles rule cannot create per-user ~/.gnupg (its
    # %u specifier is the user running tmpfiles, i.e. root). gpg creates
    # ~/.gnupg with mode 0700 on first use anyway.

    # FUSE (fusermount3 setuid wrapper) for gocryptfs and VeraCrypt. Only the
    # wrapper is needed; user_allow_other stays off, see folder-encryption.nix.
    programs.fuse.enable = mkIf (cfg.enableGocryptfs || cfg.enableVeraCrypt) true;

    # YubiKey udev rules
    services.udev.packages = mkIf cfg.enableYubikey [ pkgs.yubikey-personalization ];

    # PCSCD service for YubiKey
    services.pcscd.enable = mkIf cfg.enableYubikey true;
  };
}
