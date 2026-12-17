--------------------------------------------------
-- MARK: gg.rpc (server)
--------------------------------------------------
-- Everything a player's game sends is checked here, cheapest check first, before any
-- script code runs:
--
--   1. budget   one token bucket per player across every call of this script, so a flood
--               spread over many names stops too (gg:rpcBurst, gg:rpcPerSecond)
--   2. shape    kind, sending script, key and value list are what gg.rpc sends
--   3. session  the token this player's copy of the script got at hello, and a key not
--               seen before (a replayed packet is refused)
--   4. name     a name nobody handles is answered 'missing' at once
--   5. size     the values fit the handler's byte cap (size, default gg:rpcSize)
--   6. args     the values match the handler's declared types, ranges and choices
--   7. busy     one call per player per name at a time, and rate: ms between calls
--   8. guard    ace, job, distance or the script's own check
--
-- Refusals 1-6 and 8 are strikes. A player with gg:rpcAbuse strikes inside a minute is
-- reported once: a console line with their name and license, every gg.rpc.onAbuse
-- listener, and the server event "gg:rpc:abuse" (one place for an anti-cheat to listen
-- across every GG script). Nobody is kicked by gg_lib.
--
-- Honest limit: code injected into a player's game can call anything that game can call.
-- The session stops blind event triggers and replayed packets; the checks above are
-- what make a call worthless to a cheater.

local rpc  = gg.rpc
local wire = rpc._wire

local RESOURCE, MAX_NAME = wire.RESOURCE, wire.MAX_NAME
local HELLO, CALL, EMIT, ANSWER = wire.HELLO, wire.CALL, wire.EMIT, wire.ANSWER
local state, ENDED = wire.state, wire.ENDED
local traceback, say, callable = wire.traceback, wire.say, wire.callable
local listSize, fromWire, weigh, route = wire.listSize, wire.fromWire, wire.weigh, wire.route
local ask, emitTo, answered, reply = wire.ask, wire.emit, wire.answered, wire.reply
local endWhere, watch = wire.endWhere, wire.watch
local pack, unpack = wire.pack, wire.unpack

local type, pairs, tostring, tonumber = type, pairs, tostring, tonumber
local huge, mathType, toInteger = math.huge, math.type, math.tointeger

local function convar(name, default)
    local value = GetConvarInt(name, default)

    return value > 0 and value or default
end

local BURST        = convar("gg:rpcBurst", 40)          -- calls a player may make at once
local PER_SECOND   = convar("gg:rpcPerSecond", 20)      -- and how fast the budget refills
local SIZE         = convar("gg:rpcSize", 32 * 1024)    -- default bytes one call may carry
local ABUSE_AT     = convar("gg:rpcAbuse", 10)          -- strikes in ABUSE_WINDOW that report
local ABUSE_WINDOW = 60000
local REPLAY       = 256                                -- keys remembered behind the newest

-- Refusals that a working game never causes. busy and rate are not here: a double
-- click is not cheating.
local STRIKES = {
    flood = true, malformed = true, session = true, replay = true, hello = true,
    missing = true, size = true, args = true, guard = true,
}

local BUSY_DEFAULT = RESOURCE ~= "gg_lib"

--------------------------------------------------
-- MARK: State
--------------------------------------------------

local handlers = {}   -- name -> handle
local players  = {}   -- src -> player record
local known    = {}   -- script names seen started, so a packet's "from" is checked once
local calls    = {}   -- handler calls with a deadline and no answer yet
local watchers = {}   -- onAbuse handles
local refusals = {}   -- reason -> count, this script

local Handle = {}
Handle.__index = Handle

local Watcher = {}
Watcher.__index = Watcher

local function playerOf(src, now)
    local record = players[src]

    if record then return record end

    record = {
        tokens   = BURST, at = now,
        sessions = {},       -- from script -> { token, high, seen, seenN }
        busy     = {},       -- handle -> the call it runs for this player
        last     = {},       -- handle -> when this player last got past its rate
        strikes  = 0, since = now, reported = false,
    }

    players[src] = record

    return record
end

--------------------------------------------------
-- MARK: Args
--------------------------------------------------

local TYPES = {
    any = true, boolean = true, number = true, integer = true, string = true, table = true,
    vector2 = true, vector3 = true, vector4 = true,
}

local function set(list)
    local out = {}

    for _, value in pairs(list) do out[value] = true end

    return out
end

