-- Device-specific Hyprland configuration for framework
-- User: sam-framework
-- Hardware: AMD Ryzen + Radeon, 64GB RAM
-- Software: DaVinci Resolve Studio, Affinity Apps
--
-- Migrated from framework.conf (hyprlang) to the Hyprland 0.56 Lua config provider.
-- This file is required LAST, after 00-vars .. 80-autostart, so every call here
-- overrides the shared defaults.

-- ══ WORKSPACES: THE SHARED MAP ═══════════════════════════════════════════
--
-- This hardware is not in use yet. Its workspaces follow the shared map in
-- 00-vars.lua (registered by 70-windowrules.lua, keyed by 60-keybinds.lua),
-- like every device: Resolve 20, comms 11, dev layouts 31-40 and so on.
-- The old per-device workspace rules (Resolve 5, Affinity 4) were removed
-- because they overrode it; Affinity has no workspace any more and opens on
-- the first free one from 51 up.
--
-- ═════════════════════════════════════════════════════════════════════════

-- Monitor configuration
-- Framework laptop display with high DPI scaling
hl.monitor({
    output   = "eDP-1",
    mode     = "preferred",
    position = "0x0",
    scale    = 1.25,
})

-- Hot-desk monitor: ASUS VA249HG over HDMI, to the right of the laptop screen.
-- Matched by description without the serial, so any desk's VA249HG fits,
-- whichever connector it lands on. Its preferred mode is only 60 Hz, hence the
-- explicit 120. Any other monitor falls back to the catch-all in
-- 20-monitors.lua.
hl.monitor({
    output   = "desc:ASUSTek COMPUTER INC VA249HG",
    mode     = "1920x1080@120",
    position = "auto-right",
    scale    = 1,
})

-- SUPER + comma sends the focused workspace, windows and all, to the other
-- monitor and follows it there; again brings it back. Same key as
-- devtower-intel. "+1" is the next monitor and wraps round, so with only the
-- laptop screen it does nothing. Unplugging returns everything to eDP-1.
hl.bind(require("00-vars").mod .. " + comma", hl.dsp.workspace.move({ monitor = "+1" }),
    { description = "Move the focused workspace to the other monitor" })

-- AMD GPU optimisations
hl.env("WLR_DRM_NO_ATOMIC", "1") -- Helps with some AMD GPU issues

-- High-performance settings for creative work
-- Override decoration settings for creative work
hl.config({
    decoration = {
        blur = {
            size     = 4,
            passes   = 2,
            vibrancy = 0.2,
        },
    },
})

-- Framework-specific window rules
-- DaVinci Resolve: fullscreen (workspace 20, from the shared map)
hl.window_rule({
    name       = "framework-resolve-fullscreen",
    match      = { class = "^(resolve)$" },
    fullscreen = true,
})


-- Framework-specific autostart
hl.on("hyprland.start", function()
    hl.exec_cmd("brightnessctl set 60%") -- Set initial brightness to 60%
    -- hl.exec_cmd("resolve") -- Uncomment to auto-start DaVinci Resolve
end)

-- Dual keyboard layout support
-- Built-in laptop keyboard: gb (UK) - set in 30-input.lua as default
-- HyperX Alloy Origins Core PBT: us (US) - override below

hl.device({
    name      = "hp--inc-hyperx-alloy-origins-core",
    kb_layout = "us",
})
