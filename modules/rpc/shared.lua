--------------------------------------------------
-- MARK: gg.rpc (the wire both sides share)
--------------------------------------------------
-- A script's client and server calling each other, with every check on the server.
--
-- One net event per script carries everything: "gg:rpc:<resource>", on both sides.
-- An anti-cheat that allowlists events needs one entry per script, and an event dump
-- shows no call names. Every packet is
--
--   kind, from, key, name, list, token
--
--   kind   0 hello (asks for a session), 1 call, 2 emit (no answer), 3 answer
--   from   the sending script, so the answer goes back to its channel
--   key    an integer that only grows per sending script; the server refuses one it
--          has already seen (a replayed packet)
--   list   { n = count, ... }, so a nil anywhere in the values survives the trip
--   token  the player's session with the receiving script (client to server only)
--
-- An answer is: 3, from, key, ok, list (ok) or code (not ok).
--
-- The server's side (checks, sessions, budgets, abuse reports) is in server.lua and the
-- client's (calls, sessions) in client.lua. This file holds what both send and wait with.

gg.rpc = gg.rpc or {}

local rpc = gg.rpc

local RESOURCE = GetCurrentResourceName()
local SERVER   = IsDuplicityVersion()

local CHANNEL = "gg:rpc:"

local HELLO, CALL, EMIT, ANSWER = 0, 1, 2, 3

-- The caller's safety net: a call nobody answers ends as 'timeout' after this long.
-- A name nobody handles is answered 'missing' at once, so this only ends real hangs.
local TIMEOUT = GetConvarInt("gg:rpcTimeout", 60000)
if TIMEOUT <= 0 then TIMEOUT = 60000 end

-- A payload this size on a plain event trips the reliable-stream limit and drops the
-- player; a latent event paces it out instead.
local LATENT_ABOVE = 48 * 1024
local LATENT_BPS   = 512 * 1024

local SWEEP_MS = 500    -- the deadline sweep never sleeps longer than this while something waits
local MAX_LIST = 255    -- values in one packet
local MAX_NAME = 64     -- characters in a call name or a script name

local pack, unpack = table.pack, table.unpack
local huge, floor  = math.huge, math.floor
local type, pairs, tostring = type, pairs, tostring

-- How a call ends without an answer. Shared tables: they are only ever unpacked.
local ENDED = {
    timeout = { n = 2, nil, "timeout" },
    busy    = { n = 2, nil, "busy" },
    error   = { n = 2, nil, "error" },
    missing = { n = 2, nil, "missing" },
    refused = { n = 2, nil, "refused" },
    session = { n = 2, nil, "session" },
}

--------------------------------------------------
-- MARK: Helpers
--------------------------------------------------

local function traceback(err)
    return debug.traceback(tostring(err), 2)
end

local function say(colour, message, ...)
    print(("%s[gg.rpc] %s: " .. message .. "^7"):format(colour, RESOURCE, ...))
end

local function callable(fn)
    if type(fn) == "function" then return true end

    local meta = type(fn) == "table" and getmetatable(fn)

    return meta and meta.__call ~= nil or false
end

--- The count of a { n = count, ... } list that came over the network, or nil when it is not one.
local function listSize(list)
    if type(list) ~= "table" then return nil end

    local n = list.n

    if type(n) ~= "number" or n < 0 or n > MAX_LIST or n % 1 ~= 0 then return nil end

    return floor(n)
end

-- Lists cross the network under string keys. FiveM's packer sends a table whose [1] is set as a
-- plain array and drops every other key, n with them; a table with only string keys always goes
-- as a map, so the count and every nil gap arrive intact.
local SLOT = {}
for i = 1, MAX_LIST do SLOT[i] = tostring(i) end

--- A { n = count, ... } list in the form it crosses the network. Anything else goes as it is.
local function toWire(list)
    if type(list) ~= "table" then return list end

    local n = list.n or #list
    local out = { n = n }

    for i = 1, n do
        local value = list[i]

        if value ~= nil then out[SLOT[i] or tostring(i)] = value end
    end

    return out
end

--- The list a packet carried, or nil when it does not carry one.
local function fromWire(packet)
    local n = listSize(packet)

    if not n then return nil end

    local list = { n = n }

    for i = 1, n do list[i] = packet[SLOT[i]] end

    return list
end