local function compileArg(spec, index, name)
    local rule

    if type(spec) == "string" then
        rule = { type = spec }
    elseif type(spec) == "table" then
        rule = {
            type = spec[1] or spec.type, optional = spec.optional == true,
            min = spec.min, max = spec.max, enum = type(spec.enum) == "table" and set(spec.enum) or nil,
        }
    else
        error(("gg.rpc.handle('%s'): args[%d] must be a type name or a table"):format(name, index), 5)
    end

    if type(rule.type) == "string" and rule.type:sub(-1) == "?" then
        rule.type, rule.optional = rule.type:sub(1, -2), true
    end

    if not TYPES[rule.type] then
        error(("gg.rpc.handle('%s'): args[%d] has an unknown type '%s'"):format(name, index, tostring(rule.type)), 5)
    end

    -- "any" means any value, a missing one too: it marks a slot that is not checked.
    -- A slot that must be there names its type.
    if rule.type == "any" then rule.optional = true end

    return rule
end

local function compileArgs(specs, name)
    if specs == nil then return nil end

    if type(specs) ~= "table" then
        error(("gg.rpc.handle('%s'): args must be a list"):format(name), 4)
    end

    local rules = {}

    for index = 1, #specs do rules[index] = compileArg(specs[index], index, name) end

    return rules
end

local function entries(value, most)
    local count = 0

    for _ in pairs(value) do
        count = count + 1
        if count > most then return count end
    end

    return count
end

-- Whether one value fits its rule. Numbers must be finite: NaN and infinity pass every
-- comparison the wrong way, which is how money gets duplicated.
local function fits(rule, value)
    if value == nil then return rule.optional == true end

    local want, kind = rule.type, type(value)

    if want == "number" or want == "integer" then
        if kind ~= "number" or value ~= value or value == huge or value == -huge then return false end
        if want == "integer" and value % 1 ~= 0 then return false end
        if rule.min and value < rule.min then return false end
        if rule.max and value > rule.max then return false end
    elseif want == "string" then
        if kind ~= "string" then return false end
        if rule.min and #value < rule.min then return false end
        if rule.max and #value > rule.max then return false end
    elseif want == "table" then
        if kind ~= "table" then return false end
        if rule.max and entries(value, rule.max) > rule.max then return false end
    elseif want ~= "any" and kind ~= want then
        return false
    end

    if rule.enum and not rule.enum[value] then return false end

    return true
end

local function argsFit(rules, list, n)
    local count = #rules

    for index = 1, count do
        local value = list[index]

        if not fits(rules[index], value) then return false end

        -- 3.0 from a float stays a whole number the handler can index with.
        if rules[index].type == "integer" and mathType(value) == "float" then list[index] = toInteger(value) end
    end

    -- Nothing past the declared values, except trailing nils.
    for index = count + 1, n do
        if list[index] ~= nil then return false end
    end

    return true
end

--------------------------------------------------
-- MARK: Guards
--------------------------------------------------

local function compileGuard(guard, name)
    if guard == nil then return nil end
    if callable(guard) then return guard end

    if type(guard) ~= "table" then
        error(("gg.rpc.handle('%s'): guard must be a function or a table"):format(name), 4)
    end

    local ace, near, radius = guard.ace, guard.near, tonumber(guard.radius) or 10.0
    local jobs = guard.job

    if type(jobs) == "string" then jobs = { [jobs] = true } elseif type(jobs) == "table" then jobs = set(jobs) end

    return function(src)
        if ace and not IsPlayerAceAllowed(src, ace) then return false end

        if jobs then
            local framework = gg.framework
            local ok, info = pcall(framework and framework.GetPlayerJobInfo or error, src)

            if not ok or type(info) ~= "table" or not jobs[info.name] then return false end
        end

        if near then
            local at = near

            if callable(near) then at = near(src) end
            if not at then return false end

            local ped = GetPlayerPed(src)
            if not ped or ped == 0 then return false end

            local here = GetEntityCoords(ped)
            local dx, dy, dz = here.x - at.x, here.y - at.y, here.z - (at.z or here.z)

            if dx * dx + dy * dy + dz * dz > radius * radius then return false end
        end

        return true
    end
end

--------------------------------------------------
-- MARK: Strikes
--------------------------------------------------

