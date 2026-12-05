# Managed policies shared with the Ubuntu browser_setup repository.
{ config, lib, pkgs, inputs, ... }:
let
  cfg = config.services.browserPolicies;
  bs = inputs.browser_setup;
  # Downloads land in ~/Downloads, the folder the download sorter and
  # clamonacc scan (modules/security/download-antivirus.nix). These policies
  # lock the download folder and turn off "ask where to save". Save Page/Link
  # As still opens a file picker in every browser; that path is not covered.
  # Gecko expands ${home}; Chromium on Linux does not, but has ${user_name}.
  downloadPolicies = {
    DownloadDirectory = "\${home}/Downloads";
    PromptForDownloadLocation = false;
  };
  # LibreWolf (Arkenfox) defaults this to true: files opened straight from the
  # download panel are kept in /tmp, outside both scanners. Locked off for
  # every Gecko browser, so they are written to ~/Downloads instead.
  geckoDownloadPolicies = downloadPolicies // {
    Preferences."browser.download.start_downloads_in_tmp_dir" = {
      Value = false;
      Status = "locked";
    };
  };
  withGeckoDownloads = policies: lib.recursiveUpdate policies geckoDownloadPolicies;
  # DDEV sites, as Brave's ProxyBypassList below. *.ddev.site resolves to
  # 127.0.0.1 in public DNS, so the bypass reaches nothing off this machine;
  # through Squid those requests end in its "Access Denied" page. The proxy
  # itself and its lock are unchanged.
  # The mkcert CA (modules/software/ddev-ca.nix) is installed from the policy
  # on every start, so profiles that MCP servers create fresh trust it too.
  # This host's CA and any other machine's it trusts (extraCertificates).
  ddevCAs = lib.attrValues (config.software.ddevCA.trusted or { });
  withGeckoDdev = policies: policies
    // lib.optionalAttrs (policies ? Proxy.Passthrough) {
      Proxy = policies.Proxy // { Passthrough = policies.Proxy.Passthrough + ", .ddev.site"; };
    }
    // lib.optionalAttrs (ddevCAs != [ ]) {
      Certificates = (policies.Certificates or { }) // {
        Install = (policies.Certificates.Install or [ ]) ++ map (c: "${c}") ddevCAs;
      };
    };
  geckoPolicies = file: withGeckoDdev (withGeckoDownloads (lib.importJSON (bs + file)).policies);
  firefoxPolicies = geckoPolicies "/policies/firefox-developer/policies.json";
  librewolfPolicies = geckoPolicies "/policies/librewolf/policies.json";
  zenPolicies = geckoPolicies "/policies/zen/policies.json";
  bravePolicies = (lib.importJSON (bs + "/policies/brave/managed/syntek-accountability.json")) // downloadPolicies // {
    # Every normal user's home is /home/<name> (modules/users).
    DownloadDirectory = "/home/\${user_name}/Downloads";
    # Additional local development bypasses present on the Ubuntu desktop.
    ProxyBypassList = "localhost;127.0.0.1;::1;<local>;*.ddev.site;*.localhost";
  };
  # These are Ubuntu's observed user preferences, rather than extra locks.
  geckoPrefs = ''
    pref("sidebar.verticalTabs", true);
    pref("sidebar.revamp", true);
    pref("browser.toolbars.bookmarks.visibility", "never");
    // Collapsed launcher, as on Ubuntu. With vertical tabs on, Firefox expands
    // the launcher unless sidebar.backupState says otherwise.
    pref("sidebar.backupState", "{\"launcherExpanded\":false,\"launcherVisible\":true}");
    // Profiles last used with horizontal tabs keep "hide-on-close", a
    // horizontal-only mode that leaves the vertical tab launcher hidden.
    pref("sidebar.visibility", "always-show");
  '';
  # Ubuntu's layout: collapsed left sidebar with the URL bar in a top toolbar.
  # Zen ships use-single-toolbar = true, which moves the URL bar into the
  # sidebar; Firefox's default nav-bar springs then centre it at the top.
  zenPrefs = ''
    // First line must be a comment
    pref("zen.view.sidebar-expanded", false);
    pref("zen.view.use-single-toolbar", false);
    pref("zen.view.compact.enable-at-startup", false);
  '';
  # Zen loads policies and AutoConfig beside its actual binary, not the
  # Firefox wrapper: bin/zen-beta is a symlink into the unwrapped package, so
  # Gecko takes that as its install directory (compatibility.ini records it as
  # LastPlatformDir) and never reads the wrapper's mozilla.cfg. The prefs are
  # therefore installed into the unwrapped package, as the policies are. The
  # files are not named autoconfig.js/mozilla.cfg because wrapFirefox writes
  # those through its symlinks into this package and would hit read-only files.
  zenUnwrapped = (inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta-unwrapped.override {
    policies = zenPolicies;
    enablePrivateDesktopEntry = false;
  }).overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      for zenLib in "$out"/lib/zen-bin-*; do
        # Copied read-only from the release tarball.
        chmod u+w "$zenLib"
        if [ -d "$zenLib/defaults" ]; then chmod -R u+w "$zenLib/defaults"; fi
        install -Dm444 ${pkgs.writeText "zen-layout-autoconfig.js" ''
          pref("general.config.filename", "zen-layout.cfg");
          pref("general.config.obscure_value", 0);
        ''} "$zenLib/defaults/pref/zen-layout-autoconfig.js"
        install -Dm444 ${pkgs.writeText "zen-layout.cfg" zenPrefs} "$zenLib/zen-layout.cfg"
      done
    '';
  });
  zen = pkgs.wrapFirefox (zenUnwrapped // { version = zenUnwrapped.firefoxVersion; }) {
    pname = "zen-beta";
    icon = "zen-browser";
    extraPolicies = zenPolicies;
  };