--- Rough packed size of a value, walked only until it passes the budget.
local function weigh(value, budget, depth)
    local kind = type(value)

    if kind == "string" then return #value + 5 end
    if kind ~= "table" then return 9 end
    if depth > 16 then return budget + 1 end

    local total = 5

    for key, item in pairs(value) do
        total = total + weigh(key, budget - total, depth + 1)
        if total > budget then return total end

        total = total + weigh(item, budget - total, depth + 1)
        if total > budget then return total end
    end

    return total
end

--- Whether a value list is big enough to need a latent event. Strings count by length;
--- a table is walked only when there is one, and only until the total passes the limit.
local function heavy(list, n)
    local total, tables = 0, false

    for index = 1, n do
        local value = list[index]
        local kind = type(value)

        if kind == "string" then
            total = total + #value

            if total > LATENT_ABOVE then return true end
        elseif kind == "table" then
            tables = true
        end
    end

    if not tables then return false end

    for index = 1, n do
        local value = list[index]

        if type(value) == "table" then
            total = total + weigh(value, LATENT_ABOVE - total, 1)

            if total > LATENT_ABOVE then return true end
        end
    end

    return false
end

--- To a script's channel on the server, or from the server to one player's (or -1: all).
local function send(resource, target, big, kind, from, key, name, list, token)
    local event = CHANNEL .. resource

    list = toWire(list)

    if SERVER then
        if big then
            TriggerLatentClientEvent(event, target, LATENT_BPS, kind, from, key, name, list, token)
        else
            TriggerClientEvent(event, target, kind, from, key, name, list, token)
        end
    elseif big then
        TriggerLatentServerEvent(event, LATENT_BPS, kind, from, key, name, list, token)
    else
        TriggerServerEvent(event, kind, from, key, name, list, token)
    end
end

-- "@gg_lib/generic:snapshot" calls gg_lib; a plain name calls this script. The same
-- spelling FiveM uses for another resource's file (@gg_lib/init.lua).
local routes, routeCount = {}, 0

local function route(name)
    local hit = routes[name]

    if hit then return hit[1], hit[2] end

    local resource, rest = name:match("^@([%w_%-%.]+)/(.+)$")

    if not resource then resource, rest = RESOURCE, name end

    -- Names come from code, so this stays small; a script building names on the fly
    -- just skips the cache past 1024.
    if routeCount < 1024 then
        routes[name] = { resource, rest }
        routeCount = routeCount + 1
    end

    return resource, rest
end

--------------------------------------------------
-- MARK: Waiting for answers
--------------------------------------------------

local asks   = {}   -- key -> { name, resource, target, cb, promise, deadline, code }
local asking = 0
local warned = {}   -- names already warned about a call nobody answered

-- Keys count up from the clock at load, so an answer meant for this script's previous
-- run (before a restart) cannot match one of this run's calls.
local lastKey = GetGameTimer()

local wire = {
    timed  = 0,     -- server: handler calls with a deadline and no answer sent yet
    expire = nil,   -- server: function(now, soonest) -> soonest, for those deadlines
}

local sweeping = false
local due, dueN = {}, 0   -- scratch for the sweep, reused

local function deliver(entry, list)
    local ok, err = xpcall(entry.cb, traceback, unpack(list, 1, list.n))

    if not ok then say("^1", "the answer handler for '%s' failed\n%s", entry.name, err) end
end

-- spawn: run a callback in its own thread, so it cannot hold up the sweep.
local function settle(key, entry, list, spawn)
    asks[key] = nil
    asking = asking - 1

    if entry.promise then
        entry.promise:resolve(list)
    elseif spawn then
        CreateThread(function() deliver(entry, list) end)
    else
        deliver(entry, list)
    end
end

