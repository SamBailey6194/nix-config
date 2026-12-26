{ config, lib, pkgs, ... }:

# Scheduled CVE scans of the running system (Phase 3D). See
# docs/SECURITY-HARDENING.md and scripts/vuln-scan.py.
#
#   vulnix  weekly. The same scan as `just audit-cves`: the runtime closure of
#           /run/current-system against NVD, with config/vulnix/whitelist.toml
#           copied into the store, so the two agree. vulnix knows Nix package
#           names and hides CVEs whose patch is named after them, so this is
#           the list to act on.
#   grype   monthly. sbomnix writes a CycloneDX SBOM of the same closure and
#           grype scans that. grype has only CPE matching for Nix packages and
#           cannot see Nix patches (a test run on devtower-intel gave 687
#           matches, 192 of them for the kernel), so it is a second opinion
#           for products vulnix misnames, not a to-do list: only new
#           High/Critical entries alert. Scanning the store as a directory
#           would be slower and find almost nothing, since grype has no Nix
#           cataloguer; vulnxscan (sbomnix's wrapper) adds per-package OSV and
#           GitHub queries that take far longer for little extra signal.
#
# Each run keeps a report under /var/lib/vuln-scan/<scanner>/<date>.txt (the
# last `keep`), logs a summary to the journal, and raises a desktop
# notification only for findings that were not in the previous report, by
# the same systembus-notify path smartd uses (modules/storage/disk-health.nix).
# `vuln-scan-report` prints the latest reports without root.
#
# Nothing here can hold up boot, greetd, sshd or WireGuard: the services are
# started only by their timers, nothing is ordered after them, a rebuild never
# restarts a running scan, and an offline machine skips the scan with one
# journal line (exit 0). The scans run as an unprivileged system user, in the
# workload slice at idle CPU and I/O priority.

let
  cfg = config.security.vulnScan;

  vulnScan = pkgs.stdenvNoCC.mkDerivation {
    pname = "vuln-scan";
    version = "1.0.0";

    src = lib.fileset.toSource {
      root = ../../scripts;
      fileset = lib.fileset.unions [
        ../../scripts/vuln-scan.py
        ../../scripts/tests/test_vuln_scan.py
      ];
    };

    nativeBuildInputs = [ pkgs.makeWrapper ];
    nativeCheckInputs = [ pkgs.python3 ];

    dontConfigure = true;
    dontBuild = true;

    # Synthetic vulnix and grype output: no network, no store queries.
    doCheck = true;
    checkPhase = ''
      runHook preCheck
      python3 -m unittest -v tests.test_vuln_scan
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall
      install -Dm644 vuln-scan.py "$out/libexec/vuln-scan.py"
      makeWrapper ${pkgs.python3.interpreter} "$out/bin/vuln-scan" \
        --add-flags "-I $out/libexec/vuln-scan.py" \
        --prefix PATH : ${lib.makeBinPath [ pkgs.vulnix pkgs.sbomnix pkgs.grype pkgs.dbus ]}
      makeWrapper ${pkgs.python3.interpreter} "$out/bin/vuln-scan-report" \
        --add-flags "-I $out/libexec/vuln-scan.py report"
      runHook postInstall
    '';

    meta = {
      description = "Scheduled vulnix and grype scans of the running NixOS system, with diffed reports";
      mainProgram = "vuln-scan";
      platforms = lib.platforms.linux;
    };
  };

  # Kept in the store so the timer and `just audit-cves` read the same file.
  whitelist = "${cfg.vulnix.whitelist}";

  # Shared by both scanners: unprivileged, low priority, read-only system.
  # Network stays on (NVD feeds, grype DB, sbomnix's CPE dictionary); store
  # queries go through the nix-daemon socket.
  scanService = scanner: execArgs: timeout: {
    description = "Vulnerability scan of the running system (${scanner})";
    documentation = [ "file:${vulnScan}/libexec/vuln-scan.py" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "nix-daemon.socket" ];
    # A rebuild must not restart (or wait on) a scan that is running.
    restartIfChanged = false;
    environment = {
      HOME = "/var/cache/vuln-scan";
      XDG_CACHE_HOME = "/var/cache/vuln-scan";
      NIX_REMOTE = "daemon";
    };
    serviceConfig = {
      Type = "oneshot";
      User = "vuln-scan";
      Group = "vuln-scan";
      ExecStart = "${vulnScan}/bin/vuln-scan run ${scanner} --keep ${toString cfg.keep}"
        + lib.optionalString cfg.notify " --notify" + " ${execArgs}";
      StateDirectory = "vuln-scan";
      StateDirectoryMode = "0755";
      CacheDirectory = "vuln-scan";
      CacheDirectoryMode = "0700";
      UMask = "0022";
      # First runs download the whole NVD feed set or the grype DB.
      TimeoutStartSec = timeout;

      Slice = "workload.slice";
      Nice = 19;
      CPUSchedulingPolicy = "idle";
      IOSchedulingClass = "idle";

      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
      RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
    };
  };

  scanTimer = scanner: onCalendar: {
    description = "Scheduled vulnerability scan (${scanner})";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = onCalendar;
      # Desktops are often off at the set time: run at the next boot instead,
      # spread out so it does not land on login.
      Persistent = true;
      RandomizedDelaySec = "2h";
    };
  };
