{ config, pkgs, inputs, ... }:

{
  imports = [
    # Hardware
    ./hardware-configuration.nix

    # Shared base configuration
    ../../modules/core/base-configuration.nix
    ../../modules/core/common.nix
    ../../modules/core/nix-settings.nix
    ../../modules/storage/disk-health.nix  # smartd on every drive, smartctl/nvme, just disk-health

    # Secrets management
    ../../modules/core/secrets-laptop.nix

    # Declarative Wi-Fi profiles; PSKs come from the wifi-passwords agenix
    # secret, never the Nix store.
    ../../modules/network/wifi-profiles.nix

    # SSH configuration (per-device keys)
    ../../modules/core/ssh-config.nix

    # Hardware-specific
    ../../modules/hardware/amd-laptop.nix
    ../../modules/hardware/openrgb.nix  # RGB control for keyboard/mouse

    # Software
    ../../modules/software/creative.nix  # DaVinci Resolve Studio

    # Desktop environment
    ../../modules/desktop/hyprland

    # User
    ../../modules/users/framework.nix
  ];

  # Device identity
  networking.hostName = "framework";

  # No device-specific overrides needed - everything is in modules!
}
