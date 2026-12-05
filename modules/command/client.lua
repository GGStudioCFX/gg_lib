-- gg.command on the client: the same call for a command only this player's game
-- runs (a menu, a camera, a test panel). Params and help work the same; access
-- doesn't, because a client command can't keep anyone out. A command with
-- `restricted` belongs on the server and is refused here.

local RESOURCE = GetCurrentResourceName()

local command = gg.command
local define, usage, suggestion, parse = command._define, command._usage, command._suggestion, command._parse

local entries = {}      -- name -> the live entry for that name
local registered = {}   -- name -> true once RegisterCommand ran (it can't be undone)

local function warn(message, ...)
    print(("^3[gg.command] %s: " .. message .. "^7"):format(RESOURCE, ...))
end

local function failed(err)
    return debug.traceback(tostring(err), 2)
end

local function tell(name, text)
    if gg.display and gg.display.notify then
        gg.display.notify({ title = "/" .. name, msg = text, status = "error", timeout = 7000 })
    else
        print(("[gg.command] /%s: %s"):format(name, text))
    end
end

local function exists(id)
    return GetPlayerFromServerId(id) ~= -1
end

local function run(name, args, raw)
    local entry = entries[name]

    if not entry then return end

    local me = GetPlayerServerId(PlayerId())
    local parsed, problem = parse(entry.params, args or {}, raw, me, exists)

    if not parsed then
        tell(name, ("%s. Type: %s"):format(problem, usage(name, entry.params)))

        return
    end

    local ok, err = xpcall(entry.handler, failed, me, parsed, raw)

    if not ok then
        print(("^1[gg.command] %s: /%s failed^7\n%s"):format(RESOURCE, name, err))
    end
end

local Handle = {}
Handle.__index = Handle

function Handle:remove()
    if self._removed then return end

    self._removed = true

    for _, entry in ipairs(self._entries) do
        if entries[entry.name] == entry then
            entries[entry.name] = nil

            if entry.suggestion then TriggerEvent("chat:removeSuggestion", "/" .. entry.name) end
        end
    end
end

function Handle:isActive()
    return not self._removed
end

function command.add(name, props, handler)
    local names, def, fn = define(name, props, handler)

    if not names then
        warn("gg.command %s", def)

        return nil
    end

    if def.restricted then
        warn("/%s has restricted set; a client command can't keep anyone out, so add it on the server", names[1])

        return nil
    end

    local handle = setmetatable({ names = names, _entries = {} }, Handle)

    for _, each in ipairs(names) do
        local entry = {
            name       = each,
            handler    = fn,
            params     = def.params,
            suggestion = def.hasProps and suggestion(each, def) or nil,
        }

        if not registered[each] then
            registered[each] = true

            RegisterCommand(each, function(_, args, raw) run(each, args, raw) end, false)
        end

        entries[each] = entry
        handle._entries[#handle._entries + 1] = entry

        if entry.suggestion then
            TriggerEvent("chat:addSuggestion", entry.suggestion.name, entry.suggestion.help, entry.suggestion.params)
        end
    end

    return handle
end

AddEventHandler("onResourceStop", function(resource)
    if resource ~= RESOURCE then return end

    for name, entry in pairs(entries) do
        entries[name] = nil

        if entry.suggestion then TriggerEvent("chat:removeSuggestion", "/" .. name) end
    end
end)
