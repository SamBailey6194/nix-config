# Agenix secrets configuration
# This file defines which secrets exist and which machines can decrypt them
#
# Per-Device Security Model:
#   - User keys: Per-device keys for agenix encrypt/decrypt during development
#   - Host keys: Machine SSH keys for decryption during nixos-rebuild
#   - GitHub keys: Per-device keys WITHOUT passphrases (convenience)
#   - Server/VPN/VM keys: Per-device keys WITH passphrases (security)
#   - Device compromise only exposes keys for THAT device
#
# Setup per device:
#   1. Generate a dedicated agenix user key:
#      ssh-keygen -t ed25519 -C "sam@<device>" -f ~/.ssh/id_ed25519_agenix
#   2. Paste the public key below for that device
#   3. After rekeying, that device can encrypt/decrypt secrets:
#      agenix -i ~/.ssh/id_ed25519_agenix -e <secret>.age

let
  # ============================================================================
  # User keys (per-device, for encrypting/decrypting secrets during development)
  # These let YOU run `agenix -e` on each machine you edit secrets from.
  # Generate with: ssh-keygen -t ed25519 -C "sam@<device>" -f ~/.ssh/id_ed25519_agenix
  # Get public key: cat ~/.ssh/id_ed25519_agenix.pub
  # ============================================================================
  sam-laptop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDDdE+EkEkG7BtvLb5mDPC6bPbs0vzw1yq6xcfmv+hao sam@laptop-intel";
  # devtower-intel editing key (passphrase-protected). The master editing key:
  # it is allUsers, so it opens every secret. Prep and edits happen here.
  sam-devtower-intel = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMpKt3D+3F9hRgxQ2SfCF8w/4imuzx1EvS0KpBptd4iw sam@devtower-intel";
  # Recovery key on the KEYS USB stick (agenix/id_ed25519_recovery,
  # passphrase-protected). Same authority as the master key, held offline: opens
  # every secret if devtower-intel is lost, and bootstraps new devices. Use it
  # from the stick with `-i`; never copy it onto a machine or into identityPaths.
  sam-keys-recovery = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL85AfBRAEKSNgFe7cM0mmmG3w+e0S5mcEtIQy/P0fgG sam@keys-recovery";

  # ============================================================================
  # Host keys (machine SSH host keys - extracted after NixOS installation)
  # Each NixOS machine generates these during installation at /etc/ssh/ssh_host_ed25519_key.pub
  # Get them with: ssh-keyscan <hostname> or cat /etc/ssh/ssh_host_ed25519_key.pub
  # ============================================================================
  laptop-intel = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHXF52LZvZybhGO0LJGl8UU/SV8t1dODetofFo5CDU4W root@laptop-intel";
  # framework = "ssh-ed25519 REPLACE_WITH_FRAMEWORK_HOST_KEY root@framework";
  # devtower = "ssh-ed25519 REPLACE_WITH_DEVTOWER_HOST_KEY root@devtower";
  devtower-intel = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKaigOYGwcCh1ULTD94VhW76hJ3mffg9vkaqmoZC218d root@devtower-intel";

  # Key groups for easy management (only include keys with real values)
  # allUsers: editing keys that open EVERY secret (the master key lives on
  # devtower-intel, the recovery key on the KEYS stick). allHosts: hosts that
  # receive shared secrets (allKeys).
  allUsers = [ sam-devtower-intel sam-keys-recovery ];
  allHosts = [ laptop-intel ];
  allKeys = allUsers ++ allHosts;

  # Per-device recipient lists: the master key, the device's own editing key
  # (if any) and its host key (decryption at rebuild). A device's editing key
  # opens only its own secrets. WireGuard public keys are NOT age recipients.
  laptopIntelKeys = allUsers ++ [ sam-laptop laptop-intel ];
  devtowerIntelKeys = allUsers ++ [ devtower-intel ];

  # Specific device groups (uncomment when devices are set up)
  # laptops = [ laptop-intel framework ];
  # desktops = [ devtower ];
