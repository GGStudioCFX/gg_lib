--------------------------------------------------
-- MARK: Shifts
--------------------------------------------------

-- One registry of which job each player is working, held by the server, for every GG job (Go
-- Postal, garbage, taxi and the rest). The rules every job gets for free:
--   * one shift at a time (S590): starting a second job asks "End your <job> shift and start
--     <new job>?"; yes ends the old one through its job's onEnd (it pays out, returns the van),
--     then starts the new one; no keeps the old one
--   * a group over the job's limit (G2): the leader is asked to go with the first N, leader first
--     in group order; the rest stay in the group, off this shift; no starts nothing
--   * an idle shift (no gg.shift.activity for idleMinutes) is warned at warnMinutes, then ended
--     through the same onEnd
--   * a stopped job resource or a dropped player leaves the registry (no onEnd on a drop, so a
--     job that keeps a place for a rejoin, S519, keeps it; it calls start again when they are back)
--
-- Jobs use gg.shift (modules/shift), which keeps onEnd in their own resource. The exports are the
-- same calls, answered for the calling resource:
--   ggShiftRegister(def)        def = { id, label, maxGroup, idleMinutes, warnMinutes }
--   ggShiftStart(src, id, opts) opts = { maxGroup, group = false (solo), ask = false (never ask) }
--                               -> { ok = true, shift } | { ok = false, reason } | { pending = token }
--   ggShiftActivity(src)        the crew did some work: the idle clock starts again
--   ggShiftStop(src)            the job ended it itself (no onEnd): a leader ends the crew's shift,
--                               a member leaves it
--   ggShiftCurrent(src)         the shift src is on, or nil
-- What gg_lib tells the job's resource, as a local server event "gg_lib:shift:<resource>":
--   "end", src, shift, reason     end it cleanly now ("switched", "idle"); src is the leader (the
--                                 whole crew) or a member who left for another job
--   "warn", leader, shift, mins   the idle warning, minutes left
--   "answer", token, result       how a pending start ended (a result like ggShiftStart's)
-- Reasons a start is refused: unknown_job, not_owner, no_player, asking, already_on, not_leader,
-- on_shift / over_limit (with ask = false), declined (with step), timeout, dropped, stopped.

GG_SHIFTS = GG_SHIFTS or {}

local SELF       = GetCurrentResourceName()
local GROUP_KIND = "gg_jobs"    -- the one group every GG job shares (gg.jobgroup)
local ASK_MS     = 60000
local CHECK_MS   = 5000
local IDLE_MIN   = 10

local jobs     = {}   -- id -> { id, resource, label, maxGroup, idleMs, warnMs }
local shifts   = {}   -- source -> shift; a crew shares one table
local asks     = {}   -- ask id -> { source, owner, done }
local askOf    = {}   -- source -> the ask waiting on them
local counter  = 0
local watching = false

local function lib(name, ...)
    local api = exports[SELF]
    local ok, result = pcall(api[name], api, ...)

    return ok and result or nil
end

local function playing(source)
    return source ~= nil and GetPlayerName(source) ~= nil
end

local function nameOf(source)
    local name = GGName and GGName.character and GGName.character(source)

    return name or GetPlayerName(source) or ("Player %s"):format(source)
end

local function minutes(ms)
    return math.max(1, math.ceil(ms / 60000))
end

local function describe(shift)
    if not shift then return nil end

    local job, crew = jobs[shift.id], {}

    for index, member in ipairs(shift.crew) do crew[index] = member end

    local left = job and job.idleMs and math.max(0, job.idleMs - (GetGameTimer() - shift.active)) or nil

    return {
        id       = shift.id,
        label    = shift.label,
        resource = shift.resource,
        since    = shift.since,
        leader   = shift.leader,
        crew     = crew,
        group    = shift.group,
        idleIn   = left and math.floor(left / 1000) or nil,
    }
end

local function tellJob(resource, kind, ...)
    TriggerEvent(("gg_lib:shift:%s"):format(resource), kind, ...)
end

local function notice(targets, data)
    for _, target in ipairs(targets) do
        if playing(target) then TriggerClientEvent("gg_lib:shift:notice", target, data) end
    end
end

local function unique()
    local seen, list = {}, {}

    for _, shift in pairs(shifts) do
        if not seen[shift] then
            seen[shift] = true
            list[#list + 1] = shift
        end
    end

    return list
end

-- The whole crew off the registry.
local function clear(shift)
    for _, member in ipairs(shift.crew) do
        if shifts[member] == shift then shifts[member] = nil end
    end
end

-- One player off their shift; the crew keeps going under the next in line.
local function leave(source)
    local shift = shifts[source]

    if not shift then return false end

    shifts[source] = nil

    for index = #shift.crew, 1, -1 do
        if shift.crew[index] == source then table.remove(shift.crew, index) end
    end

    if shift.leader == source then shift.leader = shift.crew[1] end

    return true
end

-- gg_lib ends a player's shift (another job, idle): their job's onEnd runs first, so it pays out
-- and puts things back, then the registry lets go. A leader takes the crew with them.
local function finish(source, reason)
    local shift = shifts[source]

    if not shift then return false end

    tellJob(shift.resource, "end", source, describe(shift), reason)

    if shift.leader == source then clear(shift) else leave(source) end

    return true
end

local function watch()
    if watching then return end

    watching = true

    CreateThread(function()
        while next(shifts) do
            Wait(CHECK_MS)

            local now = GetGameTimer()

            for _, shift in ipairs(unique()) do
                local job = jobs[shift.id]
                local idle = now - shift.active

                if job and job.idleMs and shift.leader then
                    if idle >= job.idleMs then
                        notice(shift.crew, { kind = "idle_end", label = shift.label, minutes = minutes(job.idleMs) })
                        finish(shift.leader, "idle")
                    elseif job.warnMs and idle >= job.warnMs and not shift.warned then
                        shift.warned = true

                        local left = minutes(job.idleMs - idle)

                        notice(shift.crew, { kind = "idle_warn", label = shift.label, minutes = left })
                        tellJob(shift.resource, "warn", shift.leader, describe(shift), left)
                    end
                end
            end
        end

        watching = false
    end)
end

--------------------------------------------------
-- MARK: Asking the player
--------------------------------------------------

local function settle(id, yes, why)
    local entry = asks[id]

    if not entry then return end

    asks[id] = nil

    if askOf[entry.source] == id then askOf[entry.source] = nil end

    if why and why ~= "dropped" and playing(entry.source) then
        TriggerClientEvent("gg_lib:shift:cancel", entry.source, id)
    end

    entry.done(yes == true, why)
end

-- One question on gg_lib's confirm card (core/client/shifts.lua); no answer in a minute is a no.
local function ask(source, owner, data, done)
    counter = counter + 1

    local id = counter

    asks[id] = { source = source, owner = owner, done = done }
    askOf[source] = id

    TriggerClientEvent("gg_lib:shift:ask", source, id, data)

    SetTimeout(ASK_MS, function() settle(id, false, "timeout") end)
end

RegisterNetEvent("gg_lib:shift:answer", function(id, yes)
    id = tonumber(id)

    local entry = id and asks[id]

    if not entry or entry.source ~= source then return end

    settle(id, yes == true)
end)

--------------------------------------------------
-- MARK: Starting
--------------------------------------------------

local function refuse(reason, extra)
    local out = type(extra) == "table" and extra or {}

    out.ok, out.reason = false, reason

    return out
end

-- Who goes: the leader, then the group in its order, up to the job's limit. A member already on
-- another shift stays on it (busy); one past the limit stays in the group, off this shift (left).
-- Members of the shift the leader runs now are free: that shift ends before this one starts.
local function crewOf(source, job, opts)
    if opts.group == false then return { source }, {}, {}, nil end

    local group = lib("ggGroupOf", source, GROUP_KIND)

    if type(group) ~= "table" or (tonumber(group.count) or 0) <= 1 then
        return { source }, {}, {}, type(group) == "table" and group.id or nil
    end

    if group.leader ~= source then return nil, "not_leader" end

    local max = math.max(1, math.floor(tonumber(opts.maxGroup) or job.maxGroup or tonumber(group.max) or 4))
    local mine = shifts[source]
    local led = mine and mine.leader == source and mine or nil
    local crew, left, busy = { source }, {}, {}

    for _, member in ipairs(group.members or {}) do
        local who = member.source

        if who ~= source then
            if shifts[who] and shifts[who] ~= led then
                busy[#busy + 1] = who
            elseif #crew < max then
                crew[#crew + 1] = who
            else
                left[#left + 1] = who
            end
        end
    end

    return crew, left, busy, group.id
end

local function open(job, source, crew, left, busy, group)
    local shift = {
        id       = job.id,
        label    = job.label,
        resource = job.resource,
        since    = os.time(),
        leader   = source,
        crew     = crew,
        group    = group,
        active   = GetGameTimer(),
        warned   = false,
    }

    for _, member in ipairs(crew) do shifts[member] = shift end

    if #left > 0 then notice(left, { kind = "left_out", label = job.label, max = #crew }) end

    watch()

    local desc = describe(shift)

    desc.left, desc.busy = left, busy

    return { ok = true, shift = desc }
end

local function start(owner, source, id, opts)
    opts = type(opts) == "table" and opts or {}
    source = tonumber(source)

    local job = jobs[id]

    if not job then return refuse("unknown_job") end
    if job.resource ~= owner then return refuse("not_owner") end
    if not playing(source) then return refuse("no_player") end
    if askOf[source] then return refuse("asking") end

    local current = shifts[source]

    if current and current.id == id then return refuse("already_on", { shift = describe(current) }) end

    local crew, left, busy, group = crewOf(source, job, opts)

    if not crew then return refuse(left) end

    local steps = {}

    if #left > 0 then
        local names = {}

        for index, member in ipairs(crew) do names[index] = nameOf(member) end

        steps[#steps + 1] = { kind = "trim", job = job.label, max = #crew, count = #crew + #left + #busy, names = names }
    end

    if current then steps[#steps + 1] = { kind = "switch", from = current.label, to = job.label } end

    if #steps == 0 then return open(job, source, crew, left, busy, group) end

    if opts.ask == false then
        return refuse(current and "on_shift" or "over_limit", { job = current and current.label or nil, max = #crew, left = left })
    end

    counter = counter + 1

    local token = counter

    local function reply(result) tellJob(owner, "answer", token, result) end

    local function step(index)
        local data = steps[index]

        if data then
            return ask(source, owner, data, function(yes, why)
                if not yes then return reply(refuse(why or "declined", { step = data.kind })) end

                step(index + 1)
            end)
        end

        if not jobs[id] then return reply(refuse("stopped")) end
        if not playing(source) then return reply(refuse("no_player")) end

        if shifts[source] then finish(source, "switched") end

        local nowCrew, nowLeft, nowBusy, group = crewOf(source, job, opts)

        if not nowCrew then return reply(refuse(nowLeft)) end

        reply(open(job, source, nowCrew, nowLeft, nowBusy, group))
    end

    step(1)

    return { ok = false, pending = token }
end

--------------------------------------------------
-- MARK: The calls
--------------------------------------------------

local function register(owner, def)
    if type(def) ~= "table" or type(def.id) ~= "string" or def.id == "" then return false end

    local held = jobs[def.id]

    if held and held.resource ~= owner and GetResourceState(held.resource) == "started" then
        print(("^3[gg_lib] shift %s is %s's; %s cannot register it^0"):format(def.id, held.resource, owner))

        return false
    end

    local idle = def.idleMinutes == false and 0 or tonumber(def.idleMinutes) or IDLE_MIN
    local warn = def.warnMinutes == false and 0 or tonumber(def.warnMinutes) or math.max(idle - 2, idle / 2)
    local max = tonumber(def.maxGroup)

    jobs[def.id] = {
        id       = def.id,
        resource = owner,
        label    = type(def.label) == "string" and def.label ~= "" and def.label:sub(1, 60) or def.id,
        maxGroup = max and math.max(1, math.floor(max)) or nil,
        idleMs   = idle > 0 and math.floor(idle * 60000) or nil,
        warnMs   = idle > 0 and warn > 0 and warn < idle and math.floor(warn * 60000) or nil,
    }

    return true
end

local function stop(owner, source)
    local shift = shifts[tonumber(source) or -1]

    if not shift or shift.resource ~= owner then return false end

    if shift.leader == tonumber(source) then clear(shift) else leave(tonumber(source)) end

    return true
end

local function activity(owner, source)
    local shift = shifts[tonumber(source) or -1]

    if not shift or shift.resource ~= owner then return false end

    shift.active = GetGameTimer()
    shift.warned = false

    return true
end

function GG_SHIFTS.current(source)
    return describe(shifts[tonumber(source) or -1])
end

local function caller()
    return GetInvokingResource() or SELF
end

exports("ggShiftRegister", function(def) return register(caller(), def) end)
exports("ggShiftStart", function(source, id, opts) return start(caller(), source, id, opts) end)
exports("ggShiftActivity", function(source) return activity(caller(), source) end)
exports("ggShiftStop", function(source) return stop(caller(), source) end)
exports("ggShiftCurrent", function(source) return GG_SHIFTS.current(source) end)

AddEventHandler("playerDropped", function()
    local who = tonumber(source)

    if askOf[who] then settle(askOf[who], false, "dropped") end

    leave(who)
end)

AddEventHandler("onResourceStop", function(resource)
    if resource == SELF then return end

    for id, job in pairs(jobs) do
        if job.resource == resource then jobs[id] = nil end
    end

    for _, shift in ipairs(unique()) do
        if shift.resource == resource then clear(shift) end
    end

    for id, entry in pairs(asks) do
        if entry.owner == resource then settle(id, false, "stopped") end
    end
end)
