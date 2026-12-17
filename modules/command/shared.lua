-- gg.command: chat commands with typed params, help and access:
--
--   gg.command("givecash", {
--       help = "Give a player cash",
--       params = {
--           { name = "target", type = "playerId", help = "Player id, or me" },
--           { name = "amount", type = "number" },
--           { name = "note", type = "longString", optional = true },
--       },
--       restricted = "group.admin",       -- an ace group or a list; true = gg_lib admins
--   }, function(source, args, raw) end)  -- args.target, args.amount, args.note
--
-- The params are read and checked before the handler runs. A missing or bad one
-- tells the player what is wrong and how to type it, and the handler is not
-- called. The server side is in server.lua, a client one in client.lua; this
-- file holds what both use.

local command = gg.command or {}

gg.command = command

setmetatable(command, {
    __call = function(_, name, props, handler)
        return command.add(name, props, handler)
    end,
})

local TYPES = {
    number     = "a number",
    playerId   = "a player id, or me",
    string     = "a word",
    longString = "text",
}

-- Where each word of the typed line starts. A "quoted phrase" is one word.
local function starts(raw)
    local out, pos, len = {}, 1, #raw

    while pos <= len do
        local at = raw:find("%S", pos)

        if not at then break end

        out[#out + 1] = at

        if raw:sub(at, at) == '"' then
            local close = raw:find('"', at + 1, true)

            pos = (close or len) + 1
        else
            pos = (raw:find("%s", at)) or (len + 1)
        end
    end

    return out
end

-- Checks the name(s), props and handler of a command. Returns a list of names,
-- a props copy and the handler, or nil and what is wrong.
function command._define(name, props, handler)
    if type(props) == "function" and handler == nil then props, handler = nil, props end

    local names = type(name) == "table" and name or { name }

    if #names == 0 then return nil, "needs a name" end

    for _, each in ipairs(names) do
        if type(each) ~= "string" or not each:match("^[%w_%-%.:]+$") then
            return nil, ("'%s' is not a command name (letters, digits, _ - . : only)"):format(tostring(each))
        end
    end

    if type(handler) ~= "function" then return nil, ("/%s needs a handler function"):format(names[1]) end

    if props ~= nil and props ~= false and type(props) ~= "table" then
        return nil, ("/%s: the second argument is a props table"):format(names[1])
    end

    local copy = { help = props and props.help or nil, restricted = props and props.restricted or nil, params = {} }

    for i, param in ipairs(props and props.params or {}) do
        if type(param) ~= "table" or type(param.name) ~= "string" or param.name == "" then
            return nil, ("/%s: param %d needs a name"):format(names[1], i)
        end

        if param.type ~= nil and not TYPES[param.type] then
            return nil, ("/%s: param '%s' has an unknown type '%s'"):format(names[1], param.name, tostring(param.type))
        end

        copy.params[i] = { name = param.name, type = param.type, help = param.help, optional = param.optional == true }
    end

    copy.hasProps = props ~= nil and props ~= false

    local list = {}

    for i, each in ipairs(names) do list[i] = each end

    return list, copy, handler
end

-- What the player types, e.g. "/givecash <target> <amount> [note]".
function command._usage(name, params)
    local parts = { "/" .. name }

    for _, param in ipairs(params) do
        parts[#parts + 1] = param.optional and ("[" .. param.name .. "]") or ("<" .. param.name .. ">")
    end

    return table.concat(parts, " ")
end

-- The chat suggestion: { name = "/x", help, params = { { name, help } } }.
function command._suggestion(name, props)
    local hints = {}

    for i, param in ipairs(props.params) do
        local kind = param.type and TYPES[param.type]
        local help = param.help

        if help and kind then
            help = ("%s (%s)"):format(help, kind)
        elseif kind then
            help = kind
        end

        hints[i] = { name = param.name, help = help or "" }
    end

    return { name = "/" .. name, help = props.help or "", params = hints }
end

-- args: the words FiveM split off the line. me: the caller's own id for "me".
-- exists(id): whether a player id is online. Returns the args by param name
-- (words past the params keep their place), or nil and what is wrong.
function command._parse(params, args, raw, me, exists)
    local out = {}
    local count = #params

    for i = count + 1, #args do out[i] = args[i] end

    for i = 1, count do
        local param = params[i]
        local word = args[i]
        local kind = param.type
        local value

        if word == nil or word == "" then
            if not param.optional then return nil, ("%s is missing"):format(param.name) end
        elseif kind == "number" then
            value = tonumber(word)

            if not value then return nil, ("%s must be a number, not '%s'"):format(param.name, word) end
        elseif kind == "playerId" then
            value = word == "me" and me or tonumber(word)

            if not value or not exists(value) then
                return nil, ("%s: no player with id '%s' is online"):format(param.name, word)
            end
        elseif kind == "longString" and i == count then
            local at = starts(raw or "")[i + 1]

            value = at and (raw:sub(at):gsub("%s+$", "")) or word
        else
            value = word
        end

        out[param.name] = value
    end

    return out
end
