{ config, pkgs, inputs, ... }:

{
  # STAGE 5: CREATIVE SOFTWARE (laptop-intel)
  # Adds: GIMP, Inkscape, Krita (Intel UHD Graphics - NO DaVinci Resolve)
  # DaVinci Resolve Studio requires AMD/NVIDIA GPU
  # Affinity Apps via affinity-nix (Wine-based)

  imports = [
    # Previous stages
    ./hardware-configuration.nix

    # Core modules
    ../../modules/core/nix-settings.nix
    ../../modules/storage/disk-health.nix  # smartd on every drive, smartctl/nvme, just disk-health
    ../../modules/hardware/intel-laptop.nix
    ../../modules/users/laptop.nix

    # Desktop + SSH
    ../../modules/desktop/hyprland
    ../../modules/core/ssh-config.nix

    # Development
    ../../modules/software/browsers.nix
    ../../modules/software/development.nix

    # Productivity
    ../../modules/software/office.nix
    ../../modules/software/communication.nix
    ../../modules/software/media.nix
    ../../modules/software/craft-apps.nix # ArtCraft Craft apps (PhotoCraft, VectorCraft, ...)
  ];

  # Device identity
  networking.hostName = "laptop-intel";

  # Boot Loader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Networking
  networking.networkmanager.enable = true;

  # Time Zone & Locale
  time.timeZone = "Europe/London";
  i18n.defaultLocale = "en_GB.UTF-8";

  # System packages + creative tools
  environment.systemPackages = with pkgs; [
    # Core
    vim
    wget
    git
    htop
    tree
    btop
    fastfetch

    # Creative (limited - Intel GPU)
    # blender              # 3D creation suite
    gimp                 # Image editing
    inkscape             # Vector graphics
    krita                # Digital painting
    # kdenlive           # Video editing (lighter than DaVinci)
    # Affinity Apps (via overlay — see nix-settings.nix)
    affinity-designer
    affinity-photo
    affinity-publisher
  ];

  # Enable zsh
  programs.zsh.enable = true;

  # System State Version
  system.stateVersion = "24.11";
}
