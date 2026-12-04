# Twice-weekly Pixel 8 Pro backup over the home WireGuard tunnel
# (docs/PHONE-PHOTO-SYNC.md). The file name predates the full phone backup.
#
#   phone (Syncthing-Fork, send-only)  --wg-home-->  this PC (Syncthing, receive-only)
#   /storage/emulated/0/DCIM, Pictures, Movies       ~/Data/personal/photos/pixel-8-pro/
#   /storage/emulated/0 (the rest of it)             ~/Data/personal/phone/pixel-8-pro/storage
#   .../Android/media/com.whatsapp/WhatsApp/Databases
#                                                    ~/Data/personal/phone/pixel-8-pro/whatsapp-databases
#
# Together the five folders hold all of the phone's internal shared storage, so
# a new phone can be restored from here (what is NOT covered: the doc). The
# storage folder ignores the paths the other four folders send, so no file
# travels twice and no Syncthing folder is nested in another, on either side.
#
# Syncthing does not run all the time: photo-sync.timer starts it every Sunday
# and Wednesday at 02:00 (or at the next boot if the PC was off), and
# photo-sync-stop.timer stops it 6 hours after any start, scheduled or manual
# (`sudo systemctl start syncthing`). It listens only on the tunnel address,
# with discovery, relays and NAT traversal off, so it is reachable from
# nothing but the phone through wg-home.
#
# Photos and storage are an archive: receive-only with ignoreDelete, so deleting
# files on the phone to free space never deletes them here. Files Syncthing
# would otherwise remove or overwrite (a phone edit, a reused name such as
# 1.jpg, or "Revert Local Changes" in the GUI) are moved into the folder's
# .stversions/ first and never cleaned out automatically. The WhatsApp
# database folder is a mirror instead (see whatsappDatabases below).
{ config, lib, pkgs, ... }:
let
  phoneSyncthingId = config.photoSync.phoneSyncthingId;

  # Literals, not config.users.users.*: syncthing's module defines users.users,
  # so reading it back here is infinite recursion.
  user = { name = "sam-desktop"; group = "users"; home = "/home/sam-desktop"; };
  # ~/Data is the encrypted WD (/mnt/data, NTFS-3G). The photo folders keep
  # their existing place next to the earlier manual copies (WhatsApp/,
  # SHA256SUMS); the rest of the phone goes in a tree of its own.
  photos = "${user.home}/Data/personal/photos/pixel-8-pro";
  phone = "${user.home}/Data/personal/phone/pixel-8-pro";
  wg = config.networking.wireguard-home.tunnels.phone;
  serverIP = lib.head (lib.splitString "/" wg.address);
  phoneIP = lib.head (lib.splitString "/" wg.peer.address);
  device = "pixel-8-pro";

  # Android's thumbnail cache, items in the Photos bin and half-written
  # captures, at any depth. Defence in depth: ignore patterns are not synced,
  # so the phone needs the same ones (docs/PHONE-PHOTO-SYNC.md, step 7).
  commonIgnores = [ ".thumbnails" ".trashed-*" ".pending-*" ];

  # The archive settings shared by the photo and storage folders. Folder IDs
  # must match the phone's exactly.
  archive = { id, label, path, ignorePatterns }: {
    inherit id label path ignorePatterns;
    type = "receiveonly";
    devices = lib.optional (phoneSyncthingId != null) device;
    # Phone deletions are not applied here (archive, not mirror).
    ignoreDelete = true;
    # ignoreDelete does not cover overwrites or a GUI revert (which deletes
    # every file the phone does not have): keep those in .stversions/.
    # cleanoutDays = 0 means never expire; keep is versions per file.
    versioning = {
      type = "simple";
      params = { keep = "10"; cleanoutDays = "0"; };
    };
    # NTFS-3G (~/Data) cannot store Unix permissions anyway.
    ignorePerms = true;
  };

  photoFolder = name: archive {
    id = "${device}-${lib.toLower name}";
    label = "Pixel 8 Pro ${name}";
    path = "${photos}/${name}";
    ignorePatterns = commonIgnores;
  };

  whatsappDatabases = "Android/media/com.whatsapp/WhatsApp/Databases";

  # Everything else in internal shared storage (/storage/emulated/0). A leading
  # "/" anchors a pattern to the folder root; an ignored directory is skipped
  # with everything in it. Same list as the phone's (doc, step 7).
  storageIgnores = [
    "// Sent by their own folders"
    "/DCIM"
    "/Pictures"
    "/Movies"
    "/${whatsappDatabases}"
    "// Unreadable to apps since Android 11; app data is not backed up"
    "/Android/data"
    "/Android/obb"
    "// Other people's WhatsApp statuses (a 24-hour cache)"
    "/Android/media/com.whatsapp/WhatsApp/Media/.Statuses"
  ] ++ commonIgnores;
