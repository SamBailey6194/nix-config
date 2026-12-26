# LUKS header backups on the KEYS recovery stick (Phase 2), and the header
# restore test (Phase 3F).
#
# The automatic header copies in /var/lib/luks-backups (luks-encryption.nix)
# live inside cryptroot, so they are no use when cryptroot's own header is the
# thing that broke. docs/BACKUP-AND-DATA-ENCRYPTION.md (finishing step 5) keeps
# an age-encrypted copy of each header off the drive, on the KEYS stick. This
# module turns that manual procedure into two commands:
#
#   luks-backup-usb       fresh luksHeaderBackup of every LUKS device in this
#                         configuration, age-encrypted (age -p, as the doc does,
#                         unless recipients are set) to
#                         KEYS/luks/<host>/NAME-header-<UTC stamp>.age, checked
#                         by decrypting the copy on the stick and comparing it.
#                         Never deletes or overwrites anything on the stick.
#   luks-header-verify    decrypts the newest backup per device to tmpfs and
#                         checks it is a valid header for the live device, and
#                         whether the live header changed since (TPM re-enrolment
#                         after a BIOS update changes it). --test-passphrase also
#                         checks a passphrase opens the backup header.
#
# Both are manual on purpose: the stick is normally unplugged, the age prompts
# need a person at a terminal, and a run with the stick missing must say so
# rather than exit 0 quietly. Run them as the user (just luks-backup-usb /
# just luks-header-verify): they find the stick by label first, then ask sudo
# once to re-run themselves as root, because cryptsetup needs root to read the
# headers and the plaintext header must stay in a root-only tmpfs folder.
#
# A quarterly user timer only reminds you that the restore test is due; it
# never touches a drive or the stick. Nothing here runs at boot, so it can never
# hold up boot, greetd, sshd or WireGuard.
#
# The device list comes from the configuration: boot.initrd.luks.devices (which
# security.luksEncryption.devices feeds), plus LUKS entries in
# environment.etc.crypttab (devtower-intel unlocks its store drive after boot
# from there), plus extraDevices. Devices not present at run time (an
# unconverted drive, a placeholder UUID) are skipped with a warning.

{ config, lib, pkgs, ... }:

let
  inherit (lib)
    mkEnableOption mkOption mkIf types concatStringsSep mapAttrsToList
    hasPrefix removePrefix filter elemAt length escapeShellArg
    listToAttrs nameValuePair;

  cfg = config.security.luksBackupUsb;

  # crypttab "source" field to a device path. Anything else (none, a key file
  # spec, an unknown tag) is left out.
  crypttabSource = src:
    if hasPrefix "UUID=" src then "/dev/disk/by-uuid/${removePrefix "UUID=" src}"
    else if hasPrefix "PARTUUID=" src then "/dev/disk/by-partuuid/${removePrefix "PARTUUID=" src}"
    else if hasPrefix "LABEL=" src then "/dev/disk/by-label/${removePrefix "LABEL=" src}"
    else if hasPrefix "/dev/" src then src
    else null;

  # Entries from a crypttab text: "name source [key] [options]". Entries that
  # say plain, tcrypt or bitlk are not LUKS; anything else is checked with
  # cryptsetup isLuks at run time anyway.
  crypttabEntries = text:
    let
      lines = filter (l: l != "" && !(hasPrefix "#" l))
        (map (l: lib.trim l) (lib.splitString "\n" text));
      fields = l: filter (w: builtins.isString w && w != "") (builtins.split "[[:space:]]+" l);
      notLuks = opts: builtins.any (o: builtins.elem o [ "plain" "tcrypt" "bitlk" "tcrypt-veracrypt" ])
        (lib.splitString "," opts);
      entry = l:
        let
          f = fields l;
          dev = if length f >= 2 then crypttabSource (elemAt f 1) else null;
          opts = if length f >= 4 then elemAt f 3 else "";
        in
        if dev == null || notLuks opts then null else nameValuePair (elemAt f 0) dev;
    in
    listToAttrs (filter (e: e != null) (map entry lines));

  etcCrypttab = config.environment.etc.crypttab or null;
  crypttabDevices =
    if etcCrypttab != null && etcCrypttab.enable && etcCrypttab.text != null
    then crypttabEntries etcCrypttab.text
    else { };

  initrdDevices = lib.mapAttrs (_: d: d.device) config.boot.initrd.luks.devices;

  devices = initrdDevices // crypttabDevices // cfg.extraDevices;

  devicesFile = pkgs.writeText "luks-backup-usb-devices"
    (concatStringsSep "" (mapAttrsToList (name: dev: "${name}\t${dev}\n") devices));

  recipientsFile =
    if cfg.recipients == [ ] then ""
    else pkgs.writeText "luks-backup-usb-recipients" (concatStringsSep "\n" cfg.recipients + "\n");

  stateDir = "/var/lib/luks-backup-usb";

  # One group, so the shellcheck directive covers every line: not each tool
  # uses every setting.
  preamble = tool: ''
    # shellcheck disable=SC2034
    {
    LUKS_TOOL=${escapeShellArg tool}
    LUKS_HOST=${escapeShellArg config.networking.hostName}
    LUKS_STICK_LABEL=${escapeShellArg cfg.stickLabel}
    LUKS_SUBDIR=${escapeShellArg cfg.directory}
    LUKS_DEVICES_FILE=${devicesFile}
    LUKS_RECIPIENTS_FILE=${escapeShellArg recipientsFile}
    LUKS_IDENTITY=${escapeShellArg cfg.identityFile}
    LUKS_LATEST=${if cfg.latestCopy then "1" else "0"}
    LUKS_STATE_DIR=${stateDir}
    }
  '';

  common = builtins.readFile ../../scripts/luks-header-common.sh;

  # inheritPath = false: every command comes from these store paths, under
  # sudo or not, whatever the caller's PATH holds.
  runtimeInputs = with pkgs; [ age cryptsetup util-linux coreutils findutils gnugrep gnused diffutils ];

  rootTool = tool: script: pkgs.writeShellApplication {
    name = "${tool}-root";
    inherit runtimeInputs;
    inheritPath = false;
    text = preamble tool + common + builtins.readFile script;
  };

  # The user-facing command: check the stick without root (so a missing stick
  # costs no sudo prompt), then re-run the root part through sudo. sudo keeps
  # the controlling terminal, so age's and cryptsetup's prompts work.
  userTool = tool: script:
    let root = rootTool tool script;
    in pkgs.writeShellApplication {
      name = tool;
      inherit runtimeInputs;
      inheritPath = false;
      text = preamble tool + common + ''
        for arg in "$@"; do
          case "$arg" in
            -h | --help) exec ${root}/bin/${tool}-root "$@" ;;
          esac
        done
        if [ "$(id -u)" -eq 0 ]; then
          exec ${root}/bin/${tool}-root "$@"
        fi
        find_stick >/dev/null
        if [ ! -x /run/wrappers/bin/sudo ]; then
          die "needs root for cryptsetup and sudo is not available; run ${root}/bin/${tool}-root as root."
        fi
        exec /run/wrappers/bin/sudo -- ${root}/bin/${tool}-root "$@"
      '';
    };

  backupTool = userTool "luks-backup-usb" ../../scripts/luks-backup-usb.sh;
  verifyTool = userTool "luks-header-verify" ../../scripts/luks-header-verify.sh;

  reminder = pkgs.writeShellApplication {
    name = "luks-header-verify-reminder";
    runtimeInputs = with pkgs; [ coreutils libnotify util-linux ];
    inheritPath = false;
    text = ''
      last=never
      if [ -r ${stateDir}/last-verify ]; then
        last=$(cat ${stateDir}/last-verify)
      fi
      msg="The quarterly LUKS header restore test is due (last run: $last). Plug in the ${cfg.stickLabel} stick and run: just luks-header-verify"
      echo "$msg"
      # A desktop notification when a session is up; otherwise the journal
      # line above is all there is, and the timer fires again next quarter.
      notify-send --app-name="LUKS headers" --urgency=normal --icon=drive-removable-media \
        "LUKS header restore test due" "$msg" 2>/dev/null || true
    '';
  };
