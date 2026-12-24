-- Mini scripts, client side (core/shared/minis.lua). Nothing of one is read until the owner has it on. Turned off
-- again, the script clears what it made itself (its settings change), and the next join loads nothing.

local tried = {}

local function start(folder, def)
    if tried[def.id] then return end

    tried[def.id] = true

    if GGMinis.isTaken(def.id) then return end

    local ok, err = GGMinis.run(def, "client")

    if not ok then print(("^1[gg_lib] The mini script %s did not load: %s^0"):format(folder, tostring(err))) end
end

CreateThread(function()
    Wait(0)

    for _, folder in ipairs(GGMinis.FOLDERS) do
        local def = GGMinis.define(folder)

        if def then
            local key = GGMinis.key(def.id)

            AddStateBagChangeHandler(key, "global", function(_, _, value)
                if value == true then CreateThread(function() start(folder, def) end) end
            end)

            if GlobalState[key] == true then start(folder, def) end
        end
    end
end)
