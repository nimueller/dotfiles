local mainMod = "SUPER"
local resizeStep = 50
local menus = "~/.config/quickshell/menus/"
-- Prefer the chromium/Electron player, fall back to any
local playerctl = "playerctl -p chromium,%any "

-- Binds that also work on the lock screen, and ones that repeat while held
local locked = { locked = true }
local lockedRepeating = { locked = true, repeating = true }
-- Caps Lock / Num Lock still do their job
local lockedPassThrough = { locked = true, non_consuming = true }

local function exec(command, rules)
    return hl.dsp.exec_cmd(command, rules)
end

local function super(keys)
    return mainMod .. " + " .. keys
end

-- A bind with its description, the category and what it does (Windows:
-- Close), for the overview of the keybindings (SUPER + /,
-- quickshell/menus/keybinds.qml), which reads them with `hyprctl binds -j`.
-- Binds with the same description show as one line. In English; the German
-- texts are in quickshell/menus/translations, and tests/test_translations.py
-- checks that each one has its translation.
local function bind(description, keys, dispatcher, options)
    local described = { description = description }
    for name, value in pairs(options or {}) do
        described[name] = value
    end
    return hl.bind(keys, dispatcher, described)
end

-- Launcher in the resident quickshell daemon (quickshell/menus/Launcher.qml)
bind("Shell: Launcher", super("D"), hl.dsp.event("quickshell-launcher"))

-- Brightness
bind("Media: Brightness up", "XF86MonBrightnessUp", hl.dsp.event("quickshell-osd brightness +5"), lockedRepeating)
bind("Media: Brightness down", "XF86MonBrightnessDown", hl.dsp.event("quickshell-osd brightness -5"), lockedRepeating)

-- Media
local mediaKeys = {
    { "XF86AudioPlay", "play-pause", "Media: Play or pause" },
    { "XF86AudioPause", "pause", "Media: Pause" },
    { "XF86AudioNext", "next", "Media: Next track" },
    { "XF86AudioPrev", "previous", "Media: Previous track" },
    { "XF86AudioStop", "stop", "Media: Stop" },
}
for _, mediaKey in ipairs(mediaKeys) do
    local key, command, description = mediaKey[1], mediaKey[2], mediaKey[3]
    bind(description, key, exec(playerctl .. command), locked)
end
bind("Apps: Calculator", "XF86Calculator", exec("gnome-calculator"))

-- Case power button opens the power menu (logind must ignore the key, see
-- /etc/systemd/logind.conf.d/power-key.conf)
bind("System: Power menu", "XF86PowerOff", exec(menus .. "toggle.sh power"))

-- Volume and brightness: the quickshell daemon changes them and shows the OSD
-- (config/quickshell/menus/Osd.qml); events, so no process starts per press
bind("Media: Mute the microphone", "XF86AudioMicMute", hl.dsp.event("quickshell-osd mic-mute"), locked)
bind("Media: Mute", "XF86AudioMute", hl.dsp.event("quickshell-osd mute"), locked)
bind("Media: Volume up", "XF86AudioRaiseVolume", hl.dsp.event("quickshell-osd volume +5"), lockedRepeating)
bind("Media: Volume down", "XF86AudioLowerVolume", hl.dsp.event("quickshell-osd volume -5"), lockedRepeating)

-- Caps Lock / Num Lock state in the OSD; not in the overview, they do what
-- they always do
hl.bind("Caps_Lock", hl.dsp.event("quickshell-osd lock caps"), lockedPassThrough)
hl.bind("Num_Lock", hl.dsp.event("quickshell-osd lock num"), lockedPassThrough)

-- Workspace controls (key 0 maps to workspace 10)
for workspace = 1, 10 do
    local key = workspace % 10
    bind("Workspaces: Go to workspace 1 to 10", super(key), hl.dsp.focus({ workspace = workspace }))
    local moveHere = hl.dsp.window.move({ workspace = workspace })
    bind("Workspaces: Move the window to workspace 1 to 10", super("SHIFT + " .. key), moveHere)
end
bind("Workspaces: Next or previous one", super("mouse_down"), hl.dsp.focus({ workspace = "e+1" }))
bind("Workspaces: Next or previous one", super("mouse_up"), hl.dsp.focus({ workspace = "e-1" }))

-- Screen magnifier: zooms in around the cursor, by a quarter per wheel step;
-- a factor of 1 is off. Hyprland's own zoom, so it costs nothing while off
-- and the cursor moves the magnified part along.
local zoomStep = 1.25
local zoomMax = 10
local function zoomBy(factor)
    return function()
        local current = hl.get_config("cursor.zoom_factor")
        local zoomed = math.min(zoomMax, math.max(1, current * factor))
        hl.config({ cursor = { zoom_factor = zoomed } })
    end
end
bind("Screen: Zoom in", super("CONTROL + mouse_up"), zoomBy(zoomStep))
bind("Screen: Zoom out", super("CONTROL + mouse_down"), zoomBy(1 / zoomStep))
bind("Screen: Zoom in", super("CONTROL + equal"), zoomBy(zoomStep))
bind("Screen: Zoom out", super("CONTROL + minus"), zoomBy(1 / zoomStep))
bind("Screen: Back to normal size", super("CONTROL + 0"), function()
    hl.config({ cursor = { zoom_factor = 1 } })
end)

-- Special workspaces
bind("Workspaces: Music", super("S"), hl.dsp.workspace.toggle_special("music"))
bind("Workspaces: Chat", super("C"), hl.dsp.workspace.toggle_special("chat"))
bind("Workspaces: Passwords", super("P"), hl.dsp.workspace.toggle_special("passwords"))

