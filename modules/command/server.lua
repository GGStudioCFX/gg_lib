-- gg.command on the server. See shared.lua for the call.
--
-- restricted = "group.admin" or a list of ace principals: the command is
-- registered as restricted and gg_lib adds "add_ace <principal> command.<name>
-- allow" for each (taken back when the script stops). FiveM itself refuses
-- everyone else. restricted = true: gg_lib's own admins (the Admins page, its
-- ace roles and txAdmin) through gg_lib's ggIsAdmin export; anyone else is told
-- they can't use it. The console can run every command.
--
-- Chat suggestions go to the players already on and to each one who joins,
-- only for the commands they may use, and are taken back when the script stops.

local RESOURCE = GetCurrentResourceName()

local command = gg.command
local define, usage, suggestion, parse = command._define, command._usage, command._suggestion, command._parse

local entries = {}      -- name -> the live entry for that name
local registered = {}   -- name -> true once RegisterCommand ran (it can't be undone)
local aces = {}         -- name -> list of principals we granted command.<name>

local outbox, flushing = {}, false   -- suggestions waiting for the next tick

local function warn(message, ...)
    print(("^3[gg.command] %s: " .. message .. "^7"):format(RESOURCE, ...))
end

local function failed(err)
    return debug.traceback(tostring(err), 2)
end

-- The script's client shows gg_lib notifications when it loads gg_lib's display
-- module (every script does, unless it picks its modules and leaves display out).
local notifies = (function()
    if GetResourceMetadata(RESOURCE, "gg_lib_mode", 0) ~= "modules" then return true end

    for i = 0, GetNumResourceMetadata(RESOURCE, "gg_lib") - 1 do
        if GetResourceMetadata(RESOURCE, "gg_lib", i) == "display" then return true end
    end

    return false
end)()

local function tell(source, name, text)
    if source == 0 then
        print(("[gg.command] /%s: %s"):format(name, text))
    elseif notifies then
        TriggerClientEvent(RESOURCE .. ":client:notify", source, { title = "/" .. name, msg = text, status = "error", timeout = 7000 })
    else
        TriggerClientEvent("chat:addMessage", source, { args = { "/" .. name, text } })
    end
end

local function exists(id)
    if DoesPlayerExist then return DoesPlayerExist(id) == true end

    return GetPlayerName(id) ~= nil
end

local function isAdmin(source)
    if GetResourceState("gg_lib") ~= "started" then return false end

    local ok, admin = pcall(function() return exports.gg_lib:ggIsAdmin(source) end)

    return ok and admin == true
end

local function allowed(player, entry)
    if entry.admin then return isAdmin(player) end
    if entry.principals then return IsPlayerAceAllowed(player, "command." .. entry.name) end

    return true
end

-- MARK: Suggestions

local function sendTo(player, list)
    local mine = {}

    for _, entry in ipairs(list) do
        if entries[entry.name] == entry and entry.suggestion and allowed(player, entry) then
            mine[#mine + 1] = entry.suggestion
        end
    end

    if #mine > 0 then TriggerClientEvent("chat:addSuggestions", player, mine) end
end

local function liveList()
    local list = {}

    for _, entry in pairs(entries) do list[#list + 1] = entry end

    return list
end

-- New commands of this tick go out together, once, to everyone on.
local function flush()
    if flushing then return end

    flushing = true

    CreateThread(function()
        Wait(0)

        local list = outbox

        outbox, flushing = {}, false

        for _, player in ipairs(GetPlayers()) do sendTo(tonumber(player), list) end
    end)
end

AddEventHandler("playerJoining", function()
    local player = tonumber(source)

    if player then sendTo(player, liveList()) end
end)

-- The chat resource restarting forgets every suggestion.
AddEventHandler("onResourceStart", function(resource)
    if resource ~= "chat" then return end

    CreateThread(function()
        Wait(1000)

        local list = liveList()

        for _, player in ipairs(GetPlayers()) do sendTo(tonumber(player), list) end
    end)
end)

-- MARK: Access

local function principalsOf(restricted)
    if type(restricted) == "string" then return { restricted } end
    if type(restricted) == "table" then return restricted end

    return nil
end

local function grant(name, principals)
    local ace = "command." .. name
    local mine = aces[name] or {}

    aces[name] = mine

    for _, principal in ipairs(principals) do
        -- It goes into a console line, so only plain principal names.
        if type(principal) ~= "string" or not principal:match("^[%w%._:%-]+$") then
            warn("/%s: '%s' is not an ace principal", name, tostring(principal))
        elseif not IsPrincipalAceAllowed(principal, ace) then
            ExecuteCommand(("add_ace %s %s allow"):format(principal, ace))
            mine[#mine + 1] = principal
        end
    end
end

local function revoke(name)
    local mine = aces[name]

    if not mine then return end

    for _, principal in ipairs(mine) do
        ExecuteCommand(("remove_ace %s command.%s allow"):format(principal, name))
    end

    aces[name] = nil
end

-- MARK: Running

local function run(name, source, args, raw)
    local entry = entries[name]

    if not entry then return end

    source = tonumber(source) or 0

    if entry.admin and source ~= 0 and not isAdmin(source) then
        tell(source, name, ("You can't use /%s."):format(name))

        return
    end

    local parsed, problem = parse(entry.params, args or {}, raw, source ~= 0 and source or nil, exists)

    if not parsed then
        tell(source, name, ("%s. Type: %s"):format(problem, usage(name, entry.params)))

        return
    end

    local ok, err = xpcall(entry.handler, failed, source, parsed, raw)

    if not ok then
        print(("^1[gg.command] %s: /%s failed^7\n%s"):format(RESOURCE, name, err))
    end
end

-- MARK: Handle

local Handle = {}
Handle.__index = Handle

function Handle:remove()
    if self._removed then return end

    self._removed = true

    for _, entry in ipairs(self._entries) do
        if entries[entry.name] == entry then
            entries[entry.name] = nil
            revoke(entry.name)

            if entry.suggestion then TriggerClientEvent("chat:removeSuggestion", -1, "/" .. entry.name) end
        end
    end
end

function Handle:isActive()
    return not self._removed
end

-- MARK: Add

function command.add(name, props, handler)
    local names, def, fn = define(name, props, handler)

    if not names then
        warn("gg.command %s", def)

        return nil
    end

    local principals = principalsOf(def.restricted)
    local admin = def.restricted == true
    local handle = setmetatable({ names = names, _entries = {} }, Handle)

    for _, each in ipairs(names) do
        local entry = {
            name       = each,
            handler    = fn,
            params     = def.params,
            admin      = admin,
            principals = principals,
            suggestion = def.hasProps and suggestion(each, def) or nil,
        }

        local old = entries[each]

        if old then
            entries[each] = nil
            revoke(each)
        end

        if not registered[each] then
            registered[each] = principals and "restricted" or "open"

            RegisterCommand(each, function(source, args, raw) run(each, source, args, raw) end, principals ~= nil)
        elseif (registered[each] == "restricted") ~= (principals ~= nil) then
            warn("/%s was first added %s; FiveM keeps that, so this one is too", each,
                registered[each] == "restricted" and "with an ace group" or "without an ace group")
        end

        if principals then grant(each, principals) end

        entries[each] = entry
        handle._entries[#handle._entries + 1] = entry

        if entry.suggestion then
            outbox[#outbox + 1] = entry
            flush()
        end
    end

    return handle
end

AddEventHandler("onResourceStop", function(resource)
    if resource ~= RESOURCE then return end

    for name, entry in pairs(entries) do
        entries[name] = nil
        revoke(name)

        if entry.suggestion then TriggerClientEvent("chat:removeSuggestion", -1, "/" .. name) end
    end
end)
