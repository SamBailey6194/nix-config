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

  # GitHub account configurations
  githubAccounts = [
    {
      name = "personal";
      host = "github-personal";
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${hostname}-personal";
    }
    {
      name = "syntek";
      host = "github-syntek";
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${hostname}-syntek";
    }
    {
      name = "missionalgen";
      host = "github-missionalgen";
      # Older clones (made on Ubuntu) still use git@github-mg: remotes.
      aliases = [ "github-mg" ];
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${hostname}-missionalgen";
    }
    {
      name = "premier";
      host = "github-premier";
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${hostname}-premier";
    }
  ];

  # Generate SSH config entry for a GitHub account
  generateGitHubConfig = account: ''
    # GitHub ${account.name} account
    Host ${lib.concatStringsSep " " ([ account.host ] ++ account.aliases or [ ])}
      HostName ${account.hostname}
      User ${account.user}
      IdentityFile ${account.identityFile}
      IdentitiesOnly yes
      AddKeysToAgent yes
  '';

  # Generate SSH config for all GitHub accounts
  githubSSHConfig = lib.concatMapStringsSep "\n" generateGitHubConfig githubAccounts;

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

      ${githubSSHConfig}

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
        # Hash the host names ssh adds to ~/.ssh/known_hosts, so a copied or
        # leaked file does not list every machine this user connects to.
        # Stated explicitly because OpenSSH defaults to "no". Existing
        # plain entries still match (`ssh-keygen -H` hashes them), and the
        # pinned /etc/ssh/ssh_known_hosts from programs.ssh.knownHosts is
        # not touched.
        HashKnownHosts yes
    '')
  ];

  programs.ssh.knownHosts = import ./github-known-hosts.nix { inherit lib; };
}