in
{
  # ============================================================================
  # GitHub SSH Keys (Per-Device, NO Passphrases)
  # Each device has its own key for each GitHub account
  # Benefits: Device compromise only exposes that device's keys
  # ============================================================================

  # Personal GitHub (SamBailey6194)
  "github-ssh-personal-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "github-ssh-personal-framework.age".publicKeys = allUsers ++ [ framework ];
  # "github-ssh-personal-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "github-ssh-personal-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Syntek GitHub (syntek-studio)
  "github-ssh-syntek-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "github-ssh-syntek-framework.age".publicKeys = allUsers ++ [ framework ];
  # "github-ssh-syntek-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "github-ssh-syntek-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Missional Gen GitHub (sam-missional-gen)
  "github-ssh-missionalgen-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "github-ssh-missionalgen-framework.age".publicKeys = allUsers ++ [ framework ];
  # "github-ssh-missionalgen-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "github-ssh-missionalgen-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Premier GitHub (Sam-Premier)
  # Laptop key not created yet: restore this line (and the declaration in
  # modules/core/secrets-laptop.nix) when encrypting it.
  # "github-ssh-premier-laptop-intel.age".publicKeys = laptopIntelKeys;
  "github-ssh-premier-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # Mullvad WireGuard VPN (Per-Device Configuration)
  # Phase 6: Multi-hop VPN with split tunneling and automatic rotation
  # Each device has: private key, account number, config, cache, route history
  # Intel desktop currently uses the official Mullvad app; its custom-helper
  # declarations stay commented unless that VPN implementation is selected.
  # ============================================================================

  # Wireguard private keys (generated by wireguard-helper init)
  "wireguard-laptop-intel-private.age".publicKeys = laptopIntelKeys;
  # "wireguard-framework-private.age".publicKeys = allUsers ++ [ framework ];
  # "wireguard-devtower-private.age".publicKeys = allUsers ++ [ devtower ];
  # "wireguard-devtower-intel-private.age".publicKeys = devtowerIntelKeys;

  # Mullvad account numbers (from mullvad.net)
  "mullvad-account-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mullvad-account-framework.age".publicKeys = allUsers ++ [ framework ];
  # "mullvad-account-devtower.age".publicKeys = allUsers ++ [ devtower ];
  # "mullvad-account-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Generated multi-hop configs (rotated by wireguard-helper)
  "mullvad-wg-config-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mullvad-wg-config-framework.age".publicKeys = allUsers ++ [ framework ];
  # "mullvad-wg-config-devtower.age".publicKeys = allUsers ++ [ devtower ];
  # "mullvad-wg-config-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # API cache and route history (avoid reusing servers)
  "mullvad-relay-cache-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mullvad-relay-cache-framework.age".publicKeys = allUsers ++ [ framework ];
  # "mullvad-relay-cache-devtower.age".publicKeys = allUsers ++ [ devtower ];
  # "mullvad-relay-cache-devtower-intel.age".publicKeys = devtowerIntelKeys;

  "mullvad-route-history-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mullvad-route-history-framework.age".publicKeys = allUsers ++ [ framework ];
  # "mullvad-route-history-devtower.age".publicKeys = allUsers ++ [ devtower ];
  # "mullvad-route-history-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # arwyn-1 Admin VPN (Per-Device)
  # Split-tunnel WireGuard link to arwyn-1 (modules/network/wireguard-arwyn.nix).
  # The server holds this device's public key and its own copy of the PSK
  # (i-had-dad-deployment: wireguard-psk-sam-laptop.age — the two must match).
  # laptop-intel's key pair was generated on SamLinPC into RAM (25/09/2026),
  # encrypted straight to these recipients and shredded. SamLinPC is not a
  # recipient, so it cannot read either file back.
  # ============================================================================

  "wireguard-arwyn-laptop-intel-private.age".publicKeys = laptopIntelKeys;
  "wireguard-arwyn-laptop-intel-psk.age".publicKeys = laptopIntelKeys;
  "wireguard-arwyn-devtower-intel-private.age".publicKeys = devtowerIntelKeys;
  "wireguard-arwyn-devtower-intel-psk.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # devtower-intel Home WireGuard Tunnels (Per-Device)
  # Desktop side (devtowerIntelKeys, modules/network/wireguard-home.nix): wg-home
  # (UDP 51821, phone, hosts/devtower-intel/photo-sync.nix) and wg-laptop (UDP
  # 51822, laptop-intel, hosts/devtower-intel/laptop-tunnel.nix), each with its
  # own server key and PSK so one tunnel can be rotated alone.
  # Laptop side (laptopIntelKeys, modules/network/wireguard-devtower.nix):
  # laptop-intel's wg-devtower client key, its copy of the wg-laptop PSK, and
  # the desktop's endpoint ("<WAN IPv4 or DDNS name>:51822", kept out of this
  # public repo).
  # wireguard-laptop-devtower-intel-psk.age and
  # wireguard-devtower-laptop-intel-psk.age hold the same PSK, encrypted once
  # per device. The phone holds its own key and types in the phone PSK.
  # Setup and rotation: docs/PHONE-PHOTO-SYNC.md, docs/LAPTOP-TUNNEL.md.
  # ============================================================================

  "wireguard-home-devtower-intel-private.age".publicKeys = devtowerIntelKeys;
  "wireguard-home-devtower-intel-phone-psk.age".publicKeys = devtowerIntelKeys;
  "wireguard-laptop-devtower-intel-private.age".publicKeys = devtowerIntelKeys;
  "wireguard-laptop-devtower-intel-psk.age".publicKeys = devtowerIntelKeys;
  # work-mac's tunnel (wg-mac, UDP 51823, hosts/devtower-intel/mac-tunnel.nix).
  # The Mac has no agenix: its own key and the PSK live in the WireGuard app.
  "wireguard-mac-devtower-intel-private.age".publicKeys = devtowerIntelKeys;
  "wireguard-mac-devtower-intel-psk.age".publicKeys = devtowerIntelKeys;
  "wireguard-devtower-laptop-intel-private.age".publicKeys = laptopIntelKeys;
  "wireguard-devtower-laptop-intel-psk.age".publicKeys = laptopIntelKeys;
  "wireguard-devtower-endpoint-laptop-intel.age".publicKeys = laptopIntelKeys;

  # laptop-intel -> devtower-intel (sam-desktop) SSH keys, over wg-devtower
  # (modules/network/wireguard-devtower.nix, docs/LAPTOP-TUNNEL.md). The login
  # key is itself passphrase-protected; the passphrase is kept only in
  # Dashlane, deliberately with no *-passphrase.age escrow (unlike
  # server-<name>-<host>-*.age): a copy decryptable on the same laptop would
  # make the passphrase pointless. The sshfs key has no passphrase and is
  # root-only; the desktop accepts it only on port 2222 from 10.201.0.2,
  # chrooted to the data drive with forced SFTP (laptop-tunnel.nix).
  "ssh-devtower-login-laptop-intel.age".publicKeys = laptopIntelKeys;
  "ssh-devtower-sshfs-laptop-intel.age".publicKeys = laptopIntelKeys;

  # ============================================================================
  # Malware Scanner Quarantine Encryption Keys (Per-Device)
  # Phase 7: Malware detection and threat protection
  # Each device has its own encryption key for quarantine storage
  # 256-bit AES-GCM keys for encrypting quarantined malware samples
  # ============================================================================

  "malware-scanner-quarantine-key-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "malware-scanner-quarantine-key-framework.age".publicKeys = allUsers ++ [ framework ];
  # "malware-scanner-quarantine-key-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "malware-scanner-quarantine-key-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # squid-digest Environment (Per-Device)
  # Accountability digest secrets: Gmail app password, recipient email, and the
  # off-machine heartbeat URL. Non-secret SD_* config lives in Nix
  # (/etc/squid-digest/defaults.env), so only these credentials are encrypted.
  # ============================================================================

  "squid-digest-env-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "squid-digest-env-framework.age".publicKeys = allUsers ++ [ framework ];
  # "squid-digest-env-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "squid-digest-env-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # Claude Code Secrets (Per-Device)
  # Env file consumed by home/modules/claude.nix and the shared MCP launcher:
  # CLAUDE_MONITOR_TOKEN (monitor hook auth), CONTEXT7_API_KEY (Context7 MCP),
  # ELEVENLABS_API_KEY (ElevenLabs MCP; its base path is declared in
  # home/modules/mcp-servers.nix, and a copy here is ignored).
  # TYPESAFE_API_KEY (TypeSafe/Jev SDK via the with-typesafe command).
  # Edit per device on first use.
  # ============================================================================

  "claude-secrets-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "claude-secrets-framework.age".publicKeys = allUsers ++ [ framework ];
  # "claude-secrets-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "claude-secrets-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Dedicated TypeSafe/Jev keys can be provisioned from Ubuntu using these
  # public recipients, without decrypting the existing Claude/MCP bundles.
  "typesafe-api-key-laptop-intel.age".publicKeys = laptopIntelKeys;
  "typesafe-api-key-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Hugging Face read token for meeting-notes' Pyannote speaker labelling
  # (software.meetingNotes). Plain token, no KEY= prefix. Optional per device.
  "huggingface-token-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "huggingface-token-laptop-intel.age".publicKeys = laptopIntelKeys;

  # ============================================================================
  # Infomaniak Mail Device Passwords (per device)
  # Plain password on one line each. One per mailbox, job and device, so each
  # can be revoked alone: Infomaniak Manager > Mail Service > address >
  # Devices > Add a device. Premier mail is excluded (contract clauses
  # 11.2.13 / 11.3.7).
  #
  # Script passwords (modules/core/business-docs-secrets.nix): read, drafts and
  # sort for the syntek-business-docs mail scripts, run as systemd services
  # that get the file through LoadCredential; root-only at
  # /run/agenix/mail-<mailbox>-<job>, so no LLM session running as the user
  # can read them. sort is the one-off history move (it deletes mail): once a
  # mailbox's move is done, delete its .age file, its line here and its device.
  # ============================================================================

  "mail-sam-bailey-read-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-info-read-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-support-read-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-contact-read-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-dev-read-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-git-read-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-finance-read-devtower-intel.age".publicKeys = devtowerIntelKeys;

  "mail-sam-bailey-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-info-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-support-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-contact-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-dev-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-git-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-finance-drafts-devtower-intel.age".publicKeys = devtowerIntelKeys;

  "mail-sam-bailey-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-info-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-support-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-contact-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-dev-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-git-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-finance-sort-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # Infomaniak calendar for the same scripts (CalDAV, sync.infomaniak.com):
  # the Infomaniak user's application password, root-only like the above. It
  # is the account's sync login, so it reaches contacts (CardDAV) too.
  "calendar-caldav-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # aerc's own device passwords (modules/core/mail-aerc-secrets.nix), one per
  # mailbox and device, readable by the user aerc runs as. Separate from the
  # root-only script passwords above so each can be revoked alone.
  "mail-sam-bailey-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-info-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-support-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-contact-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-dev-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-git-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;
  "mail-finance-aerc-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # "mail-sam-bailey-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mail-info-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mail-support-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mail-contact-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mail-dev-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mail-git-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "mail-finance-aerc-laptop-intel.age".publicKeys = laptopIntelKeys;

  # Infomaniak API token to manage sieve scripts in advanced mode
  "infomaniak-sieve-api-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # oama OAuth Clients (Per-Device)
  # The app registrations aerc signs in through (home/modules/aerc.nix):
  # GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET, MICROSOFT_CLIENT_ID. Not the mail
  # tokens themselves, which oama keeps in GNOME Keyring. docs/EMAIL.md.
  # ============================================================================

  "oama-clients-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "oama-clients-framework.age".publicKeys = allUsers ++ [ framework ];
  # "oama-clients-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "oama-clients-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # AWS CLI Config (Per-Device)
  # ~/.aws/config for `aws sso login`: SSO start URL, session, account IDs, role
  # names and regions. Not long-lived credentials (SSO tokens are cached under
  # ~/.aws/sso/cache at login), but the account topology is not repo-public.
  # ============================================================================

  "aws-config-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "aws-config-framework.age".publicKeys = allUsers ++ [ framework ];
  # "aws-config-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "aws-config-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ~/.aws/credentials: static IAM access keys ([default], [mg]), carried over
  # from Ubuntu. Long-lived credentials — rotate them after the migration.
  "aws-credentials-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # LUKS Encryption Passphrases (Per-Device Recovery Escrow)
  # Escrow copies of each drive's recovery passphrase, for typing in by hand
  # when TPM2 auto-unlock fails. agenix decrypts after the drives are open, so
  # it can never unlock a drive at boot: never list these in age.secrets.
  # DevTower has separate passphrases for OS, home, and store drives
  # ============================================================================

  # Laptop LUKS passphrases (single drive)
  "luks-passphrase-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "luks-passphrase-framework.age".publicKeys = allUsers ++ [ framework ];

  # DevTower LUKS passphrases (3 separate drives)
  # "luks-passphrase-devtower-os.age".publicKeys = allUsers ++ [ devtower ];      # OS NVMe
  # "luks-passphrase-devtower-home.age".publicKeys = allUsers ++ [ devtower ];    # Home SSD
  # "luks-passphrase-devtower-media.age".publicKeys = allUsers ++ [ devtower ];   # Media drive

  # Intel desktop: separate recovery passphrases for each future LUKS container.
  # The OS and home containers are configured; the store entry is uncommented
  # when that drive is converted (docs/BACKUP-AND-DATA-ENCRYPTION.md, store step 7).
  # Names do not encrypt disks or configure mounts; new UUIDs are needed first.
  # DavinciProj stays shared NTFS; it is not a Linux-only LUKS media container.
  "luks-passphrase-devtower-intel-os.age".publicKeys = devtowerIntelKeys;
  "luks-passphrase-devtower-intel-home.age".publicKeys = devtowerIntelKeys;      # Samsung 512 GB
  "luks-passphrase-devtower-intel-store.age".publicKeys = devtowerIntelKeys;     # Samsung 870 EVO: Docker, VMs, client store
  # "luks-passphrase-devtower-intel-archive.age".publicKeys = devtowerIntelKeys; # Seagate archive

  # ============================================================================
  # Per-Folder Encryption Master Keys (gocryptfs)
  # Optional master keys for vault recovery (users can also use passwords only)
  # ============================================================================

  "vault-master-key-laptop-intel.age".publicKeys = laptopIntelKeys;
  # "vault-master-key-framework.age".publicKeys = allUsers ++ [ framework ];
  # "vault-master-key-devtower.age".publicKeys = allUsers ++ [ devtower ];
  "vault-master-key-devtower-intel.age".publicKeys = devtowerIntelKeys;

  # ============================================================================
  # Server SSH Keys (Per-Device, WITH Passphrases)
  # Example: Client ACME server - each device has unique credentials
  # Format: server-<name>-<device>-key.age (private key)
  #         server-<name>-<device>-passphrase.age (passphrase)
  # ============================================================================

  # Example: Uncomment when adding your first client server
  "server-acme-laptop-intel-key.age".publicKeys = laptopIntelKeys;
  "server-acme-laptop-intel-passphrase.age".publicKeys = laptopIntelKeys;
  # "server-acme-framework-key.age".publicKeys = allUsers ++ [ framework ];
  # "server-acme-framework-passphrase.age".publicKeys = allUsers ++ [ framework ];
  # "server-acme-devtower-key.age".publicKeys = allUsers ++ [ devtower ];
  # "server-acme-devtower-passphrase.age".publicKeys = allUsers ++ [ devtower ];
  # Legacy example consumed by secrets-desktop.nix in the full stage.
  "server-acme-devtower-intel-key.age".publicKeys = devtowerIntelKeys;
  "server-acme-devtower-intel-passphrase.age".publicKeys = devtowerIntelKeys;

  # Valheim VPS root login (valheim-server repo; `ssh valheim` -> 10.66.0.1).
  # Declared by modules/core/server-ssh-keys.nix once both files are tracked.
  # Off devtower-intel, the KEYS-stick recovery key opens them.
  # docs/SECRETS.md#server-login-keys-devtower-intel
  "server-valheim-devtower-intel-key.age".publicKeys = devtowerIntelKeys;
  "server-valheim-devtower-intel-passphrase.age".publicKeys = devtowerIntelKeys;
  # Second device: its own key pair, added to root's authorizedKeys as well.
  # "server-valheim-laptop-intel-key.age".publicKeys = laptopIntelKeys;
  # "server-valheim-laptop-intel-passphrase.age".publicKeys = laptopIntelKeys;

  # ============================================================================
  # Shared Secrets (All Devices Can Decrypt)
  # Use sparingly - prefer per-device secrets for zero-trust
  # ============================================================================

  # Example: Uncomment when needed
  "wifi-passwords.age".publicKeys = allKeys;
  # "api-tokens-read-only.age".publicKeys = allKeys;
  # "restic-backup-password.age".publicKeys = allKeys;

  # ============================================================================
  # Device-Specific Secrets (Only One Device)
  # Example: Production database credentials only on devtower
  # ============================================================================

  # Example: Uncomment when needed
  # "production-db-password.age".publicKeys = allUsers ++ [ devtower ];
  # "staging-api-key.age".publicKeys = allUsers ++ laptops;
}
