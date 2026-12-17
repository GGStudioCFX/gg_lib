local ready = gg.ready

-- A client counts from the moment the script started on it; two minutes is long past a normal join.
-- The player is never counted: choosing a character can take as long as it likes.
local WAIT_MS = 120000

function ready._late(waited)
    return waited >= WAIT_MS
end

local esx

-- The framework says the character is in: qbx and qb set isLoggedIn on the player's state bag, ESX
-- answers IsPlayerLoaded. Without a framework bridge (gg_lib_mode 'modules') the session is enough.
local function playerLoaded()
    local framework = type(rawget(gg, "bridge")) == "table" and gg.bridge.framework or nil

    if framework == nil then return NetworkIsPlayerActive(PlayerId()) end

    if LocalPlayer.state.isLoggedIn == true then return true end

    if framework == "es_extended" then
        if not esx then
            local ok, object = pcall(function() return exports.es_extended:getSharedObject() end)

            esx = ok and type(object) == "table" and object or nil
        end

        return esx ~= nil and esx.IsPlayerLoaded() == true
    end

    return false
end

function ready._pieces(add)
    if ready._hasSettings() then
        add("settings", function()
            local fromServer = settings.fromServer or settings.isResolved

            return fromServer() and settings.generic.isResolved()
        end, "its settings have not arrived from the server")
    end

    add("player", playerLoaded)
end
