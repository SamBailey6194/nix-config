{ config, pkgs, lib, ... }:

# SSH Configuration Module
# Generates SSH config using per-device keys for GitHub and servers
#
# Benefits:
# - Each device uses its own SSH key
# - Device compromise only exposes that device's credentials
# - Independent key rotation per device
# - Automatic config generation from hostname

let
  # Get the current hostname to determine which keys to use
  hostname = config.networking.hostName;

  # Accounts, aliases and host keys, shared with the Mac
  githubSsh = import ./github-ssh.nix { inherit lib; device = hostname; };

in
{
  # Enable SSH agent for managing keys
  programs.ssh.startAgent = true;

  # Add SSH client package
  environment.systemPackages = with pkgs; [
    openssh
  ];

  # Write the host blocks into the NixOS-generated /etc/ssh/ssh_config itself:
  # it does not Include /etc/ssh/ssh_config.d/*, so a file there is never read.
  # mkAfter keeps them after any top-level Include lines other modules put in
  # extraConfig; the global block goes last so the per-host values win.
  programs.ssh.extraConfig = lib.mkMerge [
    (lib.mkAfter ''
      # ============================================================================
      # Auto-Generated SSH Config (Per-Device Keys)
      # Device: ${hostname}
      # ============================================================================

      ${githubSsh.config}

      # ============================================================================
      # Server Configurations (Add per-device server keys here)
      # ============================================================================

      # Example: Client ACME Server
      # Host client-acme
      #   HostName acme.example.com
      #   User root
      #   IdentityFile ~/.ssh/server-acme-${hostname}-key
      #   IdentitiesOnly yes
      #   AddKeysToAgent yes
    '')
    (lib.mkOrder 2000 ''
      # ============================================================================
      # Global SSH Settings
      # ============================================================================

      # Use SSH keys from ssh-agent when available
      Host *
        AddKeysToAgent yes
        ServerAliveInterval 60
        ServerAliveCountMax 3
        # Disable HashKnownHosts for easier management
        HashKnownHosts no
    '')
  ];

  programs.ssh.knownHosts = githubSsh.knownHosts;
}
