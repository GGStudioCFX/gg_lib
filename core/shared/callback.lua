-- gg.callback: ask the other side for an answer, client to server or server to client.
-- It runs in gg_lib's own resource
-- (fxmanifest shared_scripts) and in every script through init.lua, so each script has
-- its own copy: its asks, handlers and counters live in that script and die with it.
--
--   client  gg.callback.await(name, ...)                 -> the handler's values, or nil, code
--           gg.callback.request(name, cb, ...)
--   server  gg.callback.awaitClient(src, name, ...)      -> the handler's values, or nil, code
--           gg.callback.requestClient(src, name, cb, ...)
--           gg.callback.await(name, src, ...) and request(name, src, cb, ...)   (old shape, kept)
--   both    local handle = gg.callback.register(name, handler, { busy = true, rate = ms, timeout = ms })
--           handle:remove()
--
-- code is 'timeout' | 'busy' | 'error' | 'missing'.
--
-- On the wire an ask is "__ggcb:a:<name>" (asking resource, key, args) and only scripts
-- that registered the name hear it. The answer is "__ggcb:r:<asking resource>" with
-- (key, true, values) or (key, false, code). Args and values travel as one
-- { n = count, ... } table, so a nil anywhere in the list survives the trip.

GGCallback = {}

local RESOURCE = GetCurrentResourceName()

-- Busy is on by default for a script's own names: one call per player in flight stops double clicks
-- and spam on money paths. gg_lib's own names (settings, waypoints, Studio reads) are asked by every
-- script on a player at the same moment at boot, so in gg_lib itself it is off unless asked for.
local function wantsBusy(opts)
    if opts.busy ~= nil then return opts.busy ~= false end

    return RESOURCE ~= "gg_lib"
end
local SERVER   = IsDuplicityVersion()

local ASK   = "__ggcb:a:"
local REPLY = "__ggcb:r:"

-- The asker's safety net: an ask nobody answers ends as 'timeout' after this long.
local TIMEOUT = GetConvarInt("gg:callbackTimeout", 300000)
if TIMEOUT <= 0 then TIMEOUT = 300000 end

-- A payload this size on a plain event trips the reliable-stream limit and the
-- player is dropped for it; a latent event paces it out instead.
local LATENT_ABOVE = 48 * 1024
local LATENT_BPS   = 512 * 1024

local SWEEP_MS   = 500    -- the deadline sweep never sleeps longer than this while something waits
local MAX_VALUES = 1000   -- a value list longer than this did not come from gg.callback
local MAX_NAME   = 64     -- nor did an asking resource name longer than this

local pack, unpack = table.pack, table.unpack
local huge, floor = math.huge, math.floor

-- How an ask ends without an answer. Shared tables: they are only ever unpacked.
local ENDED = {
    timeout = { n = 2, nil, "timeout" },
    busy    = { n = 2, nil, "busy" },
    error   = { n = 2, nil, "error" },
    missing = { n = 2, nil, "missing" },
}

local NO_OPTIONS = {}

-- MARK: Helpers

local function traceback(err)
    return debug.traceback(tostring(err), 2)
end

local function say(colour, message, ...)
    print(("%s[gg.callback] %s: " .. message .. "^7"):format(colour, RESOURCE, ...))
end

local function callable(fn)
    if type(fn) == "function" then return true end

    local meta = type(fn) == "table" and getmetatable(fn)

    return meta and meta.__call ~= nil or false
end

-- The count of a { n = count, ... } list that came over the network, or nil when it is not one.
local function listSize(list)
    if type(list) ~= "table" then return nil end

    local n = list.n

    if type(n) ~= "number" or n < 0 or n > MAX_VALUES or n % 1 ~= 0 then return nil end

    return floor(n)
end

-- Lists cross the network under string keys. FiveM's packer sends a table whose [1] is set as a
-- plain array and drops every other key, n with them; a table with only string keys always goes
-- as a map, so the count and every nil gap arrive intact.
local SLOT = setmetatable({}, { __index = function(slots, i)
    local key = tostring(i)
    slots[i] = key
    return key
end })

-- A { n = count, ... } list in the form it crosses the network. Anything else goes as it is.
local function toWire(list)
    if type(list) ~= "table" then return list end

    local n = list.n or #list
    local out = { n = n }

    for i = 1, n do
        local value = list[i]

        if value ~= nil then out[SLOT[i]] = value end
    end

    return out
end

-- The list a packet carried, or nil when it does not carry one.
local function fromWire(packet)
    local n = listSize(packet)

    if not n then return nil end

    local list = { n = n }

    for i = 1, n do list[i] = packet[SLOT[i]] end

    return list
