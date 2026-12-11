gg.shift = gg.shift or {}

--------------------------------------------------
-- MARK: Shifts
--------------------------------------------------

-- One shift at a time for every player, a group trimmed to the job's limit, and idle shifts
-- ended, all held by gg_lib (core/server/shifts.lua) so every GG job follows the same rules.
--
--   gg.shift.register{ id, label, maxGroup, idleMinutes = 10, warnMinutes = 8, onEnd, onWarn }
--       onEnd(src, reason, shift): gg_lib ends src's shift ("switched" to another job, "idle").
--       End it cleanly: pay out, return the van. src is the leader (the whole crew is off) or a
--       member who left for another job. idleMinutes = false never ends it for being idle.
--   gg.shift.start(src, id[, opts]) -> true, shift | false, reason, detail
--       Waits while gg_lib asks the player (another shift to end, a group over the limit), so
--       call it from a thread (net event handlers are). opts.maxGroup overrides the registered
--       limit; opts.group = false starts src alone; opts.ask = false refuses instead of asking.
--       shift = { id, label, since, leader, crew = { sources, leader first }, left, busy, idleIn }:
--       left stayed in the group past the limit, busy are on another job's shift.
--   gg.shift.activity(src)   real work done (a pickup, a delivery): the idle clock restarts
--   gg.shift.stop(src)       the job ended the shift itself (no onEnd); a leader ends the crew's
--   gg.shift.current(src)    the shift src is on (any job), or nil

local RESOURCE = GetCurrentResourceName()
local EVENT    = ("gg_lib:shift:%s"):format(RESOURCE)
local WAIT_MS  = 75000   -- gg_lib gives the player a minute to answer

local defs    = {}
local waiting = {}
local early   = {}

local function lib(name, ...)
    if GetResourceState("gg_lib") ~= "started" then return nil end

    local api = exports.gg_lib
    local ok, result = pcall(api[name], api, ...)

    if not ok then
        gg.print.warn(("gg_lib %s failed: %s"):format(name, tostring(result)))

        return nil
    end

    return result
end

local function shape(def)
    return {
        id          = def.id,
        label       = def.label,
        maxGroup    = def.maxGroup,
        idleMinutes = def.idleMinutes,
        warnMinutes = def.warnMinutes,
    }
end

function gg.shift.register(def)
    if type(def) ~= "table" or type(def.id) ~= "string" or def.id == "" then return false end

    defs[def.id] = def

    return lib("ggShiftRegister", shape(def)) == true
end

function gg.shift.start(source, id, opts)
    opts = type(opts) == "table" and { maxGroup = opts.maxGroup, group = opts.group, ask = opts.ask } or nil

    local result = lib("ggShiftStart", source, id, opts)

    if type(result) ~= "table" then return false, "gg_lib", nil end

    if result.pending then
        local token = result.pending

        result, early[token] = early[token], nil

        if not result then
            local answer = promise.new()

            waiting[token] = answer

            SetTimeout(WAIT_MS, function()
                if waiting[token] ~= answer then return end

                waiting[token] = nil
                answer:resolve({ ok = false, reason = "timeout" })
            end)

            result = Citizen.Await(answer)
        end
    end

    if result.ok then return true, result.shift end

    return false, result.reason, result
end

function gg.shift.activity(source)
    return lib("ggShiftActivity", source) == true
end

function gg.shift.stop(source)
    return lib("ggShiftStop", source) == true
end

function gg.shift.current(source)
    return lib("ggShiftCurrent", source)
end

-- gg_lib's word to this job: a local server event, never a net one.
AddEventHandler(EVENT, function(kind, a, b, c)
    if kind == "answer" then
        local answer = waiting[a]

        if answer then
            waiting[a] = nil
            answer:resolve(type(b) == "table" and b or { ok = false, reason = "failed" })
        else
            early[a] = b
        end

        return
    end

    local def = type(b) == "table" and defs[b.id]
    local fn = def and (kind == "end" and def.onEnd or kind == "warn" and def.onWarn)

    if type(fn) ~= "function" then return end

    local ok, err = pcall(fn, a, c, b)

    if not ok then gg.print.error(("shift %s %s failed: %s"):format(b.id, kind, tostring(err))) end
end)

-- gg_lib restarted: tell it the jobs again.
AddEventHandler("onResourceStart", function(resource)
    if resource ~= "gg_lib" then return end

    for _, def in pairs(defs) do lib("ggShiftRegister", shape(def)) end
end)
