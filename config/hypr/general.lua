local colors = require("colors")

-- Any monitor: preferred mode, placed and scaled automatically. The real
-- layout of a machine goes into local.lua (see local.example.lua).
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

hl.config({
    -- Fix blurry XWayland applications for fractional scaling on main monitor
    xwayland = {
        force_zero_scaling = true,
    },

    general = {
        border_size = 0,
        gaps_in = 0,
        gaps_out = 0,
        col = {
            active_border = colors.lavender,
            inactive_border = colors.overlay0,
        },
    },

    decoration = {
        rounding = 0,
        active_opacity = 1.0,
        inactive_opacity = 1.0,
        fullscreen_opacity = 1.0,
        dim_modal = false, -- the app behind a file chooser stays as it is
    },

    animations = {
        enabled = true,
    },

    input = {
        kb_layout = "us",
        -- US with Compose on Right Alt, plus ä ö ü ß on F13-F16 for the SUPER binds
        kb_file = os.getenv("HOME") .. "/.config/hypr/keymap.xkb",
        numlock_by_default = true,
        follow_mouse = 1,
        touchpad = {
            natural_scroll = true, -- content follows the fingers, like on a phone
        },
    },

    cursor = {
        no_hardware_cursors = true,
    },

    dwindle = {
        preserve_split = true,
    },

    -- Window groups (tabs, SUPER + G): new windows on the workspace join the
    -- focused group, SUPER + H/L go through its tabs before leaving it
    binds = {
        movefocus_cycles_groupfirst = true,
    },
    group = {
        col = {
            border_active = colors.lavender,
            border_inactive = colors.overlay0,
        },
        -- The tabs in the look of the shell's bar: like its workspaces
        -- (quickshell/menus/Workspaces.qml) on surface0 in its bold coding
        -- font with dimmed text, but the active tab only tinted with the
        -- accent like a chip (BarChip.qml), its text in the accent: filled,
        -- it was too loud across half the screen. Hyprland draws no
        -- background of its own behind the tabs and can't tint, so they
        -- fill the strip without gaps (the wallpaper would show) and the
        -- tint is mixed in advance (colors.lua).
        groupbar = {
            font_family = "CaskaydiaCove Nerd Font",
            font_size = 12,
            font_weight_active = "bold",
            height = 26,
            gradients = true,
            indicator_height = 0,
            rounding = 0,
            gradient_rounding = 0,
            gaps_in = 0,
            gaps_out = 0,
            keep_upper_gap = false,
            text_color = colors.lavender,
            text_color_inactive = colors.overlay2,
            col = {
                active = colors.lavenderOnSurface0,
                inactive = colors.surface0,
            },
        },
    },

    misc = {
        enable_swallow = true,
        allow_session_lock_restore = true,
        -- No splash text or logo where no wallpaper covers the background
        disable_splash_rendering = true,
        disable_hyprland_logo = true,
    },
})

hl.curve("myBezier", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.05 } } })

hl.animation({ leaf = "windows", enabled = true, speed = 7, bezier = "myBezier" })
hl.animation({
    leaf = "windowsOut",
    enabled = true,
    speed = 7,
    bezier = "default",
    style = "popin 80%",
})
hl.animation({ leaf = "border", enabled = true, speed = 10, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 8, bezier = "default" })
hl.animation({ leaf = "fade", enabled = true, speed = 7, bezier = "default" })
-- No fade between the tabs of a window group: switching hides the old tab at
-- once and fades the new one in (Hyprland's Group.cpp, the window's layout
-- alpha), so the wallpaper flashed through. fadeSwitch otherwise fades
-- between active_opacity and inactive_opacity, which are both 1 here.
hl.animation({ leaf = "fadeSwitch", enabled = false })
hl.animation({ leaf = "workspaces", enabled = true, speed = 6, bezier = "default" })

hl.env("XCURSOR_SIZE", "24")
hl.env("XDG_SESSION_TYPE", "wayland")

hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")
