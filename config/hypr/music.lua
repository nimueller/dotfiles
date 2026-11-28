-- What is on the music workspace (SUPER + S). A machine can have a music
-- player that uses Pear only as its backend, installed apart from these
-- dotfiles and found by its desktop entry. Without it, that's Pear itself.
local M = {}

local player = "music-player" -- its desktop entry and window class
local pearClass = "^com\\.github\\.th[-_]ch\\.youtube[-_]music$"
local musicWorkspace = "special:music silent"
-- Pear's window has to stay open to play. Nothing shows this workspace until
-- the player focuses that window, e.g. to sign in.
local backendWorkspace = "special:pear silent"

local function hasPlayer()
    local dataHome = os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")
    local entry = io.open(dataHome .. "/applications/" .. player .. ".desktop")
    if entry == nil then
        return false
    end
    entry:close()
    return true
end

if hasPlayer() then
    -- It also starts Pear
    M.command = "gtk-launch " .. player
    M.rules = {
        { match = { class = "^" .. player .. "$" }, workspace = musicWorkspace },
        { match = { class = pearClass }, workspace = backendWorkspace },
    }
else
    M.command = "pear-desktop"
    M.rules = {
        { match = { class = pearClass }, workspace = musicWorkspace },
    }
end

return M
