{ lib, device }:

# GitHub SSH host aliases (one key per account per device) and GitHub's host
# keys, shared by NixOS (ssh-config.nix) and the Mac (hosts/work-mac).
# Not a module: import it with the device name used in the key file names.

let
  # GitHub account configurations
  githubAccounts = [
    {
      name = "personal";
      host = "github-personal";
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${device}-personal";
    }
    {
      name = "syntek";
      host = "github-syntek";
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${device}-syntek";
    }
    {
      name = "missionalgen";
      host = "github-missionalgen";
      # Older clones (made on Ubuntu) still use git@github-mg: remotes.
      aliases = [ "github-mg" ];
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${device}-missionalgen";
    }
    {
      name = "premier";
      host = "github-premier";
      user = "git";
      hostname = "github.com";
      identityFile = "~/.ssh/github-${device}-premier";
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
in
{
  config = lib.concatMapStringsSep "\n" generateGitHubConfig githubAccounts;

  # GitHub's published host keys (https://api.github.com/meta, checked against
  # ssh-keyscan fingerprints), so the github-* aliases never prompt on first use.
  knownHosts = lib.mapAttrs' (type: publicKey:
    lib.nameValuePair "github.com-${type}" {
      hostNames = [ "github.com" ];
      inherit publicKey;
    }) {
      ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
      ecdsa = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=";
      rsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=";
    };
}
