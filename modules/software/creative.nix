{ config, pkgs, lib, ... }:

let
  # Blender Lab's MCP server and CLI (pkgs/blender-mcp.nix), pinned to this
  # Blender for its headless tools. Home Manager finds it here by pname
  # (home/modules/blender-mcp-package.nix), registers it with the coding agents
  # (home/modules/mcp-servers.nix) and enables its add-on (home/modules/blender.nix).
  blender-mcp = pkgs.callPackage ../../pkgs/blender-mcp.nix { };
in
{
  # Professional creative software suite
  # Video editing, graphic design, photo editing
  # Requires dedicated GPU (AMD Radeon recommended)

  # Blender 5.2.5 LTS: two bug-fix releases past nixpkgs' 5.2.3 (nixos-unstable
  # and master, 2026-11-29). Same derivation and patches, newer source; built
  # from source, so expect a long first build. The guard makes this a no-op once
  # nixpkgs reaches 5.2.5, after which the overlay can be deleted.
  nixpkgs.overlays = [
    # The guard sits inside the value: an overlay's attribute names must not
    # depend on prev, or evaluation recurses forever.
    (final: prev: {
      blender = if !(lib.versionOlder prev.blender.version "5.2.5") then prev.blender
      else prev.blender.overrideAttrs (finalAttrs: _: {
        version = "5.2.5";
        # As nixpkgs' own src (name "source", the unpacked tarball).
        src = prev.fetchzip {
          name = "source";
          url = "https://download.blender.org/source/blender-${finalAttrs.version}.tar.xz";
          hash = "sha256-rFabqj0WogunlFAevdb2CPCw77tRoc8ynejPU8WjLeA=";
        };
      });
    })
  ];

  environment.systemPackages = with pkgs; [
    # Video Editing
    davinci-resolve-studio   # Professional video editing (requires AMD GPU + Rusticl)
    # kdenlive                # Open-source video editor (lighter alternative)
    # shotcut                 # Another open-source video editor
    # openshot-qt             # Simple video editor

    # 3D Graphics & Animation
    blender                  # 3D creation suite
    blender-mcp              # Blender Lab MCP server + CLI for coding agents

    # 3D printing: model, then check before sending STL/3MF on
    # Code-based parametric CAD (`openscad`); the development snapshot with
    # the Manifold renderer, far faster than the 2021.01 release. Tests off:
    # 149 of 2779 (OpenGL preview/camera/colour-scheme) segfault on llvmpipe in
    # the build sandbox, and it is not in the binary cache, so it builds here.
    (openscad-unstable.overrideAttrs { doCheck = false; })
    orca-slicer              # Slicer: preview supports, overhangs and fit;
                             #   the widest set of printer profiles

    # Audio Production (if doing video work)
    reaper                  # Digital audio workstation
    # lmms                    # Music production

    # Color grading tools (additional to DaVinci)
    # (DaVinci Resolve includes color grading)
  ];

  # DaVinci Resolve Studio: AMD GPU configuration with Rusticl (OpenCL via Mesa)
  # See: https://wiki.nixos.org/wiki/DaVinci_Resolve
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      mesa.opencl  # Enables Rusticl (OpenCL) support for AMD GPU
    ];
  };

  # Environment variables for DaVinci Resolve Studio
  environment.variables = {
    # Enable Rusticl (OpenCL) for AMD GPU support
    RUSTICL_ENABLE = "radeonsi";

    # OpenFX plugin path (plugins go in /run/current-system/sw/OFX/Plugins or user-specified)
    # OFX_PLUGIN_PATH = lib.concatStringsSep ";" [
    #   # Add OpenFX plugin packages here
    #   # Example: "${pkgs.some-ofx-plugin}"
    # ];
  };

  # IMPORTANT: DaVinci Resolve Studio cannot run on native Wayland (qtwayland version mismatch)
  # Must use XWayland or pure X11 session. Launch command:
  #   ROC_ENABLE_PRE_VEGA=1 RUSTICL_ENABLE=amdgpu,amdgpu-pro,radv,radeon,radeonsi DRI_PRIME=1 QT_QPA_PLATFORM=xcb davinci-resolve-studio
  #
  # For convenience, create a wrapper script in your home directory or add to shell aliases:
  #   alias resolve='ROC_ENABLE_PRE_VEGA=1 RUSTICL_ENABLE=amdgpu,amdgpu-pro,radv,radeon,radeonsi DRI_PRIME=1 QT_QPA_PLATFORM=xcb davinci-resolve-studio'

  # Note: Affinity Apps (Designer, Photo, Publisher) are added via
  # affinity-nix flake input in flake.nix for configurations that import this module.
  # They are installed on all devices that use configuration-creative.nix or configuration-full.nix.

  # GPU requirements for DaVinci Resolve Studio:
  # - AMD Radeon GPU with Rusticl/OpenCL support (recommended for NixOS)
  # - OR NVIDIA GPU with proprietary drivers + CUDA
  # - Intel integrated graphics NOT supported
}
