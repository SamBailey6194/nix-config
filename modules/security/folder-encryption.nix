{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.security.folderEncryption;

  # The setuid fusermount3 wrapper from programs.fuse. The plain
  # ${pkgs.fuse3}/bin/fusermount3 is not setuid, so an ordinary user cannot
  # unmount a FUSE filesystem with it; only the wrapper can.
  fusermount3 = "${config.security.wrapperDir}/fusermount3";

  # A user's primary group, falling back to "users" (the NixOS default for
  # isNormalUser accounts) when the account is not declared here or leaves the
  # group empty, so tmpfiles never gets an empty owner group.
  groupOf = username:
    let group = (config.users.users.${username} or { }).group or "";
    in if group == "" then "users" else group;

  # Unmounts every gocryptfs filesystem owned by the calling user. findmnt
  # lists every user's mounts, so the user_id= super option (set by the kernel
  # on all FUSE mounts) picks out only ours; fusermount3 would refuse the
  # others anyway, but filtering keeps the journal free of spurious errors.
  # A busy mount (a shell still cd'd into it) falls back to a lazy unmount,
  # which detaches the path at once so nothing new can open plaintext through
  # it; gocryptfs then exits when the last open file is closed. The script
  # always exits 0 so it can never fail a logout or a session stop.
  unmountAll = pkgs.writeShellApplication {
    name = "vault-unmount-all";
    runtimeInputs = [ pkgs.util-linux pkgs.coreutils ];
    text = ''
      uid=$(id -u)
      findmnt --raw --noheadings --types fuse.gocryptfs --output TARGET,FS-OPTIONS \
        | while read -r target opts; do
            case ",$opts," in
              *",user_id=$uid,"*) ;;
              *) continue ;;
            esac
            # findmnt --raw escapes spaces and other odd bytes as \xHH.
            target=$(printf '%b' "$target")
            if ${fusermount3} -u "$target" 2>/dev/null; then
              echo "Unmounted vault: $target"
            elif ${fusermount3} -u -z "$target"; then
              echo "Vault was busy, lazily unmounted: $target"
            else
              echo "Could not unmount vault: $target" >&2
            fi
          done
      exit 0
    '';
  };

  # Small CLI around gocryptfs that reads the paths this module was configured
  # with from /etc/folder-encryption/<user>.env, so vaultsPath, mountPath,
  # idleTimeout and defaultVaults actually take effect. The Rust vault-manage
  # (rust/vault-manage, installed by modules/core/common.nix) ignores these
  # options, and it unmounts with plain `fusermount`, which NixOS does not
  # wrap setuid; see docs/SECURITY-HARDENING.md.
  vaultManageSimple = pkgs.writeShellApplication {
    name = "vault-manage-simple";
    runtimeInputs = [ pkgs.gocryptfs pkgs.util-linux pkgs.coreutils unmountAll ];
    text = ''
      conf="/etc/folder-encryption/$(id -un).env"
      CONF_VAULTS_PATH=""
      CONF_MOUNT_PATH=""
      CONF_IDLE_MINUTES=0
      CONF_DEFAULT_VAULTS=""
      if [ -r "$conf" ]; then
        # shellcheck source=/dev/null
        . "$conf"
      fi

      # Environment variables still win, so a one-off vault elsewhere works.
      VAULTS_PATH="''${VAULTS_PATH:-''${CONF_VAULTS_PATH:-$HOME/vaults}}"
      MOUNT_PATH="''${MOUNT_PATH:-''${CONF_MOUNT_PATH:-$HOME/mnt}}"
      IDLE_MINUTES="''${IDLE_MINUTES:-$CONF_IDLE_MINUTES}"

      show_usage() {
        cat <<EOF
      Usage: vault-manage-simple <command> [vault-name]

      Commands:
        create <name>      Create a new encrypted vault
        create-defaults    Create any missing vaults listed in defaultVaults
        mount <name>       Mount (unlock) an encrypted vault
        unmount <name>     Unmount (lock) a vault
        unmount-all        Unmount every vault you have mounted
        list               List all vaults
        status             Show your mounted vaults

      Configured paths ($conf):
        VAULTS_PATH        $VAULTS_PATH
        MOUNT_PATH         $MOUNT_PATH
        IDLE_MINUTES       $IDLE_MINUTES (0 = never auto-lock)
      EOF
      }

      valid_name() {
        case "$1" in
          ""|.|..|*/*) echo "Error: invalid vault name '$1'" >&2; exit 1 ;;
        esac
      }

      create_vault() {
        local name="$1"
        valid_name "$name"
        local vault_dir="$VAULTS_PATH/$name"
        local mount_dir="$MOUNT_PATH/$name"

        if [ -e "$vault_dir" ]; then
          echo "Error: vault '$name' already exists" >&2
          exit 1
        fi

        mkdir -p "$vault_dir" "$mount_dir"
        chmod 0700 "$vault_dir" "$mount_dir"
        echo "Creating encrypted vault: $name"
        gocryptfs -init "$vault_dir"
        echo "Vault created at: $vault_dir"
        echo "Mount with: vault-manage-simple mount $name"
      }

      create_defaults() {
        local name
        for name in $CONF_DEFAULT_VAULTS; do
          if [ -e "$VAULTS_PATH/$name" ]; then
            echo "Vault '$name' already exists, skipping"
          else
            create_vault "$name"
          fi
        done
      }

      mount_vault() {
        local name="$1"
        valid_name "$name"
        local vault_dir="$VAULTS_PATH/$name"
        local mount_dir="$MOUNT_PATH/$name"

        if [ ! -f "$vault_dir/gocryptfs.conf" ]; then
          echo "Error: vault '$name' not found in $VAULTS_PATH" >&2
          exit 1
        fi

        if mountpoint -q "$mount_dir" 2>/dev/null; then
          echo "Vault '$name' is already mounted at $mount_dir"
          exit 0
        fi

        mkdir -p "$mount_dir"
        chmod 0700 "$mount_dir"
        echo "Mounting vault: $name"
        # gocryptfs' own -idle timer counts open files and working
        # directories inside the mount, so it never locks a vault that is in
        # use (unlike guessing from atimes, which noatime btrfs never updates).
        if [ "$IDLE_MINUTES" -gt 0 ]; then
          gocryptfs -idle "''${IDLE_MINUTES}m" "$vault_dir" "$mount_dir"
        else
          gocryptfs "$vault_dir" "$mount_dir"
        fi
        echo "Vault mounted at: $mount_dir"
      }

      unmount_vault() {
        local name="$1"
        valid_name "$name"
        local mount_dir="$MOUNT_PATH/$name"

        if ! mountpoint -q "$mount_dir" 2>/dev/null; then
          echo "Vault '$name' is not mounted"
          exit 0
        fi

        echo "Unmounting vault: $name"
        ${fusermount3} -u "$mount_dir"
        echo "Vault unmounted"
      }

      list_vaults() {
        if [ ! -d "$VAULTS_PATH" ]; then
          echo "No vaults directory found: $VAULTS_PATH"
          exit 0
        fi

        echo "Available vaults in $VAULTS_PATH:"
        local vault
        for vault in "$VAULTS_PATH"/*; do
          if [ -f "$vault/gocryptfs.conf" ]; then
            if mountpoint -q "$MOUNT_PATH/$(basename "$vault")" 2>/dev/null; then
              echo "  - $(basename "$vault") (mounted)"
            else
              echo "  - $(basename "$vault")"
            fi
          fi
        done
      }

      show_status() {
        echo "Mounted vaults:"
        local uid
        uid=$(id -u)
        findmnt --types fuse.gocryptfs --output TARGET,SOURCE,FS-OPTIONS \
          | grep -E "^TARGET|user_id=$uid(,|\$)" || echo "  (none)"
      }

      case "''${1:-}" in
        create)
          [ -z "''${2:-}" ] && show_usage && exit 1
          create_vault "$2"
          ;;
        create-defaults)
          create_defaults
          ;;
        mount)
          [ -z "''${2:-}" ] && show_usage && exit 1
          mount_vault "$2"
          ;;
        unmount)
          [ -z "''${2:-}" ] && show_usage && exit 1
          unmount_vault "$2"
          ;;
        unmount-all)
          vault-unmount-all
          ;;
        list)
          list_vaults
          ;;
        status)
          show_status
          ;;
        *)
          show_usage
          exit 1
          ;;
      esac
    '';
  };
in
{
  options.security.folderEncryption = {
    enable = mkEnableOption "Per-folder encryption with gocryptfs";

    users = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          vaultsPath = mkOption {
            type = types.str;
            description = ''
              Absolute path to the encrypted vault storage. It must be a
              literal path: tmpfiles does not expand $HOME.
            '';
            example = "/home/alice/vaults";
          };

          mountPath = mkOption {
            type = types.str;
            description = "Absolute path under which unlocked vaults are mounted.";
            example = "/home/alice/mnt";
          };

          defaultVaults = mkOption {
            type = types.listOf types.str;
            default = [];
            description = ''
              Vault names that `vault-manage-simple create-defaults` creates
              if missing. They are never created automatically, because
              gocryptfs -init has to ask for a passphrase.
            '';
            example = [ "secure" "projects" "personal" ];
          };
        };
      });
      default = {};
      description = "Per-user vault configuration";
    };

    autoUnmountOnLogout = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Unmount the user's gocryptfs vaults when their graphical session ends
        (Hyprland exit stops graphical-session.target) or when their systemd
        user manager stops (last login session closed).
      '';
    };

    idleTimeout = mkOption {
      type = types.ints.unsigned;
      default = 0;
      description = ''
        Lock vaults mounted with vault-manage-simple after N minutes with no
        open files or working directories inside them (gocryptfs -idle).
        0 disables it. Vaults mounted by other tools are not affected.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = flatten (mapAttrsToList (username: userCfg:
      map (path: {
        assertion = hasPrefix "/" path && !(hasInfix "$" path);
        message = "security.folderEncryption.users.${username}: '${path}' must be a literal absolute path (tmpfiles does not expand $HOME).";
      }) [ userCfg.vaultsPath userCfg.mountPath ]
    ) cfg.users);

    environment.systemPackages = [
      pkgs.gocryptfs
      vaultManageSimple
      unmountAll
    ];

    # Provides the setuid fusermount3 wrapper that gocryptfs and the unmount
    # helpers need. user_allow_other is deliberately left off (the NixOS
    # default): gocryptfs does not need it, and with it a vault mounted with
    # -allow_other would be readable by every local user and service.
    programs.fuse.enable = true;

    # Per-user settings for vault-manage-simple. Root owns these files, so
    # sourcing them cannot be used to inject anything the user could not
    # already run.
    environment.etc = mapAttrs' (username: userCfg:
      nameValuePair "folder-encryption/${username}.env" {
        mode = "0444";
        text = ''
          CONF_VAULTS_PATH=${escapeShellArg userCfg.vaultsPath}
          CONF_MOUNT_PATH=${escapeShellArg userCfg.mountPath}
          CONF_IDLE_MINUTES=${toString cfg.idleTimeout}
          CONF_DEFAULT_VAULTS=${escapeShellArg (concatStringsSep " " userCfg.defaultVaults)}
        '';
      }) cfg.users;

    # Create vault directories for each user
    systemd.tmpfiles.rules = flatten (
      mapAttrsToList (username: userCfg: [
        "d ${userCfg.vaultsPath} 0700 ${username} ${groupOf username} - -"
        "d ${userCfg.mountPath} 0700 ${username} ${groupOf username} - -"
      ]) cfg.users
    );

    # Auto-unmount on logout. A systemd user unit is used instead of PAM:
    # pam_exec in the greetd stack would run as root on close_session, miss
    # SSH-only sessions, and an error in a hand-written PAM line can lock
    # everyone out, whereas a failing user unit only logs. Two units, both
    # unmounting when stopped:
    #  - vault-autounmount is PartOf graphical-session.target, so leaving
    #    Hyprland (Home Manager's exit hook stops hyprland-session.target,
    #    which propagates) locks the vaults.
    #  - vault-autounmount-manager has no PartOf and lives as long as the user
    #    manager, so vaults mounted over SSH from the laptop, also after
    #    leaving Hyprland, lock when the last session closes.
    systemd.user.services.vault-autounmount-manager = mkIf cfg.autoUnmountOnLogout {
      description = "Lock gocryptfs vaults when the user manager stops";
      wantedBy = [ "default.target" ];
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.coreutils}/bin/true";
        ExecStop = "${unmountAll}/bin/vault-unmount-all";
        TimeoutStopSec = 30;
      };
    };

    systemd.user.services.vault-autounmount = mkIf cfg.autoUnmountOnLogout {
      description = "Lock gocryptfs vaults when the graphical session ends";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      # A rebuild must not stop (and so lock) vaults in the middle of work.
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.coreutils}/bin/true";
        ExecStop = "${unmountAll}/bin/vault-unmount-all";
        # Never hold up logout or shutdown for long.
        TimeoutStopSec = 30;
      };
    };
  };
}
