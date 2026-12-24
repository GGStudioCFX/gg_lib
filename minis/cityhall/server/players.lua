functions = functions or {}

--------------------------------------------------
-- MARK: Players
--------------------------------------------------

functions.PlayerName = function(source)
    local ok, name = pcall(gg.framework.GetName, source)

    if ok and type(name) == "string" and name:find("%S") then return name end

    return GetPlayerName(source) or "Unknown"
end

functions.Identifier = function(source)
    local ok, identifier = pcall(gg.framework.GetIdentifier, source)

    return ok and type(identifier) == "string" and identifier ~= "" and identifier or nil
end

functions.Notify = function(source, message, status)
    if GetPlayerName(source) then TriggerClientEvent("gg_cityhall:client:notify", source, { msg = message, status = status or "info" }) end
end

functions.PlayerCoords = function(source)
    local ped = GetPlayerPed(source)

    return ped and ped ~= 0 and GetEntityCoords(ped) or nil
end

-- A clerk hands out jobs only to someone standing there, whatever the screen says.
local NEAR = 8.0

functions.NearClerk = function(source)
    local here = functions.PlayerCoords(source)

    for _, clerk in ipairs(here and cfg.clerks or {}) do
        if #(here - clerk.coords.xyz) <= NEAR then return clerk end
    end

    return nil
end