in
{
  options.security.vulnScan = {
    enable = lib.mkEnableOption "scheduled vulnix (weekly) and grype (monthly) scans of the running system";

    keep = lib.mkOption {
      type = lib.types.ints.positive;
      default = 12;
      description = "Reports kept per scanner under /var/lib/vuln-scan.";
    };

    notify = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Desktop notification (systembus-notify, as smartd uses) when a scan
        finds CVEs that were not in the previous report. Always journalled.
      '';
    };

    vulnix = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Weekly vulnix scan of /run/current-system's runtime closure.";
      };
      onCalendar = lib.mkOption {
        type = lib.types.str;
        default = "Sun *-*-* 12:00:00";
        description = "When the vulnix scan runs (systemd.time(7)); missed runs happen at the next boot.";
      };
      whitelist = lib.mkOption {
        type = lib.types.path;
        default = ../../config/vulnix/whitelist.toml;
        description = "vulnix whitelist: false positives only, never real CVEs (see the file's header).";
      };
    };

    grype = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Monthly grype scan of an sbomnix SBOM of /run/current-system (CPE matching; advisory).";
      };
      onCalendar = lib.mkOption {
        type = lib.types.str;
        default = "*-*-01 13:00:00";
        description = "When the grype scan runs (systemd.time(7)); missed runs happen at the next boot.";
      };
      notifySeverities = lib.mkOption {
        type = lib.types.listOf (lib.types.enum [ "Critical" "High" "Medium" "Low" "Negligible" "Unknown" ]);
        default = [ "Critical" "High" ];
        description = "grype severities whose new findings raise a desktop notification; the rest are only journalled and reported.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      environment.systemPackages = [ vulnScan ];

      users.users.vuln-scan = {
        isSystemUser = true;
        group = "vuln-scan";
        description = "Scheduled vulnerability scans";
        home = "/var/cache/vuln-scan";
      };
      users.groups.vuln-scan = { };

      # Forwards the scans' system-bus notifications to each desktop session
      # (dunst). disk-health.nix already turns it on through smartd.
      services.systembus-notify.enable = lib.mkIf cfg.notify (lib.mkDefault true);
    }

    (lib.mkIf cfg.vulnix.enable {
      systemd.services.vuln-scan-vulnix = scanService "vulnix" "--whitelist ${whitelist}" "3h";
      systemd.timers.vuln-scan-vulnix = scanTimer "vulnix" cfg.vulnix.onCalendar;
    })

    (lib.mkIf cfg.grype.enable {
      systemd.services.vuln-scan-grype = scanService "grype"
        "--notify-severity ${lib.concatStringsSep "," cfg.grype.notifySeverities}" "3h";
      systemd.timers.vuln-scan-grype = scanTimer "grype" cfg.grype.onCalendar;
    })
  ]);
}