-- Ends every call past its deadline. Returns the next deadline, or huge.
local function expire(now)
    local soonest = huge

    for key, entry in pairs(asks) do
        local deadline = entry.deadline

        if deadline <= now then
            dueN = dueN + 1
            due[dueN] = key
        elseif deadline < soonest then
            soonest = deadline
        end
    end

    -- Settled after the walk: a callback may start new calls.
    for index = 1, dueN do
        local key = due[index]
        local entry = asks[key]

        due[index] = nil

        if entry then
            local code = entry.code or "timeout"

            if code == "timeout" and not warned[entry.name] then
                warned[entry.name] = true
                say("^3", "no answer to '%s' in %d s", entry.name, (entry.wait or TIMEOUT) // 1000)
            end

            settle(key, entry, ENDED[code] or ENDED.error, true)
        end
    end

    dueN = 0

    if wire.expire and wire.timed > 0 then soonest = wire.expire(now, soonest) end

    return soonest
end

-- One thread per script, alive only while a call waits or a handler has a deadline.
-- A SetTimeout per call cannot be cancelled, so every answered call would leave a
-- sleeping timer behind for the full timeout.
local function sweep()
    while true do
        local now = GetGameTimer()
        local ok, soonest = xpcall(expire, traceback, now)

        if not ok then
            say("^1", "deadline sweep failed\n%s", soonest)

            for index = 1, dueN do due[index] = nil end

            dueN, soonest = 0, huge
        end

        if asking <= 0 and wire.timed <= 0 then break end

        local wait = soonest - now

        if wait > SWEEP_MS then wait = SWEEP_MS elseif wait < 0 then wait = 0 end

        Wait(wait)
    end

    sweeping = false
end

local function watch()
    if sweeping then return end

    sweeping = true
    CreateThread(sweep)
end

--- Sends a call (or a hello) and waits for its answer, or hands it to cb later.
--- target: the player on the server, nil on the client. wait: ms before 'timeout'.
local function ask(kind, resource, target, name, list, cb, wait, token)
    local now = GetGameTimer()

    lastKey = lastKey + 1

    local key = lastKey
    local entry = { name = name, resource = resource, target = target, cb = cb, wait = wait, deadline = now + (wait or TIMEOUT) }

    if SERVER and not DoesPlayerExist(target) then
        if not cb then return nil, "missing" end

        -- An async call always answers later, never inside the call that asked.
        entry.code, entry.deadline = "missing", now
        asks[key] = entry
        asking = asking + 1
        watch()

        return
    end

    if not cb then entry.promise = promise.new() end

    asks[key] = entry
    asking = asking + 1

    local sent, err = pcall(send, resource, target, heavy(list, list.n), kind, RESOURCE, key, name, list, token)

    if not sent then
        say("^1", "could not send '%s': %s", name, tostring(err))

        if not cb then
            asks[key] = nil
            asking = asking - 1

            return nil, "error"
        end

        entry.code, entry.deadline = "error", now
    end

    watch()

    if cb then return end

    local result = Citizen.Await(entry.promise)

    return unpack(result, 1, result.n)
end

--- Fire and forget: the other side runs its listener and sends nothing back.
local function emit(resource, target, name, list, token)
    lastKey = lastKey + 1

    local sent, err = pcall(send, resource, target, heavy(list, list.n), EMIT, RESOURCE, lastKey, name, list, token)

    if not sent then say("^1", "could not send '%s': %s", name, tostring(err)) end

    return sent
end

--- An answer arrived. src: the answering player (server) or nil (client).
local function answered(src, from, key, ok, payload)
    local entry = asks[key]

    if not entry or entry.code then return end

    -- Only the asked player's copy of the asked script may answer.
    if entry.resource ~= from then return end
    if SERVER and src ~= entry.target then return end

    if ok == true then
        settle(key, entry, fromWire(payload) or ENDED.error)
    else
        settle(key, entry, ENDED[payload] or ENDED.error)
    end
end

--- Answers one call. resource: the asking script; target: the player (server) or nil.
local function reply(resource, target, key, ok, payload)
    local big = ok and heavy(payload, payload.n) or false
    local sent, err = pcall(send, resource, target, big, ANSWER, RESOURCE, key, ok, payload)

    if sent or not ok then return end

    say("^1", "could not send an answer to %s: %s", resource, tostring(err))
    pcall(send, resource, target, false, ANSWER, RESOURCE, key, false, "error")
end

--- Ends every waiting call that test(entry) picks with code, through the sweep.
local function endWhere(test, code)
    local any = false

    for _, entry in pairs(asks) do
        if not entry.code and test(entry) then
            entry.code, entry.deadline = code, 0
            any = true
        end
    end

    if any then watch() end
end

-- The other side's files take these as upvalues once, at load.
rpc._wire = {
    RESOURCE = RESOURCE, CHANNEL = CHANNEL, TIMEOUT = TIMEOUT, MAX_NAME = MAX_NAME,
    HELLO = HELLO, CALL = CALL, EMIT = EMIT, ANSWER = ANSWER,
    state = wire, ENDED = ENDED,
    traceback = traceback, say = say, callable = callable, listSize = listSize, fromWire = fromWire, weigh = weigh,
    route = route, ask = ask, emit = emit, answered = answered, reply = reply,
    endWhere = endWhere, watch = watch, pack = pack, unpack = unpack,
}

--- How many calls this script is waiting on (tests, the support bundle).
function rpc.waiting()
    return asking
end