local function report(src, name, reason, count)
    local who = GetPlayerName(src) or "?"
    local license = GetPlayerIdentifierByType and GetPlayerIdentifierByType(src, "license") or nil

    say("^3", "player %d (%s, %s) had %d calls refused in %d s; the last was '%s' (%s)",
        src, who, license or "no license", count, ABUSE_WINDOW // 1000, name, reason)

    local info = { src = src, resource = RESOURCE, name = name, reason = reason, count = count, window = ABUSE_WINDOW }

    for watcher in pairs(watchers) do
        local ok, err = xpcall(watcher._fn, traceback, src, info)

        if not ok then say("^1", "an onAbuse listener failed\n%s", err) end
    end

    TriggerEvent("gg:rpc:abuse", info)
end

local function strike(src, record, name, reason, now)
    refusals[reason] = (refusals[reason] or 0) + 1

    local handle = handlers[name]

    if handle then
        local refused = handle._stats.refused
        refused[reason] = (refused[reason] or 0) + 1
    end

    if not STRIKES[reason] or not record then return end

    if now - record.since > ABUSE_WINDOW then
        record.since, record.strikes, record.reported = now, 0, false
    end

    record.strikes = record.strikes + 1

    if record.strikes >= ABUSE_AT and not record.reported then
        record.reported = true
        report(src, name, reason, record.strikes)
    end
end

--------------------------------------------------
-- MARK: Sessions
--------------------------------------------------

local function newToken()
    return ("%08x%08x"):format(math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
end

-- nil when the packet may pass, else the refusal reason.
local function admit(record, from, key, token)
    local session = record.sessions[from]

    if not session or session.token ~= token then return "session" end

    local high = session.high

    if key <= high - REPLAY or session.seen[key] then return "replay" end

    session.seen[key] = true
    session.seenN = session.seenN + 1

    if key > high then
        session.high = key

        -- Forget keys too old to matter, a batch at a time.
        if session.seenN > REPLAY * 2 then
            local floor, seen, left = key - REPLAY, session.seen, 0

            for old in pairs(seen) do
                if old <= floor then seen[old] = nil else left = left + 1 end
            end

            session.seenN = left
        end
    end

    return nil
end

--------------------------------------------------
-- MARK: Running handlers
--------------------------------------------------

local function finish(call, ok, payload)
    if call.done then return end

    call.done = true

    if call.deadline then
        call.deadline = nil
        calls[call] = nil
        state.timed = state.timed - 1
    end

    reply(call.from, call.src, call.key, ok, payload)
end

-- Ends handler calls past their deadline with 'timeout' (the handler keeps running,
-- its late answer is dropped). Called by the shared sweep.
state.expire = function(now, soonest)
    for call in pairs(calls) do
        local deadline = call.deadline

        if deadline then
            if deadline <= now then
                finish(call, false, "timeout")
            elseif deadline < soonest then
                soonest = deadline
            end
        end
    end

    return soonest
end

local function invoke(fn, src, list, n)
    return pack(fn(src, unpack(list, 1, n)))
end

local function run(handle, src, record, from, key, list, n, answers, now)
    local stats = handle._stats
    stats.calls = stats.calls + 1

    local call = { src = src, from = from, key = key, done = not answers }

    if handle._busy then record.busy[handle] = call end

    if answers and handle._timeout then
        call.deadline = now + handle._timeout
        calls[call] = true
        state.timed = state.timed + 1
        watch()
    end

    local ok, values = xpcall(invoke, traceback, handle._fn, src, list, n)

    local took = GetGameTimer() - now
    stats.ms = stats.ms + took
    if took > stats.slowest then stats.slowest = took end

    if record.busy[handle] == call then record.busy[handle] = nil end

    if ok then return finish(call, true, values) end

    stats.errors = stats.errors + 1
    say("^1", "'%s' failed\n%s", handle.name, values)
    finish(call, false, "error")
end

--------------------------------------------------
-- MARK: The channel
--------------------------------------------------

local function knownScript(from)
    if known[from] then return true end
    if type(from) ~= "string" or #from == 0 or #from > MAX_NAME then return false end

    local status = GetResourceState(from)

    if status ~= "started" and status ~= "starting" then return false end

    known[from] = true

    return true
end

local function hello(src, record, from, key, now)
    local had = record.sessions[from] ~= nil

    -- A second hello replaces the first (a game that lost its token heals), and counts
    -- as a strike: a working game says hello once per script start.
    if had then strike(src, record, "", "hello", now) end

    local token = newToken()

    record.sessions[from] = { token = token, high = key, seen = {}, seenN = 0 }

    reply(from, src, key, true, { n = 1, token })
end

RegisterNetEvent(wire.CHANNEL .. RESOURCE)
AddEventHandler(wire.CHANNEL .. RESOURCE, function(kind, from, key, name, list, token)
    local src = tonumber(source)

    -- "" is an event raised on this server, not a packet from a player.
    if not src or src <= 0 then return end

    local now = GetGameTimer()
    local record = players[src]

    if not record then
        if not DoesPlayerExist(src) then return end

        record = playerOf(src, now)
    end

    -- 1. budget
    local tokens = record.tokens + (now - record.at) * PER_SECOND / 1000

    if tokens > BURST then tokens = BURST end

    record.at = now

    if tokens < 1 then
        record.tokens = tokens
        strike(src, record, type(name) == "string" and name or "", "flood", now)

        -- A burst from a working game gets a quick 'busy'; a flood that has been
        -- reported gets nothing back.
        if kind == CALL and not record.reported and knownScript(from) and mathType(key) == "integer" then
            reply(from, src, key, false, "busy")
        end

        return
    end

    record.tokens = tokens - 1

    -- 2. shape
    if not knownScript(from) or mathType(key) ~= "integer" then
        return strike(src, record, "", "malformed", now)
    end

    if kind == ANSWER then return answered(src, from, key, name, list) end
    if kind == HELLO then return hello(src, record, from, key, now) end

    local answers = kind == CALL

    if not answers and kind ~= EMIT then return strike(src, record, "", "malformed", now) end

    if type(name) ~= "string" or #name > MAX_NAME then
        strike(src, record, "", "malformed", now)
        if answers then reply(from, src, key, false, "refused") end
        return
    end

    -- 3. session
    local bad = admit(record, from, key, token)

    if bad then
        strike(src, record, name, bad, now)
        if answers then reply(from, src, key, false, "session") end
        return
    end

    -- 4. name
    local handle = handlers[name]

    if not handle or handle._listen == answers then
        strike(src, record, name, "missing", now)
        if answers then reply(from, src, key, false, "missing") end
        return
    end

    list = fromWire(list)

    local n = listSize(list)

    if not n then
        strike(src, record, name, "malformed", now)
        if answers then reply(from, src, key, false, "refused") end
        return
    end

    -- 5. size, 6. args
    local refusal = nil

    if weigh(list, handle._size, 1) > handle._size then
        refusal = "size"
    elseif handle._args and not argsFit(handle._args, list, n) then
        refusal = "args"
    end

    if refusal then
        strike(src, record, name, refusal, now)
        if answers then reply(from, src, key, false, "refused") end
        return
    end

    -- 7. busy and rate (not strikes)
    if handle._busy and record.busy[handle] then
        strike(src, record, name, "busy", now)
        if answers then reply(from, src, key, false, "busy") end
        return
    end

    local rate = handle._rate

    if rate then
        local last = record.last[handle]

        if last and now - last < rate then
            strike(src, record, name, "rate", now)
            if answers then reply(from, src, key, false, "busy") end
            return
        end

        record.last[handle] = now
    end

    -- 8. guard (may wait: a framework lookup)
    local guard = handle._guard

    if guard then
        local ok, allowed = xpcall(guard, traceback, src, unpack(list, 1, n))

        if not ok then say("^1", "the guard of '%s' failed\n%s", name, allowed) end

        if not ok or not allowed then
            strike(src, record, name, "guard", now)
            if answers then reply(from, src, key, false, "refused") end
            return
        end
    end

    run(handle, src, record, from, key, list, n, answers, GetGameTimer())
end)

--------------------------------------------------
-- MARK: Handles
--------------------------------------------------

local function needName(name, fn)
    if type(name) ~= "string" or name == "" or #name > MAX_NAME or name:sub(1, 1) == "@" then
        error(("gg.rpc.%s: the name must be a string of 1-%d characters, not starting with @"):format(fn, MAX_NAME), 4)
    end
end

local function define(name, options, fn, listen, caller)
    if fn == nil and callable(options) then options, fn = nil, options end

    needName(name, caller)

    if not callable(fn) then error(("gg.rpc.%s('%s'): the handler must be a function"):format(caller, name), 3) end
    if options ~= nil and type(options) ~= "table" then error(("gg.rpc.%s('%s'): options must be a table"):format(caller, name), 3) end

    options = options or {}

    local handle = setmetatable({
        name     = name,
        _fn      = fn,
        _listen  = listen,
        _args    = compileArgs(options.args, name),
        _guard   = compileGuard(options.guard, name),
        _rate    = tonumber(options.rate),
        _busy    = not listen and (options.busy == nil and BUSY_DEFAULT or options.busy ~= false),
        _timeout = tonumber(options.timeout),
        _size    = tonumber(options.size) or SIZE,
        _stats   = { calls = 0, errors = 0, ms = 0, slowest = 0, refused = {} },
    }, Handle)

    if handlers[name] then say("^3", "'%s' was handled twice; the newer handler answers", name) end

    handlers[name] = handle

    return handle
end

--- Answer a call from a player's game. The handler gets (src, ...values) and returns the answer.
---@param name string
---@param options? { args?: table, guard?: function|table, rate?: integer, busy?: boolean, timeout?: integer, size?: integer }
---@param handler fun(src: integer, ...): ...
---@return table handle  handle:remove()
function rpc.handle(name, options, handler)
    return define(name, options, handler, false, "handle")
end

--- Run on an emit from a player's game; nothing is sent back. Same checks as handle.
---@param name string
---@param options? { args?: table, guard?: function|table, rate?: integer, size?: integer }
---@param handler fun(src: integer, ...)
---@return table handle
function rpc.listen(name, options, handler)
    return define(name, options, handler, true, "listen")
end

function Handle:remove()
    if handlers[self.name] == self then handlers[self.name] = nil end
end

--------------------------------------------------
-- MARK: Calling a player's game
--------------------------------------------------

local function needPlayer(src, fn)
    if type(src) ~= "number" then error(("gg.rpc.%s: src must be a player's server id"):format(fn), 3) end
end

-- A name may be a table: { "name", timeout = ms }.
local function unpackName(name, fn)
    local wait = nil

    if type(name) == "table" then wait, name = tonumber(name.timeout), name[1] or name.name end

    if type(name) ~= "string" or name == "" then error(("gg.rpc.%s: the name must be a string"):format(fn), 3) end

    return name, wait
end

--- Ask one player's game and wait for its answer: its values, or nil, code.
---@return any ...
function rpc.callClient(src, name, ...)
    needPlayer(src, "callClient")

    local wait
    name, wait = unpackName(name, "callClient")

    if not coroutine.isyieldable() then error("gg.rpc.callClient must run in a thread; use gg.rpc.callClientAsync", 2) end

    local resource, real = route(name)

    return ask(CALL, resource, src, real, pack(...), nil, wait)
end

--- Ask one player's game; cb(...values) or cb(nil, code) runs later.
function rpc.callClientAsync(src, name, cb, ...)
    needPlayer(src, "callClientAsync")

    local wait
    name, wait = unpackName(name, "callClientAsync")

    if not callable(cb) then error("gg.rpc.callClientAsync: cb must be a function", 2) end

    local resource, real = route(name)

    ask(CALL, resource, src, real, pack(...), cb, wait)
end

--- Send to one player's game (src), every game (-1) or a list of srcs; nothing comes back.
function rpc.emitClient(target, name, ...)
    name = unpackName(name, "emitClient")

    local resource, real = route(name)
    local list = pack(...)

    if type(target) == "table" then
        for _, src in pairs(target) do emitTo(resource, src, real, list) end
    else
        emitTo(resource, target, real, list)
    end
end

--------------------------------------------------
-- MARK: Abuse, stats
--------------------------------------------------

--- fn(src, info) when a player passes gg:rpcAbuse strikes in a minute. info has
--- src, resource, name, reason, count, window. Returns a handle (handle:remove()).
function rpc.onAbuse(fn)
    if not callable(fn) then error("gg.rpc.onAbuse: fn must be a function", 2) end

    local watcher = setmetatable({ _fn = fn }, Watcher)

    watchers[watcher] = true

    return watcher
end

function Watcher:remove()
    watchers[self] = nil
end

--- Counters for every name this script handles: calls, errors, total and slowest ms,
--- and refusals by reason. A copy; changing it changes nothing.
function rpc.stats()
    local out = { refused = {} }

    for reason, count in pairs(refusals) do out.refused[reason] = count end

    out.names = {}

    for name, handle in pairs(handlers) do
        local s = handle._stats
        local refused = {}

        for reason, count in pairs(s.refused) do refused[reason] = count end

        out.names[name] = { calls = s.calls, errors = s.errors, ms = s.ms, slowest = s.slowest, refused = refused }
    end

    return out
end

--- Whether this player has a call of name running right now.
function rpc.isBusy(src, name)
    local record, handle = players[src], handlers[name]

    return record ~= nil and handle ~= nil and record.busy[handle] ~= nil
end

--------------------------------------------------
-- MARK: Players leaving, scripts stopping
--------------------------------------------------

AddEventHandler("playerDropped", function()
    local src = tonumber(source)
    if not src then return end

    players[src] = nil

    for call in pairs(calls) do
        if call.src == src then
            call.done, call.deadline = true, nil
            calls[call] = nil
            state.timed = state.timed - 1
        end
    end

    endWhere(function(entry) return entry.target == src end, "missing")
end)

AddEventHandler("onResourceStop", function(stopped)
    if stopped == RESOURCE then return end

    -- Its copies in every game start again with a new hello.
    known[stopped] = nil

    for _, record in pairs(players) do record.sessions[stopped] = nil end

    endWhere(function(entry) return entry.resource == stopped end, "missing")
end)