in
{
  options.security.luksBackupUsb = {
    enable = mkEnableOption ''
      the luks-backup-usb and luks-header-verify commands, which keep
      age-encrypted LUKS header backups on the KEYS recovery stick and test
      them. Both are manual; nothing runs at boot
    '';

    stickLabel = mkOption {
      type = types.str;
      default = "KEYS";
      description = "Filesystem label of the recovery stick (found with findmnt -S LABEL=...).";
    };

    directory = mkOption {
      type = types.str;
      default = "luks";
      description = "Folder on the stick for header backups; each host writes to <directory>/<hostName>.";
    };

    extraDevices = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = { cryptdata = "/dev/disk/by-uuid/00000000-0000-0000-0000-000000000000"; };
      description = ''
        LUKS devices to back up besides those found in boot.initrd.luks.devices
        and /etc/crypttab, as name -> device path (by UUID).
      '';
    };

    recipients = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "ssh-ed25519 AAAA... sam@keys-recovery" ];
      description = ''
        age recipients (age1... or SSH public keys) to encrypt headers to.
        Empty (the default) encrypts with a passphrase (age -p), as
        docs/BACKUP-AND-DATA-ENCRYPTION.md does. With recipients, the check
        step decrypts with identityFile on the stick.
      '';
    };

    identityFile = mkOption {
      type = types.str;
      default = "agenix/id_ed25519_recovery";
      description = "Identity on the stick (relative path) used to decrypt in recipient mode.";
    };

    latestCopy = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Also write NAME-header-latest.age next to the date-stamped files. This
        is the one file that gets overwritten on each run; the stamped files
        are never touched.
      '';
    };

    reminder = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Quarterly desktop reminder that the header restore test (luks-header-verify) is due.";
      };
      onCalendar = mkOption {
        type = types.str;
        default = "*-01,04,07,10-01 10:00:00";
        description = "When the reminder fires (systemd calendar event).";
      };
    };

    devices = mkOption {
      type = types.attrsOf types.str;
      readOnly = true;
      internal = true;
      description = "The resolved name -> device list the commands use (for inspection).";
    };
  };

  config = mkIf cfg.enable {
    security.luksBackupUsb.devices = devices;

    environment.systemPackages = [ backupTool verifyTool ];

    # Readable by the user, so the reminder can show the last test date.
    systemd.tmpfiles.rules = [ "d ${stateDir} 0755 root root -" ];

    # A user unit: it needs the session bus for notify-send and nothing else.
    # Persistent, so a quarter that starts with the machine off still reminds
    # at the next login.
    systemd.user.services.luks-header-verify-reminder = mkIf cfg.reminder.enable {
      description = "Remind that the LUKS header restore test is due";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${reminder}/bin/luks-header-verify-reminder";
      };
    };
    systemd.user.timers.luks-header-verify-reminder = mkIf cfg.reminder.enable {
      description = "Quarterly LUKS header restore test reminder";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.reminder.onCalendar;
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
    };
  };
}
