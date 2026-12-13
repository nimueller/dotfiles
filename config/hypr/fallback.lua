-- Windows that open while no real monitor is connected end up out of sight.
-- The KVM switch has no EDID emulation, so switching away disconnects both
-- monitors and Hyprland only has its virtual FALLBACK output. A window that
-- opens then (an app's dialog when its job is done) lands on a workspace
-- Hyprland creates there, e.g. 11, which no workspace rule places. Back on
-- this computer, that workspace ends up hidden behind another monitor's
-- active one, and an app waiting for its dialog looks frozen.
--
-- So the workspaces created while only FALLBACK is there are remembered, and
-- when a real monitor is back, their windows move to the focused workspace,
-- where they can be seen.

local fallbackName = "FALLBACK"
-- Time for Hyprland to put the workspaces back on their monitors first
local settleDelay = 1000 -- ms

-- Ids of the workspaces created without a real monitor; nil while there is one
local outageWorkspaces = nil

local function countRealMonitors(except)
    local count = 0
    for _, monitor in ipairs(hl.get_monitors()) do
        local isReal = monitor.name ~= fallbackName and monitor.name ~= except
        if isReal then
            count = count + 1
        end
    end
    return count
end

local function bringBack(workspaceIds)
    local target = hl.get_active_workspace()
    if target == nil then
        return
    end
    for _, window in ipairs(hl.get_windows()) do
        local workspace = window.workspace
        if workspace ~= nil and workspaceIds[workspace.id] then
            hl.dispatch(hl.dsp.window.move({ workspace = target, window = window }))
        end
    end
end

-- The event may still list the monitor that's going away
hl.on("monitor.removed", function(removed)
    local removedName = ""
    if removed ~= nil then
        removedName = removed.name
    end
    if outageWorkspaces == nil and countRealMonitors(removedName) == 0 then
        outageWorkspaces = {}
    end
end)

hl.on("workspace.created", function(workspace)
    if outageWorkspaces == nil or workspace == nil or workspace.special then
        return
    end
    outageWorkspaces[workspace.id] = true
end)

hl.on("monitor.added", function()
    if outageWorkspaces == nil or countRealMonitors("") == 0 then
        return
    end
    local workspaceIds = outageWorkspaces
    outageWorkspaces = nil
    hl.timer(function()
        bringBack(workspaceIds)
    end, { timeout = settleDelay, type = "oneshot" })
end)
