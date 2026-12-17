{ lib, ... }:

# AeroSpace: tiling on top of the macOS desktop, with the Hyprland binds and
# workspace numbers (config/hypr/60-keybinds.lua, 00-vars.lua) where the Mac has
# an equivalent. Key list: docs/MACOS.md
let
  # Stands in for SUPER. Not Cmd (Cmd+Q/W/C are macOS shortcuts), and not Option
  # alone (Option+3 types # on a UK Mac keyboard).
  mod = "ctrl-alt";

  # Number key -> workspace: 1-9,0 for 1-10, with Shift for 11-20.
  perWorkspace = f: lib.mergeAttrsList (map
    (n:
      let key = toString (lib.mod n 10); in
      f key (toString n) // f "shift-${key}" (toString (n + 10)))
    (lib.range 1 10));

  directions = { h = "left"; j = "down"; k = "up"; l = "right"; }
    // lib.genAttrs [ "left" "down" "up" "right" ] lib.id;

  onWorkspace = workspace: bundleIds: {
    "if" = lib.concatMapStringsSep " || " (id: "test %{app-bundle-id} = ${id}") bundleIds;
    run = "move-node-to-workspace ${toString workspace}";
  };
in
{
  services.aerospace = {
    enable = true;
    settings = {
      config-version = 2;

      gaps = {
        inner = { horizontal = 10; vertical = 10; };
        outer = { left = 10; right = 10; top = 10; bottom = 10; };
      };

      # Same workspace numbers as the NixOS machines; 16 and 17 are Mac-only.
      on-window-detected = [
        (onWorkspace 4 [ "com.microsoft.Outlook" ])
        (onWorkspace 5 [ "com.microsoft.Word" ])
        (onWorkspace 6 [ "com.microsoft.Powerpoint" ])
        (onWorkspace 7 [ "com.microsoft.Excel" ])
        (onWorkspace 11 [ "com.microsoft.teams2" ])
        (onWorkspace 12 [ "app.zen-browser.zen" ])
        # Unverified: its Homebrew cask lists files under both names
        (onWorkspace 13 [ "net.librewolf.librewolf" "io.gitlab.librewolf-community.librewolf" ])
        (onWorkspace 14 [ "org.mozilla.firefoxdeveloperedition" ])
        (onWorkspace 15 [ "com.brave.Browser" ])
        (onWorkspace 16 [ "com.apple.Safari" ])
        (onWorkspace 17 [ "com.apple.dt.Xcode" ])
        # The simulator keeps a device's proportions, so tiling only distorts it
        {
          "if" = "test %{app-bundle-id} = com.apple.iphonesimulator";
          run = "layout floating";
        }
      ];

      mode.main.binding = {
        "${mod}-enter" = "exec-and-forget open -na kitty";
        "${mod}-z" = "exec-and-forget open -a Zed";
        "${mod}-f" = "exec-and-forget open ~";
        "${mod}-w" = "exec-and-forget open -a Zen";
        "${mod}-shift-w" = "exec-and-forget open -a 'Brave Browser'";
        "${mod}-e" = "exec-and-forget open -a 'Microsoft Outlook'";
        "${mod}-t" = "exec-and-forget open -a 'Microsoft Teams'";

        "${mod}-q" = "close";
        "${mod}-v" = "layout floating tiling";
        "${mod}-f11" = "fullscreen";
        # The key is named differently on US and UK (ISO) keyboards
        "${mod}-backtick" = "layout tiles horizontal vertical";
        "${mod}-sectionSign" = "layout tiles horizontal vertical";
        "${mod}-minus" = "resize smart -50";
        "${mod}-equal" = "resize smart +50";

        "${mod}-period" = "mode move-window";
      }
      // lib.concatMapAttrs
        (key: direction: {
          "${mod}-${key}" = "focus ${direction}";
          "${mod}-shift-${key}" = "move ${direction}";
        })
        directions
      // perWorkspace (key: workspace: { "${mod}-${key}" = "workspace ${workspace}"; });

      # As in Hyprland: mod + period, then the number (with Shift for 11-20)
      mode.move-window.binding = { esc = "mode main"; }
        // perWorkspace (key: workspace: {
          ${key} = [ "move-node-to-workspace ${workspace}" "mode main" ];
        });
    };
  };

  # Both are AeroSpace's own recommendations for macOS Spaces / Mission Control
  system.defaults.dock = {
    mru-spaces = false;
    expose-group-apps = true;
  };
}
