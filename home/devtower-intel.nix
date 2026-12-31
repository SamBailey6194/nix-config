{ config, lib, pkgs, osConfig ? { }, ... }:

let
  link = config.lib.file.mkOutOfStoreSymlink;

  # The NTFS drive shared with Windows: DavinciProj (hardware-configuration.nix,
  # docs/DAVINCI-SHARED-DRIVE.md) until the WD becomes the VeraCrypt data
  # volume, then /mnt/data (data-pair.nix, docs/SHARED-DATA-DRIVES.md), which
  # keeps the DavinciProj tree at its root.
  davinci =
    if (import ../hosts/devtower-intel/disks.nix).dataPair.data.partUuid != null
    then "/mnt/data" else "/mnt/davinci";

  hasResolve = import ./modules/resolve-package.nix { inherit lib osConfig; } != null;
in
{
  # Files finished meetings into syntek-business-docs (only where
  # software.meetingNotes is on: the dev stage and up).
  imports = [ ./modules/meeting-notes-filing.nix ];

  # Keep Cargo artifacts outside any repository Nix might copy as a flake.
  home.sessionVariables.CARGO_TARGET_DIR = "${config.xdg.cacheHome}/cargo-target";
  programs.zsh.envExtra = ''
    export CARGO_TARGET_DIR="${config.xdg.cacheHome}/cargo-target"
  '';

  # Replace the future AMD tower's monitor/app rules entirely on this PC.
  wayland.windowManager.hyprland.extraLuaFiles."90-device" = {
    content = lib.mkForce ../config/hypr/devices/devtower-intel.lua;
    autoLoad = true;
  };
  wayland.windowManager.hyprland.extraLuaFiles."96-dashboard" = lib.mkIf
    (osConfig.services.localLlm.enable or false) {
      content = ../config/hypr/devices/devtower-intel-dashboard.lua;
      autoLoad = true;
    };

  # WhisperFlow's hold-to-talk key: the Q6 Max's circle key (F13, evdev 183)
  # instead of its default AltGr, which types accents on the UK layout. The app
  # rewrites this file from its settings window, so it is only seeded when
  # missing; the app fills in every other default.
  home.activation.seedWhisperFlowTrigger = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    whisperflowConfig="${config.xdg.configHome}/whisper-flow/config.json"
    if [ ! -e "$whisperflowConfig" ]; then
      run mkdir -p "$(dirname "$whisperflowConfig")"
      run install -m 0644 ${pkgs.writeText "whisper-flow-config.json" (builtins.toJSON {
        trigger_keys = [ "key:ev:183" ];
        language = "en"; # else guessed per recording, wrongly on short or faint ones
      })} "$whisperflowConfig"
    fi
  '';

  # The 40-workspace map above needs its own cheat sheet; SUPER + / reads
  # this path.
  home.file.".config/hypr/KEYBINDS.md".source =
    lib.mkForce ../config/hypr/KEYBINDS-devtower-intel.md;

  # Zen is for streaming only on this PC (workspace 12), so links open in
  # Brave instead. home/modules/browsers.nix and home/stages/desktop.nix both
  # set Zen for these types and the lists merge, so each one is forced here.
  xdg.mimeApps.defaultApplications = lib.genAttrs [
    "text/html"
    "x-scheme-handler/http"
    "x-scheme-handler/https"
    "x-scheme-handler/about"
    "x-scheme-handler/unknown"
    "application/x-extension-htm"
    "application/x-extension-html"
    "application/x-extension-shtml"
    "application/xhtml+xml"
    "application/x-extension-xhtml"
    "application/x-extension-xht"
  ] (_: lib.mkForce "brave-browser.desktop");
  home.sessionVariables.BROWSER = lib.mkForce "brave";

  # Desktop: lock after 10 minutes idle, but never dim, blank or sleep. The
  # lock is only hyprlock over the running session, so agents, shell scripts,
  # builds, llama-swap and every other running task carry on while it is
  # locked. Nothing on this host suspends on idle: this replaces the shared
  # dim/lock/DPMS listeners with a single lock listener, and logind's
  # IdleAction is "ignore" (hosts/devtower-intel/default.nix). Suspend stays
  # manual only (SUPER+CTRL+S, lock-and-suspend). SUPER+CTRL+L still locks at
  # once, and before_sleep_cmd still locks ahead of a manual suspend.
  services.hypridle.settings.listener = lib.mkForce [
    {
      timeout = 600; # 10 minutes
      on-timeout = "loginctl lock-session";
    }
  ];

  # Zed's remote server, for laptop-intel's Zed remote projects over the
  # wg-laptop tunnel (home/modules/editor.nix, ssh_connections). Zed looks for
  # ~/.zed_server/<remoteServerExecutableName> and its version must match the
  # laptop's Zed exactly; both machines take zed-editor from the same
  # flake.lock, so keep them rebuilt from the same commit. On a mismatch Zed
  # falls back to downloading zed.dev's static build into ~/.zed_server.
  home.file.".zed_server/${pkgs.zed-editor.remoteServerExecutableName}".source =
    lib.getExe' pkgs.zed-editor.remote_server pkgs.zed-editor.remoteServerExecutableName;

  # The drive root in the home folder.
  home.file."DavinciProj".source = link davinci;

  # home/devtower.nix's resolve/dvr aliases carry AMD Rusticl and DRI_PRIME
  # variables for the future AMD tower; this PC is NVIDIA (CUDA). Resolve still
  # needs XWayland, and the session sets QT_QPA_PLATFORM=wayland.
  programs.zsh.shellAliases = lib.mkIf hasResolve {
    resolve = lib.mkForce "QT_QPA_PLATFORM=xcb davinci-resolve-studio";
    dvr = lib.mkForce "QT_QPA_PLATFORM=xcb davinci-resolve-studio";
  };
}
