--------------------------------------------------
-- MARK: gg.rpc (client)
--------------------------------------------------
-- Calls to the server go out with this game's session token for the script they call.
-- The first call to a script says hello and gets the token; every later call reuses it.
-- If the server has lost the session (it answers 'session'), the game says hello again
-- once and sends the call again, so a script never stays broken for a player.

local rpc  = gg.rpc
local wire = rpc._wire

local RESOURCE, MAX_NAME = wire.RESOURCE, wire.MAX_NAME
local HELLO, CALL, EMIT, ANSWER = wire.HELLO, wire.CALL, wire.EMIT, wire.ANSWER
local traceback, say, callable = wire.traceback, wire.say, wire.callable
local listSize, fromWire, route = wire.listSize, wire.fromWire, wire.route
local ask, emitTo, answered, reply, endWhere = wire.ask, wire.emit, wire.answered, wire.reply, wire.endWhere
local pack, unpack = wire.pack, wire.unpack

local type, tostring, tonumber = type, tostring, tonumber

local HELLO_WAIT = 15000

--------------------------------------------------
-- MARK: Sessions
--------------------------------------------------

local sessions = {}   -- script -> { token } or { waiting = promise }

--- This game's token for a script, saying hello first when there is none. nil, code
--- when the script is not running or does not answer.
local function session(resource)
    local held = sessions[resource]

    if held then
        if held.token then return held.token end

        local token = Citizen.Await(held.waiting)

        if token then return token end

        return nil, "missing"
    end

    if resource ~= RESOURCE and GetResourceState(resource) ~= "started" then return nil, "missing" end

    held = { waiting = promise.new() }
    sessions[resource] = held

    local token, code = ask(HELLO, resource, nil, "", { n = 0 }, nil, HELLO_WAIT)

    if type(token) ~= "string" then
        if sessions[resource] == held then sessions[resource] = nil end

        held.waiting:resolve(false)

        return nil, code or "error"
    end

    held.token = token
    held.waiting:resolve(token)
    held.waiting = nil

    return token
end

local function forget(resource, token)
    local held = sessions[resource]

    if held and held.token == token then sessions[resource] = nil end
end

-- A name may be a table: { "name", timeout = ms }.
local function unpackName(name, fn)
    local wait = nil

    if type(name) == "table" then wait, name = tonumber(name.timeout), name[1] or name.name end

    if type(name) ~= "string" or name == "" then error(("gg.rpc.%s: the name must be a string"):format(fn), 3) end

    return name, wait
end

--------------------------------------------------
-- MARK: Calling the server
--------------------------------------------------

local function callNow(resource, name, list, wait)
    for _ = 1, 2 do
        local token, code = session(resource)

        if not token then return nil, code end

        local result = pack(ask(CALL, resource, nil, name, list, nil, wait, token))

        if not (result[1] == nil and result[2] == "session") then
            return unpack(result, 1, result.n)
        end

        forget(resource, token)
    end

    return nil, "session"
end

--- Call the server and wait: the handler's values, or nil, code. code is 'timeout',
--- 'busy', 'refused', 'missing', 'error' or 'session'. Runs in a thread.
---@param name string|{ [1]: string, timeout?: integer }  "@other_script/name" calls another script
---@return any ...
function rpc.call(name, ...)
    local wait
    name, wait = unpackName(name, "call")

    if not coroutine.isyieldable() then error("gg.rpc.call must run in a thread (CreateThread); use gg.rpc.callAsync", 2) end

    local resource, real = route(name)

    return callNow(resource, real, pack(...), wait)
end

--- Call the server; cb(...values) or cb(nil, code) runs later.
---@param name string|{ [1]: string, timeout?: integer }
---@param cb fun(...)
function rpc.callAsync(name, cb, ...)
    local wait
    name, wait = unpackName(name, "callAsync")

    if not callable(cb) then error("gg.rpc.callAsync: cb must be a function", 2) end

    local resource, real = route(name)
    local list = pack(...)

    CreateThread(function()
        local result = pack(callNow(resource, real, list, wait))
        local ok, err = xpcall(cb, traceback, unpack(result, 1, result.n))

        if not ok then say("^1", "the answer handler for '%s' failed\n%s", name, err) end
    end)
end

--- Send to the server's gg.rpc.listen(name); nothing comes back.
function rpc.emit(name, ...)
    name = unpackName(name, "emit")

    local resource, real = route(name)
    local list = pack(...)
    local held = sessions[resource]

    if held and held.token then return emitTo(resource, nil, real, list, held.token) end

    CreateThread(function()
        local token = session(resource)

        if token then emitTo(resource, nil, real, list, token) end
    end)
end

--------------------------------------------------
-- MARK: Answering the server
--------------------------------------------------

local handlers = {}   -- name -> handle

local Handle = {}
Handle.__index = Handle

local function define(name, options, fn, listen, caller)
    if fn == nil and callable(options) then fn = options end

    if type(name) ~= "string" or name == "" or #name > MAX_NAME or name:sub(1, 1) == "@" then
        error(("gg.rpc.%s: the name must be a string of 1-%d characters, not starting with @"):format(caller, MAX_NAME), 3)
    end

    if not callable(fn) then error(("gg.rpc.%s('%s'): the handler must be a function"):format(caller, name), 3) end

    if handlers[name] then say("^3", "'%s' was handled twice; the newer handler answers", name) end

    local handle = setmetatable({ name = name, _fn = fn, _listen = listen }, Handle)

    handlers[name] = handle

    return handle
end

--- Answer the server's gg.rpc.callClient(src, name, ...). The handler gets (...values).
---@return table handle  handle:remove()
function rpc.handle(name, options, handler)
    return define(name, options, handler, false, "handle")
end

--- Run on the server's gg.rpc.emitClient(target, name, ...).
---@return table handle
function rpc.listen(name, options, handler)
    return define(name, options, handler, true, "listen")
end

function Handle:remove()
    if handlers[self.name] == self then handlers[self.name] = nil end
end

local function invoke(fn, list, n)
    return pack(fn(unpack(list, 1, n)))
end

RegisterNetEvent(wire.CHANNEL .. RESOURCE)
AddEventHandler(wire.CHANNEL .. RESOURCE, function(kind, from, key, name, list)
    local src = source

    -- "" is an event raised in this game (by another script or injected code), not the server.
    if src == "" or src == nil then return end
    if type(from) ~= "string" or #from > MAX_NAME then return end

    if kind == ANSWER then return answered(nil, from, key, name, list) end

    local handle = type(name) == "string" and handlers[name] or nil

    list = fromWire(list)

    local n = listSize(list)

    if kind == CALL then
        if not handle or handle._listen then return reply(from, nil, key, false, "missing") end
        if not n then return reply(from, nil, key, false, "error") end

        local ok, values = xpcall(invoke, traceback, handle._fn, list, n)

        if ok then return reply(from, nil, key, true, values) end

        say("^1", "'%s' failed\n%s", name, values)
        reply(from, nil, key, false, "error")
    elseif kind == EMIT then
        if not handle or not handle._listen or not n then return end

        local ok, err = xpcall(handle._fn, traceback, unpack(list, 1, n))

        if not ok then say("^1", "'%s' failed\n%s", name, err) end
    end
end)

--------------------------------------------------
-- MARK: Scripts stopping
--------------------------------------------------

AddEventHandler("onClientResourceStop", function(stopped)
    if stopped == RESOURCE then return end

    sessions[stopped] = nil

    endWhere(function(entry) return entry.resource == stopped end, "missing")
end)
