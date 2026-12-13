-- Hyprland Lua config entry point. Modules live next to this file.
local function configDir()
    local source = debug and debug.getinfo(1, "S").source or ""
    local dir = source:match("^@(.*/)")
    if dir then
        return dir
    end
    local configHome = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
    return configHome .. "/hypr/"
end

local dir = configDir()
package.path = dir .. "?.lua;" .. package.path

require("general")
require("autostart")
require("keybinds")
require("windowrules")
require("workspacerules")
require("xwayland")
require("fallback")

-- This machine's own settings (monitors, drivers, private autostarts), kept
-- out of git; see local.example.lua. Loaded last, so it can override.
local localConfig = io.open(dir .. "local.lua")
if localConfig then
    localConfig:close()
    require("local")
end

-- Laptop and touch mode, detected or forced in local.lua (modes.lua)
require("modes").apply()