in {
  options.services.browserPolicies.enable = lib.mkEnableOption "shared managed browser policies and local proxy";

  config = lib.mkIf cfg.enable {
    # Every reference to these packages, including Home Manager and launchers,
    # receives the same policies. Avoid installing an unmanaged second wrapper.
    nixpkgs.overlays = [ (final: prev: {
      librewolf = prev.librewolf.override {
        extraPolicies = librewolfPolicies;
        extraPrefs = geckoPrefs;
      };
      firefox-devedition = prev.firefox-devedition.override {
        extraPolicies = firefoxPolicies;
        extraPrefs = geckoPrefs;
      };
    }) ];
    environment.systemPackages = [ pkgs.brave pkgs.librewolf pkgs.firefox-devedition zen ];

    # The source policies require this proxy even before digest secrets exist.
    services.squid = {
      enable = true;
      proxyAddress = "127.0.0.1";
      proxyPort = 3128;
    };

    services.logrotate.settings.squid = lib.mkDefault {
      files = "/var/log/squid/*.log";
      frequency = "daily";
      rotate = 14;
      compress = true;
      delaycompress = true;
      missingok = true;
      notifempty = true;
      su = "squid squid";
      postrotate = "${pkgs.systemd}/bin/systemctl reload squid.service 2>/dev/null || true";
    };

    # Keep inspectable copies for the accountability policy watcher. Gecko's
    # package policies above are authoritative for the launched binaries.
    environment.etc = {
      "brave/policies/managed/syntek-accountability.json".text = builtins.toJSON bravePolicies;
      "librewolf/policies/policies.json".text = builtins.toJSON { policies = librewolfPolicies; };
      "firefox/policies/policies.json".text = builtins.toJSON { policies = firefoxPolicies; };
      "zen/policies/policies.json".text = builtins.toJSON { policies = zenPolicies; };
      "nftables.d/squid-quic-block.nft".source = bs + "/network/squid-quic-block.nft";
    };

    # --------------------------------------------------- QUIC firewall backstop
    # Reject outbound UDP/443 so QUIC/HTTP-3 fails fast and every browser falls
    # back to TCP/443 through Squid (where it is logged). Loaded as a standalone
    # `inet squid_quic_block` table WITHOUT networking.nftables.enable, which
    # would blacklist ip_tables and break the existing iptables Mullvad kill
    # switch. The table's declare-then-delete pair makes reloads idempotent and
    # it coexists with the iptables rules.
    systemd.services.squid-quic-block = {
      description = "Reject QUIC (UDP/443) so browsers fall back to TCP through Squid";
      after = [ "network-pre.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.nftables}/bin/nft -f /etc/nftables.d/squid-quic-block.nft";
        ExecStop = "${pkgs.nftables}/bin/nft delete table inet squid_quic_block";
      };
    };
  };
}
