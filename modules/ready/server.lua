local ready    = gg.ready
local RESOURCE = GetCurrentResourceName()

-- The boot of a big server can take well over a minute before every script has its settings (seen on
-- the dev server 23 Nov, ~100 resources), so nothing is called missing before the server has run two
-- minutes, nor before this script has waited one (a later ensure, a framework restart).
local BOOT_MS, WAIT_MS = 120000, 60000

function ready._late(waited)
    return waited >= WAIT_MS and GetGameTimer() >= BOOT_MS
end

-- The database is needed when the manifest loads oxmysql's lib or lists oxmysql, or the script keeps
-- settings (they live in the database).
local function usesDb()
    if ready._hasSettings() then return true end

    for _, key in ipairs({ "server_script", "dependency" }) do
        for index = 0, GetNumResourceMetadata(RESOURCE, key) - 1 do
            local entry = GetResourceMetadata(RESOURCE, key, index)

            if entry == "oxmysql" or (entry and entry:find("@oxmysql/", 1, true)) then return true end
        end
    end

    return false
end

function ready._pieces(add)
    if usesDb() then
        add("oxmysql", function() return gg.db.isReady() end, function()
            if GetResourceState("oxmysql") ~= "started" then return "oxmysql is not started (ensure oxmysql)" end

            return "oxmysql has not connected to the database (check mysql_connection_string in server.cfg)"
        end)
    end

    if ready._hasSettings() then
        add("settings", function()
            return settings.store.isReady() and settings.generic.isResolved()
        end, "its saved settings have not loaded")
    end
end

-- Once, the first time the script uses the gate: a script on gg.ready says which gg_lib it needs.
local noted = false

function ready._added()
    if noted then return end
    noted = true

    local version = ready.version

    if not version.need then
        print(("^3[gg_lib] %s uses gg.ready but its fxmanifest.lua does not say which gg_lib it needs. Add: gg_lib_version '%s'^0")
            :format(RESOURCE, tostring(version.have)))
    elseif version.unreadable then
        print(("^3[gg_lib] %s: gg_lib_version '%s' in its fxmanifest.lua is not a version like 1.1.0, so it is not checked^0")
            :format(RESOURCE, tostring(version.need)))
    end
end

-- gg_lib's server asks this for the script's /ggsettings page (core/server/settings_host.lua).
exports("ggLibNeed", function()
    local version = ready.version

    return { need = version.need, have = version.have, ok = version.ok }
end)
