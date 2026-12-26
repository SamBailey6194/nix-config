{ config, pkgs, inputs, ... }:

{
  imports = [
    ./resource-control.nix
    ./tmux.nix
    ../software/media-jobs.nix
  ];

  # Nix-specific settings and optimizations

  nix = {
    # Build settings
    settings = {
      # Experimental features
      experimental-features = [
        "nix-command"
        "flakes"
      ];

      # Build optimization
      auto-optimise-store = true;
      max-jobs = "auto";
      cores = 0; # Use all available cores

      # Download optimization (256 MB buffer for large packages)
      download-buffer-size = 268435456; # 256 MB in bytes

      # Trusted users (for remote builds, etc.)
      trusted-users = [
        "root"
        "@wheel"
      ];

      # Substituters and cache
      substituters = [
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
        "https://hyprland.cachix.org"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
      ];

      # Warn about dirty git trees
      warn-dirty = false;
    };

    # Garbage collection handled by custom service in common.nix

    # Automatic store optimization
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
  };

  # Affinity Apps overlay (makes pkgs.affinity-{designer,photo,publisher} available)
  nixpkgs.overlays = [
    inputs.affinity-nix.overlays.default
    (final: prev: {
      # The pinned Sphinx hook reads sphinxBuilders as a scalar. With structured
      # attributes, reuse's array yields only HTML and leaves its man output
      # missing. Preserve both builders until the hook supports arrays.
      reuse = prev.reuse.overrideAttrs {
        sphinxBuilders = "html man";
      };
    })
  ];

  # nixpkgs configuration
  nixpkgs.config = {
    allowUnfree = true;
    allowBroken = false;
    # LibreWolf was marked insecure in nixpkgs while it lacked an active
    # committer, although upstream kept releasing it. As of the 16/12/2026
    # lock (librewolf 162.0.1-1, the same as nixos-unstable and master) it
    # has maintainers again and carries no knownVulnerabilities, so these
    # entries currently match nothing. They are kept on purpose: if nixpkgs
    # marks this exact version insecure again, rebuilds keep working. Each
    # entry names one version, so after `just update` moves LibreWolf on,
    # set both strings to the new version (check it with
    # `nix eval .#nixosConfigurations.devtower-intel.pkgs.librewolf.version`).
    # An entry for an old version does nothing; it is not a blanket
    # exemption, and a newly flagged version still stops the build so the
    # advisory gets read.
    permittedInsecurePackages = [
      "librewolf-162.0.1-1"
      "librewolf-unwrapped-162.0.1-1"
    ];
  };

  # ============================================================================
  # nix-ld: Run unpatched dynamic binaries on NixOS
  # ============================================================================
  # NixOS cannot run dynamically linked executables (e.g., npm packages,
  # downloaded binaries) because they expect libraries in /lib, /usr/lib, etc.
  #
  # nix-ld provides a compatibility layer that:
  # 1. Creates /lib64/ld-linux-x86-64.so.2 pointing to the Nix store
  # 2. Sets LD_LIBRARY_PATH to include common libraries
  #
  # This allows tools like:
  # - npm packages (e.g., npm install -g some-package)
  # - Downloaded AppImages
  # - Pre-compiled development tools
  #
  # NOTE: Claude Code is installed via Nix package (github:sadjow/claude-code-nix)
  # rather than npm, so it doesn't require nix-ld.
  #
  # Without nix-ld, you get: "Could not start dynamically linked executable"
  # ============================================================================
  programs.nix-ld = {
    enable = true;
    # Libraries commonly needed by dynamically linked programs
    # Add more as needed based on specific tool requirements
    libraries = with pkgs; [
      # Core C/C++ libraries
      stdenv.cc.cc.lib
      glibc

      # SSL/TLS for network operations
      openssl

      # Compression libraries
      zlib
      bzip2
      xz

      # ICU for internationalization (Node.js, Electron apps)
      icu

      # Graphics libraries (for Electron apps, GUI tools)
      libGL
      libX11
      libXext
      libXrender
      libXi

      # Additional commonly needed libraries
      curl
      libgcc
    ];
  };

  # System version (for reference)
  # This is set in host configuration, not here
}
