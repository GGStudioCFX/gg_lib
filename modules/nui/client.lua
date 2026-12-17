gg.nui = gg.nui or {}

gg.nui.emit = function(event, data)
    SendNUIMessage({
        action  = event,
        data = data,
    })
end

local busy = false

gg.nui.isBusy = function()
    return busy
end

-- Copies text to the player's clipboard through gg_lib's page; false when there is nothing to copy.
gg.nui.clipboard = function(text)
    if GetResourceState("gg_lib") ~= "started" then return false end

    local ok, done = pcall(function() return exports.gg_lib:ggClipboard(text) end)

    return ok and done == true
end

gg.nui.toggle = function(bool, focus)
    focus = focus or {}
    SetNuiFocus(focus[1] or bool, focus[2] or bool)
    if gg.ui then gg.ui.escGuard(bool, "nui") end

    busy = bool and true or false

    local panel = rawget(gg, "panel")

    if not panel then return end

    if bool then panel.suspend() else panel.resume() end
end

RegisterNUICallback('hideUI', function(_, cb)
    gg.player.ToggleTablet(false)
    TriggerEvent(GetCurrentResourceName().."client:forcecloseui")
    gg.nui.toggle(false, false)
    cb({})
end)