end

-- Rough packed size of a table, walked only until it passes the budget.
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

-- Strings count by length. A table is walked only when there is one, and only
-- until the total passes the limit, so a small answer costs a few comparisons.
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

-- To the server, or from the server to one player.
local function send(event, target, big, a, b, list)
    list = toWire(list)

    if SERVER then
        if big then
            TriggerLatentClientEvent(event, target, LATENT_BPS, a, b, list)
        else
            TriggerClientEvent(event, target, a, b, list)
        end
    elseif big then
        TriggerLatentServerEvent(event, LATENT_BPS, a, b, list)
    else
        TriggerServerEvent(event, a, b, list)
    end
end

-- MARK: State

local asks    = {}   -- key -> { name, target, cb, promise, deadline, code }
local asking  = 0
local warned  = {}   -- names already warned about an ask nobody answered

-- Keys count up from the clock at load, so an answer meant for this script's
-- previous run (before a restart) cannot match one of this run's asks.
local lastKey = GetGameTimer()

local Handle = {}
Handle.__index = Handle

local handlers  = {}         -- name -> the live handle answering it
local live, slot = {}, {}    -- every live handle; handle -> its index in live
local calls     = {}         -- every call a handler here is working on
local answering = 0
local timed     = 0          -- calls with a deadline and no answer sent yet

local sweeping = false
local due, dueN = {}, 0      -- scratch for the sweep, reused

-- MARK: Answering side

-- The call needs no more answer. False when it already had one.
local function close(call)
    if call.done then return false end

    call.done = true

    if call.deadline then timed = timed - 1 end

    return true
end

local function answer(call, ok, payload)
    if not close(call) then return end

    local event = REPLY .. call.to
    local sent, err = pcall(send, event, call.src, ok and heavy(payload, payload.n), call.key, ok, payload)

    if sent or not ok then return end

    say("^1", "could not send the answer to '%s': %s", call.name, tostring(err))
    pcall(send, event, call.src, false, call.key, false, "error")
end

local function refuse(to, src, key, code)
    pcall(send, REPLY .. to, src, false, key, false, code)
end

-- MARK: Asking side

local function deliver(name, cb, list)
    local ok, err = xpcall(cb, traceback, unpack(list, 1, list.n))

    if not ok then say("^1", "the answer handler for '%s' failed\n%s", name, err) end
end

-- spawn: run a request's callback in its own thread, so it cannot hold up the sweep.
local function settle(key, entry, list, spawn)
    asks[key] = nil
    asking = asking - 1

    if entry.promise then
        entry.promise:resolve(list)
    elseif spawn then
        CreateThread(function() deliver(entry.name, entry.cb, list) end)
    else
        deliver(entry.name, entry.cb, list)
    end
end

