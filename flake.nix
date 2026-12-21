{
  description = "Personal NixOS Configuration - Phase 1: Foundation";

  inputs = {
    # Core
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    # TEMPORARY: the nixpkgs that shipped playwright-driver 1.64.1, pinned by
    # rev so `nix flake update` never moves it. Only its Chromium and Chromium
    # headless shell (revision 1248) are used, merged beside the main bundle by
    # pkgs/uv-manylinux.nix, because patchright (Scrapling's StealthyFetcher)
    # has no release on nixpkgs' 1.65 line yet and 1.64.4 asks for 1248. Drop
    # this input, and the overlay in modules/software/development.nix, once
    # `just check-playwright` shows a patchright whose revisions the main
    # bundle ships.
    nixpkgs-playwright-1-64.url = "github:nixos/nixpkgs/a349d4b3ce421fa2a68b233bf13609665ebf0884";

    # Home Manager
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # macOS system configuration (work-mac)
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets Management
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hyprland Wayland Compositor
    hyprland = {
      url = "github:hyprwm/Hyprland";
    };

    # Affinity Apps (Designer, Photo, Publisher)
    affinity-nix = {
      url = "github:mrshmllow/affinity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Claude Code CLI (hourly auto-updates)
    claude-code-nix = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # OpenAI Codex CLI. Sourced from a flake rather than nixpkgs for the same
    # reason as claude-code above: Codex cuts a release every couple of days, so
    # the nixpkgs attr lags upstream, at times by dozens of releases. Same
    # author as claude-code-nix. Only the full configs get it (see the overlay
    # in modules/core/base-configuration.nix).
    codex-cli-nix = {
      url = "github:sadjow/codex-cli-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Browser accountability posture (private repo - locked enterprise policies
    # + QUIC-blocking nftables rule). flake = false -> consumed as a plain source
    # tree (policy JSONs, network/*.nft). Auth via the github-personal SSH alias;
    # pin with: nix flake update browser_setup
    browser_setup = {
      url = "git+ssh://git@github-personal/SamBailey6194/browser_setup.git";
      flake = false;
    };

    # Accountability script (private repo - the squid-digest Rust tool +
    # custom-blocklist.txt). flake = false -> built with rustPlatform from its
    # own subdir Cargo.lock. Pin with: nix flake update accountability_script
    accountability_script = {
      url = "git+ssh://git@github-personal/SamBailey6194/accountability_script.git";
      flake = false;
    };

    # Zen browser (not packaged in nixpkgs)
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, agenix, hyprland, affinity-nix, claude-code-nix, codex-cli-nix, browser_setup, accountability_script, zen-browser, ... }@inputs:
  let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
    rustTools = import ./rust/nix { inherit pkgs; };

    # squid-digest is built from the accountability_script input's own crate
    # (separate src + Cargo.lock from the rust/ workspace), so it is defined
    # standalone rather than via rust/nix/default.nix.
    squid-digest = pkgs.callPackage ./modules/security/squid-digest/package.nix {
      accountability_script = inputs.accountability_script;
    };

    # devtower-intel = a devtower stage with ./hosts/devtower-intel layered on
    # top (swaps the AMD hardware for Intel + NVIDIA), so the real devtower
    # stage files are tested unmodified on the current PC.
    mkDevtowerIntel = { stage, home ? null, extraModules ? [ ] }:
      nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules =
          [
            { nixpkgs.hostPlatform = system; }
            ./hosts/devtower/configuration-${stage}.nix
            ./hosts/devtower-intel
            agenix.nixosModules.default
          ]
          # llama.cpp (CUDA + OpenBLAS), with the rest of the dev tooling: an
          # allow-list, so a stage added later does not get the local CUDA build
          ++ nixpkgs.lib.optional (builtins.elem stage [ "dev" "productivity" "creative" "full" ]) ./hosts/devtower-intel/local-llm.nix
          # meeting-notes: CUDA transcription + Claude/local notes, same stages
          ++ nixpkgs.lib.optional (builtins.elem stage [ "dev" "productivity" "creative" "full" ]) ./hosts/devtower-intel/meeting-notes.nix
          # GoXLR daemon + centre-monitor HDMI audio, from the first graphical stage
          ++ nixpkgs.lib.optional (builtins.elem stage [ "desktop" "dev" "productivity" "creative" "full" ]) ./hosts/devtower-intel/audio.nix
          # CUPS + the HP DeskJet 2720e (driverless IPP Everywhere), same stages
          ++ nixpkgs.lib.optional (builtins.elem stage [ "desktop" "dev" "productivity" "creative" "full" ]) ./hosts/devtower-intel/printing.nix
          ++ extraModules
          ++ nixpkgs.lib.optionals (home != null) [
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "hm-backup";
              home-manager.users.sam-desktop.imports = [
                (import ./home/${home}.nix)
                ./home/devtower-intel.nix
              ];
            }
          ];
      };
  in {
    # Lightweight secret editing on machines without the Rust helper. Keep
    # agenix's nixpkgs follows relationship when running it from this flake.
    apps.${system}.agenix = {
      type = "app";
      program = "${agenix.packages.${system}.default}/bin/agenix";
    };

    # First rebuild on a new Mac, at the pinned nix-darwin (docs/MACOS.md)
    packages.aarch64-darwin.darwin-rebuild = inputs.nix-darwin.packages.aarch64-darwin.darwin-rebuild;

    # Rust CLI tool packages (nix build .#<name>)
    packages.${system} = rustTools // {
      inherit squid-digest;
      # Bootable stress-test and rescue ISO (just build-stresstest-iso)
      stresstest-iso = self.nixosConfigurations.stresstest-iso.config.system.build.isoImage;
      default = pkgs.symlinkJoin {
        name = "nix-config-rust-tools";
        paths = builtins.attrValues rustTools;
      };
    };

    # NixOS System Configurations
    nixosConfigurations = {
      # ============================================================================
      # LAPTOP-INTEL (Intel i5-10210U, 32GB RAM, Intel UHD Graphics)
      # ============================================================================

      # Stage 1: Minimal (for installation only)
      laptop-intel-minimal = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/laptop-intel/configuration-minimal.nix
        ];
      };

      # Stage 2: Desktop (Hyprland + zsh + SSH)
      laptop-intel-desktop = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/laptop-intel/configuration-desktop.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-laptop = import ./home/laptop-desktop.nix;
          }
        ];
      };

      # Stage 3: Development (+ browsers, Zed, Neovim)
      laptop-intel-dev = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/laptop-intel/configuration-dev.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-laptop = import ./home/laptop-dev.nix;
          }
        ];
      };

      # Stage 4: Productivity (+ LibreOffice, communication)
      laptop-intel-productivity = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/laptop-intel/configuration-productivity.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-laptop = import ./home/laptop-productivity.nix;
          }
        ];
      };

      # Stage 5: Creative (GIMP + Affinity - no DaVinci on Intel GPU)
      # Note: Affinity packages added via inputs.affinity-nix.packages in configuration
      laptop-intel-creative = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/laptop-intel/configuration-creative.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-laptop = import ./home/laptop-creative.nix;
          }
        ];
      };

      # Stage 6: Full (all software + Affinity + VPN + malware scanner)
      # Note: Affinity packages added via inputs.affinity-nix.packages in configuration
      laptop-intel = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/laptop-intel/configuration-full.nix
          agenix.nixosModules.default
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-laptop = import ./home/laptop.nix;
          }
        ];
      };

      # ============================================================================
      # FRAMEWORK (AMD Ryzen + Radeon, 64GB RAM)
      # ============================================================================

      # Stage 1: Minimal (for installation only)
      framework-minimal = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/framework/configuration-minimal.nix
        ];
      };

      # Stage 2: Desktop (Hyprland + zsh + SSH)
      framework-desktop = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/framework/configuration-desktop.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-framework = import ./home/framework-desktop.nix;
          }
        ];
      };

      # Stage 3: Development (+ browsers, Zed, Neovim)
      framework-dev = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/framework/configuration-dev.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-framework = import ./home/framework-dev.nix;
          }
        ];
      };

      # Stage 4: Productivity (+ LibreOffice, communication)
      framework-productivity = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/framework/configuration-productivity.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-framework = import ./home/framework-productivity.nix;
          }
        ];
      };

      # Stage 5: Creative (+ DaVinci Resolve Studio, Blender + Affinity)
      # Note: Affinity packages added via inputs.affinity-nix.packages in configuration
      framework-creative = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/framework/configuration-creative.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-framework = import ./home/framework-creative.nix;
          }
        ];
      };

      # Stage 6: Full (all software + Affinity + VPN + malware scanner)
      # Note: Affinity packages added via inputs.affinity-nix.packages in configuration
      framework = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/framework/configuration-full.nix
          agenix.nixosModules.default
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-framework = import ./home/framework.nix;
          }
        ];
      };

      # ============================================================================
      # DEVTOWER (AMD CPU + GPU, 64GB RAM, Go XLR)
      # ============================================================================

      # Stage 1: Minimal (for installation only)
      devtower-minimal = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/devtower/configuration-minimal.nix
        ];
      };

      # Stage 2: Desktop (Hyprland + zsh + SSH)
      devtower-desktop = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/devtower/configuration-desktop.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-desktop = import ./home/devtower-desktop.nix;
          }
        ];
      };

      # Stage 3: Development (+ browsers, Zed, Neovim)
      devtower-dev = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/devtower/configuration-dev.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-desktop = import ./home/devtower-dev.nix;
          }
        ];
      };

      # Stage 4: Productivity (+ LibreOffice, communication)
      devtower-productivity = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/devtower/configuration-productivity.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-desktop = import ./home/devtower-productivity.nix;
          }
        ];
      };

      # Stage 5: Creative (+ DaVinci Resolve Studio, Blender, Go XLR + Affinity)
      # Note: Affinity packages added via inputs.affinity-nix.packages in configuration
      devtower-creative = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/devtower/configuration-creative.nix
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-desktop = import ./home/devtower-creative.nix;
          }
        ];
      };

      # Stage 6: Full (all software + Affinity + VPN + malware scanner + OpenRGB)
      # Note: Affinity packages added via inputs.affinity-nix.packages in configuration
      devtower = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/devtower/configuration-full.nix
          agenix.nixosModules.default
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.sam-desktop = import ./home/devtower.nix;
          }
        ];
      };

      # ============================================================================
      # DEVTOWER-INTEL (i9-9900K + RTX 2080 Ti, 32GB RAM, Go XLR Mini)
      # Stand-in for devtower on the current PC until the AMD tower arrives
      # ============================================================================

      devtower-intel-minimal = mkDevtowerIntel { stage = "minimal"; };
      devtower-intel-desktop = mkDevtowerIntel { stage = "desktop"; home = "devtower-desktop"; };
      devtower-intel-dev = mkDevtowerIntel { stage = "dev"; home = "devtower-dev"; };
      devtower-intel-productivity = mkDevtowerIntel { stage = "productivity"; home = "devtower-productivity"; };
      devtower-intel-creative = mkDevtowerIntel { stage = "creative"; home = "devtower-creative"; };
      devtower-intel = mkDevtowerIntel {
        stage = "full";
        home = "devtower";
        extraModules = [ agenix.nixosModules.default ./hosts/devtower-intel/full.nix ];
      };

      # ============================================================================
      # STRESSTEST-ISO (bootable USB: stresstest + rescue tools, any x86_64 PC)
      # Not a host: build the image with `just build-stresstest-iso`
      # ============================================================================

      stresstest-iso = nixpkgs.lib.nixosSystem {
        modules = [
          { nixpkgs.hostPlatform = system; }
          ./hosts/stresstest-iso
        ];
      };
    };

    # macOS (employer-issued MacBook, Apple silicon): docs/MACOS.md
    darwinConfigurations.work-mac = inputs.nix-darwin.lib.darwinSystem {
      specialArgs = { inherit inputs; };
      modules = [ ./hosts/work-mac ];
    };

    # NixOS VM tests (KVM, no root): nix build .#checks.x86_64-linux.<name> -L
    checks.${system} = {
      # USB/IP laptop -> devtower over an SSH reverse forward (tests/usbip.nix)
      usbip = import ./tests/usbip.nix { inherit pkgs; };
    };

    # Development Shell (for secret management and Rust development)
    devShells.${system}.default = pkgs.mkShell {
      buildInputs = with pkgs; [
        # Core tools
        git
        vim

        # Interactive bash ahead of stdenv's readline-less one: VHS starts
        # `bash` from PATH, and without readline its prompt prints as `[]> []`,
        # so every course tape times out at its first `Wait`
        bashInteractive

        # Agenix for secrets management
        agenix.packages.${system}.default

        # Rust toolchain for building secrets-verify and agenix-helper
        cargo
        rustc
        rust-analyzer
        clippy
        rustfmt

        # Additional dependencies for Rust tools
        pkg-config
        openssl

        # VPN tools (Phase 6: Wireguard + Mullvad)
        curl   # For IP verification and Mullvad API
        jq     # For JSON parsing

        # Nix language server (for Zed/editors)
        nixd

        # Encryption and filesystem tools
        cryptsetup      # LUKS management
        tpm2-tools      # TPM2 management
        btrfs-progs     # BTRFS filesystem tools
        gocryptfs       # Per-folder encryption
      ];

      # Auto-build Rust tools when entering dev shell
      shellHook = ''
        # Also protect cloud/Ubuntu sessions that do not use Home Manager.
        export CARGO_TARGET_DIR="''${CARGO_TARGET_DIR:-''${XDG_CACHE_HOME:-$HOME/.cache}/cargo-target}"
        if [ -d rust ]; then
          # Deliberately does NOT run `cargo build` here.
          #
          # A shellHook runs on every shell *evaluation*, not just when a human
          # types `nix develop`: direnv's `use flake`, Zed's project environment
          # probe (zsh -l -i -c '... zed --printenv'), and `nix develop -c`.
          #
          # Building here meant every flake.lock bump changed the toolchain hash,
          # invalidated cargo's fingerprints, and kicked off a full from-scratch
          # rebuild of the workspace in the background. That wedged direnv, so
          # Zed's env probe never resolved (no terminal, stale git panel), and
          # Zed's retries stacked up more builds contending on .cargo-lock.
          #
          # Build on demand instead:  just build-rust
          # System-wide tools come from the Rust overlay during nixos-rebuild
          # (see modules/core/base-configuration.nix).

          # Prefer a locally built dev version when one is present
          export PATH="$CARGO_TARGET_DIR/release:$PATH"
        fi

        # Banner only for a manual `nix develop`. direnv sets DIRENV_IN_ENVRC
        # while evaluating .envrc, so `use flake` (and Zed's env probe, which
        # goes through the direnv hook) loads quietly on every cd.
        if [ -z "''${DIRENV_IN_ENVRC:-}" ]; then
          echo "🦀 NixOS Config Dev Shell"
          echo ""

          if [ -d rust ]; then
            echo "✅ Rust tools available:"
            echo "  - secrets-verify, agenix-helper"
            echo "  - wireguard-helper"
            echo "  - malware-scanner"
            echo "  - restic-manage, zfs-manage, raid-manage"
            echo "  - luks-manage, btrfs-manage, vault-manage, tpm-manage"
            echo ""
            echo "  (provided by the overlay; run 'just build-rust' for a local dev build)"
            echo ""
          fi

          echo "Available commands:"
          echo "  agenix -e <secret>     - Edit an encrypted secret"
          echo "  agenix -r              - Rekey all secrets"
          echo "  secrets-verify         - Verify deployed secrets"
          echo "  agenix-helper          - Helper CLI for secrets management"
          echo "  wireguard-helper       - Mullvad VPN management"
          echo "  restic-manage          - Restic backup configuration"
          echo "  zfs-manage             - ZFS storage management"
          echo "  raid-manage            - RAID array management"
          echo "  luks-manage            - LUKS encryption management"
          echo "  btrfs-manage           - BTRFS filesystem management"
          echo "  vault-manage           - Per-folder encryption (gocryptfs)"
          echo "  tpm-manage             - TPM2 management"
          echo ""
        fi
      '';
    };
  };
}