in
{
  imports = [ ../../modules/network/wireguard-home.nix ];

  options.photoSync.phoneSyncthingId = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "ABCDEFG-HIJKLMN-OPQRSTU-VWXYZ23-4567ABC-DEFGHIJ-KLMNOPQ-RSTUVWX";
    description = ''
      The phone's Syncthing device ID (Syncthing-Fork: menu > Show device ID).
      While null, no device is configured and the folders are not shared.
    '';
  };

  config = {
    # Syncthing-Fork on the Pixel 8 Pro (docs/PHONE-PHOTO-SYNC.md); a public
    # identifier, not a secret. Set to null to stop sharing the folders (the
    # rebuild then prints a warning).
    photoSync.phoneSyncthingId = "ZIHRVLO-SZC2RIN-HBV2VVG-HTBIKYQ-42VVVFC-2DGYZF2-MBWVADF-TYT73AK";

    # The phone's own tunnel (the laptop has a separate one, laptop-tunnel.nix),
    # so either can be rotated without touching the other. Keys are agenix
    # secrets (devtowerIntelKeys in secrets/secrets.nix), decrypted to
    # /run/agenix/ in the full stage; other stages leave wg-home out with a
    # warning.
    networking.wireguard-home.tunnels.phone = {
      interface = "wg-home";
      listenPort = 51821;
      address = "10.200.0.1/24";
      privateKeyAge = ../../secrets/wireguard-home-devtower-intel-private.age;
      documentation = "docs/PHONE-PHOTO-SYNC.md";
      peer = {
        # The phone's WireGuard app public key (not secret)
        publicKey = "wlNsEvyw2GGgM7xGCMAZ12/o/9jzpK8NtianXUwLhAE=";
        presharedKeyAge = ../../secrets/wireguard-home-devtower-intel-phone-psk.age;
        address = "10.200.0.2/32";
        allowedTCPPorts = [ 22000 ]; # Syncthing only
      };
    };

    warnings = lib.optional (phoneSyncthingId == null) ''
      photo-sync: the phone's Syncthing device ID is not set in
      hosts/devtower-intel/photo-sync.nix, so the phone backup folders are not
      shared with any device yet (docs/PHONE-PHOTO-SYNC.md).
    '';

    services.syncthing = {
      enable = true;
      user = user.name;
      group = user.group;
      dataDir = user.home;
      configDir = "${user.home}/.config/syncthing";
      guiAddress = "127.0.0.1:8384";
      openDefaultPorts = false; # wireguard-home allows 22000 on the tunnels only
      overrideDevices = true;
      overrideFolders = true;

      settings = {
        options = {
          listenAddresses = [ "tcp://${serverIP}:22000" ];
          globalAnnounceEnabled = false;
          localAnnounceEnabled = false;
          relaysEnabled = false;
          natEnabled = false;
          urAccepted = -1;
          crashReportingEnabled = false;
        };

        devices = lib.optionalAttrs (phoneSyncthingId != null) {
          ${device} = {
            id = phoneSyncthingId;
            # Either side may dial; both directions stay inside the tunnel.
            addresses = [ "tcp://${phoneIP}:22000" ];
            autoAcceptFolders = false;
          };
        };

        # Desktop paths are siblings, never nested: a folder inside another
        # would be scanned (and archived) twice.
        folders = {
          "${device}-dcim" = photoFolder "DCIM";
          "${device}-pictures" = photoFolder "Pictures";
          "${device}-movies" = photoFolder "Movies";

          "${device}-storage" = archive {
            id = "${device}-storage";
            label = "Pixel 8 Pro storage";
            path = "${phone}/storage";
            ignorePatterns = storageIgnores;
          };

          # WhatsApp's encrypted local chat backups (msgstore*.db.crypt*).
          # WhatsApp rewrites msgstore.db.crypt<N> nightly and (as observed,
          # not documented) keeps about a week of dated copies, deleting older
          # ones itself, so this is a mirror (ignoreDelete off) rather than an
          # ever-growing archive.
          # Whatever the phone deletes or replaces is moved into .stversions/
          # and removed from there after 30 days: simple versioning applies
          # cleanoutDays to every version, and keep = 30 is above the ~9
          # versions per file that two runs a week can make in 30 days.
          # (Trash can versioning would also expire after 30 days, but keeps
          # only the newest copy of each file name.)
          "${device}-whatsapp-databases" = {
            id = "${device}-whatsapp-databases";
            label = "Pixel 8 Pro WhatsApp databases";
            path = "${phone}/whatsapp-databases";
            type = "receiveonly";
            devices = lib.optional (phoneSyncthingId != null) device;
            ignoreDelete = false;
            versioning = {
              type = "simple";
              params = { keep = "30"; cleanoutDays = "30"; };
            };
            ignorePerms = true;
            ignorePatterns = commonIgnores;
          };
        };
      };
    };

    systemd.services.syncthing = {
      # Not at boot: only photo-sync.timer or a manual start runs it.
      wantedBy = lib.mkForce [ ];
      # No ~/Sync default folder on the first start (overrideFolders would drop
      # it from the config but leave the directory behind).
      environment.STNODEFAULTFOLDER = "yes";
      # Apply the declarative config, and arm the auto-stop, on every start.
      wants = [ "syncthing-init.service" "photo-sync-stop.timer" ];
      after = [ "wireguard-${wg.interface}.service" ];
      # Never write into the empty ~/Data mountpoint when the WD is not mounted.
      # With the drive mounted, Syncthing creates a missing folder path itself
      # (and its .stfolder marker) as sam-desktop when it adds the folder, so
      # the new phone/ tree needs no tmpfiles rule. One would be wrong here: a
      # tmpfiles run with the WD absent would create it, as root, under the
      # empty mountpoint on /home.
      unitConfig.RequiresMountsFor = [ photos phone ];
    };
    # Upstream pulls this (and, via Requires=, syncthing) in at boot.
    systemd.services.syncthing-init.wantedBy = lib.mkForce [ ];

    systemd.timers.photo-sync = {
      description = "Twice-weekly Pixel 8 Pro backup window (Sunday, Wednesday)";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sun,Wed *-*-* 02:00:00";
        Persistent = true;
        Unit = "syncthing.service";
      };
    };

    # Armed by syncthing.service (Wants=), so it bounds manual starts too. BindsTo
    # disarms it whenever syncthing stops for any reason, and PartOf re-arms it
    # on restart, so every run gets a fresh 6 hours. To keep a manual run going
    # longer, stop photo-sync.timer too, not just this one: any start job for
    # syncthing.service (the Sun/Wed 02:00 tick, a Persistent= catch-up) also
    # starts its Wants= even while syncthing is already running, which re-arms
    # a stopped photo-sync-stop.timer for another 6 hours:
    #   sudo systemctl stop photo-sync.timer photo-sync-stop.timer
    # (a reboot, or a switch that changes photo-sync.timer, starts it again;
    # docs/PHONE-PHOTO-SYNC.md, "First full sync").
    systemd.timers.photo-sync-stop = {
      description = "Stop Syncthing 6 hours after it starts";
      bindsTo = [ "syncthing.service" ];
      partOf = [ "syncthing.service" ];
      after = [ "syncthing.service" ];
      timerConfig = {
        OnActiveSec = "6h";
        Unit = "photo-sync-stop.service";
      };
    };

    # An explicit stop, not RuntimeMaxSec: a runtime timeout counts as a failure,
    # which syncthing's Restart=on-failure would answer by starting it again.
    systemd.services.photo-sync-stop = {
      description = "End the Syncthing phone backup window";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${config.systemd.package}/bin/systemctl stop syncthing.service";
      };
    };
  };
}