-- Generic
local fullscreen = hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })
local maximized = hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })
bind("Windows: Close", "ALT + F4", hl.dsp.window.close())
bind("Windows: Close", super("SHIFT + Q"), hl.dsp.window.close())
bind("Windows: Float or tile", super("F"), hl.dsp.window.float({ action = "toggle" }))
bind("Windows: Maximize", super("M"), maximized)
bind("Windows: Fullscreen", super("SHIFT + M"), fullscreen)
bind("Windows: Fullscreen", "F11", fullscreen)

-- Window switcher of the shell (quickshell/menus/WindowSwitcher.qml): the
-- windows of all workspaces, the most recently used first; it goes to the
-- chosen one when ALT is let go (a release bind that lets the key through)
local switcherDescription = "Windows: Switch between them, the last used first"
bind(switcherDescription, "ALT + Tab", hl.dsp.event("quickshell-switcher next"))
bind(switcherDescription, "ALT + SHIFT + Tab", hl.dsp.event("quickshell-switcher previous"))
local releasedThrough = { release = true, transparent = true, non_consuming = true }
hl.bind("ALT + ALT_L", hl.dsp.event("quickshell-switcher commit"), releasedThrough)

-- Window groups: tabs in one tile (group settings in general.lua). New
-- windows join the focused group; SUPER + H/L switch tabs (focus moves
-- through a group's tabs first, movefocus_cycles_groupfirst).
bind("Window groups: Make or undo a group", super("G"), hl.dsp.group.toggle())
bind("Window groups: Take the window out", super("SHIFT + G"), hl.dsp.window.move({ out_of_group = true }))

-- Move/resize windows with keyboard and mouse
local focusDescription = "Windows: Focus the one left, right, below or above"
bind(focusDescription, super("H"), hl.dsp.focus({ direction = "left" }))
bind(focusDescription, super("L"), hl.dsp.focus({ direction = "right" }))
bind(focusDescription, super("J"), hl.dsp.focus({ direction = "down" }))
bind(focusDescription, super("K"), hl.dsp.focus({ direction = "up" }))
local function resizeBy(x, y)
    return hl.dsp.window.resize({ x = x, y = y, relative = true })
end
bind("Windows: Resize", super("up"), resizeBy(0, -resizeStep))
bind("Windows: Resize", super("down"), resizeBy(0, resizeStep))
bind("Windows: Resize", super("left"), resizeBy(-resizeStep, 0))
bind("Windows: Resize", super("right"), resizeBy(resizeStep, 0))
bind("Windows: Move with the mouse", super("mouse:272"), hl.dsp.window.drag(), { mouse = true })
bind("Windows: Resize with the mouse", super("mouse:273"), hl.dsp.window.resize(), { mouse = true })

-- Utilities
-- Screenshot editor (config/quickshell/menus/screenshot.py): select, draw,
-- scale, copy or save, or record a video; while a recording runs,
-- SUPER + SHIFT + S stops it
bind("Screenshots: An area, or stop the recording", super("SHIFT + S"), exec(menus .. "screenshot.py"))
bind("Screenshots: A window", super("CONTROL + SHIFT + S"), exec(menus .. "screenshot.py window"))
bind("Screenshots: The whole screen", "Print", exec(menus .. "screenshot.py screen"))
bind("Apps: Colour picker", super("SHIFT + C"), exec("hyprpicker -a"))
-- pkgs/scripts/lock-screen.sh
bind("System: Lock the screen", super("Escape"), exec("lock-screen"))
bind("Shell: Details of the window", super("I"), exec(menus .. "toggle.sh window"))
-- Sound menu (quickshell/menus/audio.qml), and the full mixer
bind("Shell: Sound menu", super("A"), exec(menus .. "toggle.sh audio"))
bind("Apps: Volume mixer", super("SHIFT + A"), exec("pavucontrol", { float = true }))
-- This overview of the keybindings (quickshell/menus/keybinds.qml)
bind("Shell: Keyboard shortcuts", super("slash"), exec(menus .. "toggle.sh keybinds"))

-- German letters on a US layout, at their German key positions. The letters
-- sit on F13-F16 of the keymap (keymap.xkb); Hyprland sends those keys to the
-- focused window, which also works in XWayland apps (wtype didn't).
local germanLetters = {
    { "semicolon", "odiaeresis", "Typing: ö Ö" },
    { "bracketleft", "udiaeresis", "Typing: ü Ü" },
    { "apostrophe", "adiaeresis", "Typing: ä Ä" },
    { "minus", "ssharp", "Typing: ß ẞ" },
}
for _, letter in ipairs(germanLetters) do
    local key, keysym, description = letter[1], letter[2], letter[3]
    bind(description, super(key), hl.dsp.send_shortcut({ mods = "", key = keysym }))
    bind(description, super("SHIFT + " .. key), hl.dsp.send_shortcut({ mods = "SHIFT", key = keysym }))
end

-- Clipboard history (quickshell/menus/Clipboard.qml)
bind("Shell: Clipboard history", super("V"), hl.dsp.event("quickshell-clipboard"))
-- Workspaces with their windows (quickshell/menus/overview.qml)
-- SUPER + Tab too, like the task view on Windows
local overview = hl.dsp.event("quickshell-overview")
bind("Shell: Workspace overview", super("W"), overview)
bind("Shell: Workspace overview", super("Tab"), overview)

-- Program shortcuts
bind("Apps: Terminal", super("T"), exec("kitty"))
bind("Apps: Files, floating", super("E"), exec("nautilus", { float = true }))
bind("Apps: Files", super("SHIFT + E"), exec("nautilus"))
bind("Apps: Browser", super("B"), exec("flatpak run com.brave.Browser"))
