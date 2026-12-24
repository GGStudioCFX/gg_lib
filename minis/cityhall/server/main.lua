functions = functions or {}

--------------------------------------------------
-- MARK: City Hall
--------------------------------------------------

local changedAt = {} -- [identifier] = os.time() of the last job change here

local function refuse(key, ...) return { ok = false, error = lang:get(key, ...) } end

local function cooldownLeft(identifier)
    local last = identifier and changedAt[identifier]

    return last and math.max(0, cfg.general.cooldown - (os.time() - last)) or 0
end

local function mine(source)
    local identifier = functions.Identifier(source)
    local current = functions.CurrentJob(source)

    return {
        me       = { name = functions.PlayerName(source), job = current or false, bank = math.floor(tonumber(gg.framework.GetMoney(source, "bank")) or 0) },
        listings = functions.Directory(current, identifier),
        cooldown = cooldownLeft(identifier),
        can_quit = cfg.general.quit and current ~= nil and current.name ~= cfg.general.unemployed,
    }
end

-- From the clerk a job is given to someone standing there; from the app only with Apply in the App on.
local function mayApply(source, from)
    if from == "clerk" then return functions.NearClerk(source) ~= nil end

    return cfg.general.remote and (cfg.general.phone or cfg.general.tablet)
end

local function boot(source, from)
    local out = mine(source)

    out.ok = true
    out.can_hire = mayApply(source, from)
    out.can_quit = out.can_quit and out.can_hire
    out.crew = from ~= "clerk" and functions.Crew(source) or nil

    return out
end

local function change(source, from, job, grade, message)
    local identifier = functions.Identifier(source)

    if not identifier then return refuse("default_error") end
    if not mayApply(source, from) then return refuse("noti_visit_center") end

    local wait = cooldownLeft(identifier)

    if wait > 0 then return refuse("noti_job_cooldown", wait) end

    -- A group out on a job finishes it first.
    local activity = functions.GroupActivity(source)

    if activity then return refuse("noti_job_busy", tostring(activity.label or "")) end
    if not functions.SetJob(source, job, grade) then return refuse("default_error") end

    changedAt[identifier] = os.time()

    local out = mine(source)

    out.ok, out.message = true, message

    TriggerEvent("gg_cityhall:server:jobChanged", source, out.me.job)

    return out
end

local function takeJob(source, data, from)
    local entry = functions.Listings().byId[data.id]

    if not entry or not functions.CanGive(entry) then return refuse("noti_job_gone") end

    local current = functions.CurrentJob(source)
    local job = functions.Job(entry.job)

    -- Someone already in the job keeps the rank they earned.
    if current and current.name == entry.job then return refuse("noti_job_same", job.label) end

    return change(source, from, entry.job, entry.grade, lang:get("noti_job_taken", job.label))
end

local function quitJob(source, _, from)
    local current = functions.CurrentJob(source)

    if not cfg.general.quit or not current or current.name == cfg.general.unemployed then return refuse("noti_job_none") end

    if not functions.Job(cfg.general.unemployed) then
        gg.print.warn(("City Hall cannot let players quit: the framework has no job '%s'. Set Unemployed Job in its settings."):format(cfg.general.unemployed))

        return refuse("default_error")
    end

    return change(source, from, cfg.general.unemployed, 0, lang:get("noti_job_quit", current.label))
end

--------------------------------------------------
-- MARK: Calls from players
--------------------------------------------------

local CALLS = {
    boot        = function(source, _, from) return boot(source, from) end,
    take_job    = takeJob,
    quit_job    = quitJob,
    crew        = function(source) return { ok = true, crew = functions.Crew(source) } end,
    crew_action = function(source, data) return functions.CrewAction(source, tostring(data.action), data) end,
}

for name, run in pairs(CALLS) do
    gg.callback.register("gg_cityhall:server:" .. name, function(source, data)
        if not cfg.general.enabled then return { ok = false } end

        data = type(data) == "table" and data or {}

        return run(source, data, data.from == "clerk" and "clerk" or "app")
    end)
end

--------------------------------------------------
-- MARK: On and off
--------------------------------------------------

local function follow()
    functions.ForgetListings()

    if cfg.general.enabled then gg.loadBridges() end

    SetMiniScript(cfg.general.enabled)
end

CreateThread(function()
    while not settings.store.isReady() do Wait(100) end

    follow()

    settings.onChange(follow)
end)

-- A GG job that starts reports itself a moment later.
AddEventHandler("onResourceStart", function() SetTimeout(5000, functions.ForgetListings) end)
AddEventHandler("onResourceStop", functions.ForgetListings)

--- exports.gg_cityhall:GetListings() -> every job and place City Hall lists right now.
exports("GetListings", function() return cfg.general.enabled and functions.Listings().list or {} end)
