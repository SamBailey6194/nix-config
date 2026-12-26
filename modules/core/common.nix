{ config, pkgs, inputs, ... }:

{
  imports = [ ./nix-gc.nix ];

  # System-wide common configuration for all hosts

  # Enable Flakes and Nix Command
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Auto-optimize store
  nix.settings.auto-optimise-store = true;

  # Common system packages
  environment.systemPackages = with pkgs; [
    # Core utilities
    coreutils
    curl
    wget
    git
    vim
    neovim
    rclone
    fuse

    # System monitoring
    htop
    btop
    tree

    # Network tools
    dig
    nmap
    traceroute
    wireguard-tools

    # DDEV/mkcert (locally-trusted SSL certs)
    mkcert
    nss.tools # needed for Firefox cert trust

    # File type identification (magic bytes)
    file

    # Archive tools
    unzip
    zip
    p7zip

    # SSL/TLS
    openssl

    # Keystores and app signing
    jdk_headless # keytool (also puts java on PATH)
    apksigner # check which cert signed an .apk/.aab

    # Vulnerability scanning (container images, filesystems, SBOMs)
    grype

    # Build tools
    gcc
    gnumake
    pkg-config
    just

    # Profiling & debugging
    valgrind

    # Secrets management
    inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
  ]
  # Rust CLI tools (secrets-verify, agenix-helper, wireguard-helper, etc.).
  # stresstest-iso is a flake package only so that `just build-stresstest-iso`
  # can build it; it is a whole bootable image, not a tool, so leaving it in
  # would build and ship a multi-GB ISO inside every system closure.
  ++ (builtins.attrValues (builtins.removeAttrs
    inputs.self.packages.${pkgs.stdenv.hostPlatform.system}
    [ "stresstest-iso" ]));

  # Shell configuration
  programs.zsh.enable = true;
  programs.bash.completion.enable = true;

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # Console keymap and font
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
  };
}