-- Ends every ask and call past its deadline. Returns the next deadline, or huge.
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

    -- Settled after the walk: an answer may start new asks.
    for index = 1, dueN do
        local key = due[index]
        local entry = asks[key]

        due[index] = nil

        if entry then
            local code = entry.code or "timeout"

            if code == "timeout" and not warned[entry.name] then
                warned[entry.name] = true
                say("^3", "no answer to '%s' in %d s. Is it registered on the other side?", entry.name, TIMEOUT // 1000)
            end

            settle(key, entry, ENDED[code], true)
        end
    end

    dueN = 0

    if timed > 0 then
        for call in pairs(calls) do
            local deadline = call.deadline

            if deadline and not call.done then
                if deadline <= now then
                    dueN = dueN + 1
                    due[dueN] = call
                elseif deadline < soonest then
                    soonest = deadline
                end
            end
        end

        for index = 1, dueN do
            local call = due[index]

            due[index] = nil
            answer(call, false, "timeout")
        end

        dueN = 0
    end

    return soonest
end

-- One thread per script, alive only while an ask waits or a call has a deadline.
-- A SetTimeout per ask cannot be cancelled, so every answered ask would leave a
-- sleeping timer behind for the full timeout (5 minutes by default).
local function sweep()
    while true do
        local now = GetGameTimer()
        local ok, soonest = xpcall(expire, traceback, now)

        if not ok then
            say("^1", "deadline sweep failed\n%s", soonest)

            for index = 1, dueN do due[index] = nil end

            dueN, soonest = 0, huge
        end

        if asking <= 0 and timed <= 0 then break end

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

local function ask(name, target, cb, args)
    local now = GetGameTimer()

    lastKey = lastKey + 1

    local key = lastKey
    local entry = { name = name, target = target, cb = cb, deadline = now + TIMEOUT }

    if SERVER and not DoesPlayerExist(target) then
        if not cb then return nil, "missing" end

        -- A request always answers later, never inside the call that asked.
        entry.code, entry.deadline = "missing", now
        asks[key] = entry
        asking = asking + 1
        watch()

        return
    end

    if not cb then entry.promise = promise.new() end

    asks[key] = entry
    asking = asking + 1

    local sent, err = pcall(send, ASK .. name, target, heavy(args, args.n), RESOURCE, key, args)

    if not sent then
        say("^1", "could not ask '%s': %s", name, tostring(err))

        if not cb then
            asks[key] = nil
            asking = asking - 1

            return nil, "error"
        end

        entry.code, entry.deadline = "error", now
    end

    watch()

    if cb then return end

    local list = Citizen.Await(entry.promise)

    return unpack(list, 1, list.n)
end

RegisterNetEvent(REPLY .. RESOURCE)
AddEventHandler(REPLY .. RESOURCE, function(key, ok, payload)
    local from = source

    -- "" is an event raised on this machine, not an answer from the other side.
    if from == "" or from == nil then return end

    local entry = asks[key]

    if not entry or entry.code then return end

    -- Only the player who was asked may answer.
    if SERVER and tonumber(from) ~= entry.target then return end

    if ok == true then
        settle(key, entry, fromWire(payload) or ENDED.error)
    else
        settle(key, entry, ENDED[payload] or ENDED.error)
    end
end)

-- MARK: Handlers

local function invoke(fn, src, args)
    if SERVER then return pack(fn(src, unpack(args, 1, args.n))) end

    return pack(fn(unpack(args, 1, args.n)))
end

local function run(handle, src, to, key, args)
    local now = GetGameTimer()
    local busy = handle._busy

    if busy and busy[src] then return refuse(to, src, key, "busy") end

    local rate = handle._rate

    if rate then
        local last = handle._last[src]

        if last and now - last < rate then return refuse(to, src, key, "busy") end

        handle._last[src] = now
    end

    local call = { name = handle.name, src = src, to = to, key = key, done = false, co = coroutine.running() }

    calls[call] = true
    answering = answering + 1
    handle._calls[call] = true

    if busy then busy[src] = call end

    if handle._timeout then
        call.deadline = now + handle._timeout
        timed = timed + 1
        watch()
    end

    local ok, values = xpcall(invoke, traceback, handle._fn, src, args)

    -- The handler may have waited: by now the call can be answered (timeout,
    -- removed handle), the player gone, or the script stopping.
    if calls[call] then
        calls[call] = nil
        answering = answering - 1
    end

    handle._calls[call] = nil

    if busy and busy[src] == call then busy[src] = nil end

    if ok then return answer(call, true, values) end

    say("^1", "'%s' failed\n%s", handle.name, values)
    answer(call, false, "error")
end

-- Stops routing new asks to the handle. Calls it is working on keep going.
local function detach(handle)
    if handle._removed then return end

    handle._removed = true

    if handlers[handle.name] == handle then handlers[handle.name] = nil end
    if handle._event then RemoveEventHandler(handle._event) end

    local index = slot[handle]

    if index then
        local last = live[#live]

        live[index] = last
        slot[last] = index
        live[#live] = nil
        slot[handle] = nil
    end
end

-- Takes the handler away. Asks still in its hands are answered 'missing' now,
-- except the one a handler removing itself is answering. Safe to call twice.
function Handle:remove()
    detach(self)

    local running = coroutine.running()

    for call in pairs(self._calls) do
        if call.co ~= running then answer(call, false, "missing") end
    end
end

function GGCallback.register(name, handler, opts)
    if type(name) ~= "string" or name == "" then
        error(("gg.callback.register wants a callback name, got %s"):format(tostring(name)), 2)
    end

    if not callable(handler) then error(("gg.callback.register('%s') wants a function"):format(name), 2) end

    if opts ~= nil and type(opts) ~= "table" then
        error(("gg.callback.register('%s'): options must be a table"):format(name), 2)
    end

    opts = opts or NO_OPTIONS

    local rate, timeout = tonumber(opts.rate), tonumber(opts.timeout)

    rate = rate and rate > 0 and rate or nil
    timeout = timeout and timeout > 0 and timeout or nil

    -- Registering a name again in the same script replaces the old handler.
    local old = handlers[name]

    if old then detach(old) end

    local handle = setmetatable({
        name     = name,
        _fn      = handler,
        _busy    = wantsBusy(opts) and {} or nil,      -- src -> the call in progress
        _rate    = rate,
        _last    = rate and {} or nil,                 -- src -> when its last call started
        _timeout = timeout,
        _calls   = {},
        _removed = false,
    }, Handle)

    local event = ASK .. name

    RegisterNetEvent(event)

    handle._event = AddEventHandler(event, function(to, key, args)
        local src = source   -- read before anything can wait

        if src == "" or src == nil then return end

        if SERVER then
            src = tonumber(src)

            if not src then return end
        end

        if type(to) ~= "string" or to == "" or #to > MAX_NAME or type(key) ~= "number" then return end

        args = fromWire(args)

        if not args then return end

        run(handle, src, to, key, args)
    end)

    handlers[name] = handle
    live[#live + 1] = handle
    slot[handle] = #live

    return handle
end

-- MARK: Asking

local function needName(name, fn)
    if type(name) ~= "string" or name == "" then
        error(("gg.callback.%s wants a callback name, got %s"):format(fn, tostring(name)), 3)
    end
end

local function needCallback(cb, fn, name)
    if not callable(cb) then
        error(("gg.callback.%s('%s') wants a function to hand the answer to; use await to wait for it instead"):format(fn, name), 3)
    end
end

local function needThread(fn, name)
    if not coroutine.isyieldable() then
        error(("gg.callback.%s('%s') waits for the answer, so it must run in a thread (CreateThread, an event or a command); use request outside one"):format(fn, name), 3)
    end
end

if SERVER then
    local function needPlayer(src, fn, name)
        local id = tonumber(src)

        if not id then
            error(("gg.callback.%s('%s') wants a player server id, got %s"):format(fn, tostring(name), tostring(src)), 3)
        end

        return id
    end

    function GGCallback.awaitClient(src, name, ...)
        local id = needPlayer(src, "awaitClient", name)

        needName(name, "awaitClient")
        needThread("awaitClient", name)

        return ask(name, id, nil, pack(...))
    end

    function GGCallback.requestClient(src, name, cb, ...)
        local id = needPlayer(src, "requestClient", name)

        needName(name, "requestClient")
        needCallback(cb, "requestClient", name)
        ask(name, id, cb, pack(...))
    end

    -- The old server shape, (name, src, ...), still works.
    function GGCallback.await(name, src, ...)
        needName(name, "await")

        local id = needPlayer(src, "await", name)

        needThread("await", name)

        return ask(name, id, nil, pack(...))
    end

    function GGCallback.request(name, src, cb, ...)
        needName(name, "request")

        local id = needPlayer(src, "request", name)

        needCallback(cb, "request", name)
        ask(name, id, cb, pack(...))
    end

    -- Nobody is left to answer or to be answered.
    AddEventHandler("playerDropped", function()
        local src = tonumber(source)

        if not src then return end

        for index = 1, #live do
            local handle = live[index]

            if handle._busy then handle._busy[src] = nil end
            if handle._last then handle._last[src] = nil end
        end

        for call in pairs(calls) do
            if call.src == src then close(call) end
        end

        local gone = {}

        for key, entry in pairs(asks) do
            if entry.target == src and not entry.code then gone[#gone + 1] = key end
        end

        for index = 1, #gone do
            local key = gone[index]
            local entry = asks[key]

            if entry then settle(key, entry, ENDED.missing, true) end
        end
    end)
else
    function GGCallback.await(name, ...)
        needName(name, "await")
        needThread("await", name)

        return ask(name, nil, nil, pack(...))
    end

    function GGCallback.request(name, cb, ...)
        needName(name, "request")
        needCallback(cb, "request", name)
        ask(name, nil, cb, pack(...))
    end

    local function serverOnly(fn)
        return function()
            error(("gg.callback.%s asks a player's client from the server; on the client use await or request"):format(fn), 2)
        end
    end

    GGCallback.awaitClient   = serverOnly("awaitClient")
    GGCallback.requestClient = serverOnly("requestClient")
end

-- Asks waiting for an answer, calls a handler here is working on, names registered.
function GGCallback.count()
    return asking, answering, #live
end

-- MARK: Script stop

AddEventHandler(SERVER and "onResourceStop" or "onClientResourceStop", function(stopped)
    if stopped ~= RESOURCE then return end

    -- Whoever asks us gets 'missing' now rather than a wait for the timeout.
    for call in pairs(calls) do answer(call, false, "missing") end

    for index = #live, 1, -1 do detach(live[index]) end

    calls, answering, timed = {}, 0, 0

    -- Our own waits die with the script: nothing is resumed, and the sweep finds
    -- nothing left and ends.
    asks, asking = {}, 0
end)

return GGCallback
