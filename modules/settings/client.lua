
local RESOURCE = GetCurrentResourceName()

local function channel(name)
    return ("gg_settings:%s:%s"):format(RESOURCE, name)
end

local revision = -1
local onDefaults = false -- gave up waiting and runs on defaults until the server's set lands

-- The server's set has landed (not the defaults this runs on while it waits). gg.ready waits for it.
function settings.fromServer()
    return revision >= 0
end

-- A pull that fails is tried again after 1 s, then 2 s, 4 s ... up to 30 s, each
-- a little off the even second so the scripts on one client do not all ask on
-- the same tick, and given up after GIVE_UP_MS.
local GIVE_UP_MS = 60000

local function retryWait(try)
    local wait = math.min(1000 * 2 ^ (try - 1), 30000)

    return math.floor(wait * (0.75 + math.random() * 0.5))
end

-- Once running on defaults: about every 30 s until the server's set lands.
local function lateWait()
    return math.floor(30000 * (0.75 + math.random() * 0.5))
end

-- The last big set this game was sent, kept between joins with the server's stamp for it (server.lua, stampOf): the
-- server answers "same" and sends nothing when it still fits. Any other server's set has another stamp.
local CACHE_KEY = "gg_lib:settings:set"

-- Exactly alike, 1 and 1.0 told apart: only a set that comes back from storage as it went in is kept.
local function alike(a, b)
    if type(a) ~= type(b) or math.type(a) ~= math.type(b) then return false end
    if type(a) ~= "table" then return a == b end

    for key, value in pairs(a) do
        if not alike(value, b[key]) then return false end
    end

    for key in pairs(b) do
        if a[key] == nil then return false end
    end

    return true
end

local function heldSet()
    local ok, held = pcall(function() return json.decode(GetResourceKvpString(CACHE_KEY) or "null") end)

    if ok and type(held) == "table" and type(held.stamp) == "string" and type(held.values) == "table" then return held end
end

local function keepSet(stamp, values)
    pcall(function()
        local text = stamp and json.encode({ stamp = stamp, values = values }) or nil
        local back = text and json.decode(text)

        if back and alike(back.values, values) then
            SetResourceKvp(CACHE_KEY, text)
        else
            DeleteResourceKvp(CACHE_KEY)
        end
    end)
end

local function pullSnapshot()
    local held = heldSet()
    local ok, payload = GGCallback.await(channel("snapshot"), held and held.stamp or nil)

    if not ok or type(payload) ~= "table" then return false end

    if payload.same then
        payload.values = held and held.values or {}
    elseif payload.stamp or held then
        keepSet(payload.stamp, payload.values)
    end

    revision = payload.revision or 0
    settings.resolve(payload.values or {})

    return true
end

local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end

    for key, value in pairs(a) do
        if not same(value, b[key]) then return false end
    end

    for key in pairs(b) do
        if a[key] == nil then return false end
    end

    return true
end

-- After a missed change the whole set is read again, and only what differs
-- from what is running is applied, defaults included for cleared ones.
local resyncing = false

local function resync()
    if resyncing then return end
    resyncing = true

    local called, ok, payload = pcall(GGCallback.await, channel("snapshot"))

    resyncing = false

    if not called or not ok or type(payload) ~= "table" then return end
    if (payload.revision or 0) <= revision then return end

    -- revision is -1 while running on defaults, so the first set from the server always lands.
    local stored = payload.values or {}
    local moved = {}

    for path, def in pairs(settings.schema) do
        if not settings.isSecret(path) then
            local value = stored[path]
            if value == nil then value = settings.deepCopy(def.default) end

            if not same(value, settings.read(path)) then moved[path] = value end
        end
    end

    revision = payload.revision or 0
    settings.applyLive(moved)
end

AddEventHandler("gg_lib:settings:rowAction", function(resource, id, row, token)
    if resource ~= RESOURCE then return end

    local handler = settings.rowActions and settings.rowActions[id]
    if not handler then return end

    local answered = false

    local function done(ok, valueOrMessage)
        if answered then return end
        answered = true

        TriggerEvent("gg_lib:settings:rowActionResult", token, ok ~= false, valueOrMessage)
    end

    local ran, err = pcall(handler, row, done)

    if not ran then
        gg.print.error(("Settings row action '%s' failed: %s"):format(tostring(id), tostring(err)))
        done(false, tostring(err))
    end
end)

local stopping = {}

AddEventHandler("gg_lib:settings:actionStop", function(token)
    stopping[token] = true
end)

AddEventHandler("gg_lib:settings:action", function(resource, path, token)
    if resource ~= RESOURCE then return end

    local handler = settings.actions and settings.actions[path]
    if not handler then return end

    local answered = false

    local function done(ok, message)
        if answered then return end
        answered = true

        stopping[token] = nil

        TriggerEvent("gg_lib:settings:actionResult", token, ok ~= false, message)
    end

    -- Says where the work is up to, and answers false once the person watching
    -- has asked for it to end. One function both ways: anything long enough to
    -- be worth reporting is long enough to be worth calling off.
    local function report(info)
        if type(info) == "table" then
            TriggerEvent("gg_lib:settings:actionProgress", token, info)
        end

        return not stopping[token]
    end

    local ran, err = pcall(handler, done, report)

    if not ran then
        gg.print.error(("Settings action '%s' failed: %s"):format(tostring(path), tostring(err)))
        done(false, tostring(err))
    end
end)

RegisterNetEvent(channel("sync"), function(payload)
    if type(payload) ~= "table" then return end
    if payload.resource ~= RESOURCE then return end

    -- On defaults because the server was still loading: one change says it is ready, so
    -- read the whole set now instead of applying only this part of it.
    if onDefaults and revision < 0 then
        CreateThread(resync)
        return
    end

    if payload.revision and payload.revision <= revision then return end

    -- A large change travels paced and can land after a later one.
    if payload.revision and revision >= 0 and payload.revision > revision + 1 then
        CreateThread(resync)
        return
    end

    revision = payload.revision or revision
    settings.applyLive(payload.values or {})
end)

CreateThread(function()
    local started, try = GetGameTimer(), 0

    repeat
        if pullSnapshot() then return end

        try = try + 1
        Wait(retryWait(try))
    until GetGameTimer() - started > GIVE_UP_MS

    gg.print.warn("Settings are not ready on the server yet; running on defaults until they are")

    onDefaults = true
    settings.resolve({})

    -- The server can take longer than a minute to load a script's settings (a boot with many
    -- scripts, a live restart). Keep asking, slowly, and switch to them when they land.
    while revision < 0 do
        Wait(lateWait())

        if revision < 0 then resync() end
    end

    onDefaults = false
end)

RegisterNetEvent("gg_lib:generic:sync", function(payload)
    settings.generic.apply(payload)
end)

-- gg_lib holds one copy for every script on this client; an older gg_lib
-- without it is asked directly, as before.
AddEventHandler("gg_lib:generic:ready", function(payload)
    if type(payload) == "table" then settings.generic.apply(payload) end
end)

local function sharedGeneric()
    local ok, payload = pcall(function()
        return exports.gg_lib:ggGenericSnapshot()
    end)

    if not ok then return nil, true end

    return type(payload) == "table" and payload or nil, false
end

-- gg_lib's copy is read locally every second; only an older gg_lib without it
-- makes this script ask the server, and then less often each time.
CreateThread(function()
    local started, try, askAt = GetGameTimer(), 0, 0

    repeat
        local payload, missing = sharedGeneric()

        if payload then
            settings.generic.apply(payload)
            return
        end

        if missing then
            if GetGameTimer() >= askAt then
                local called, ok, answer = pcall(GGCallback.await, "gg_lib:generic:snapshot")

                if called and ok and type(answer) == "table" then
                    settings.generic.apply(answer)
                    return
                end

                try = try + 1
                askAt = GetGameTimer() + retryWait(try)
            end
        elseif settings.generic.isResolved() then
            return
        end

        Wait(1000)
    until GetGameTimer() - started > GIVE_UP_MS

    if settings.generic.isResolved() then return end

    -- gg_lib keeps asking the server; its gg_lib:generic:ready (above) applies them when they land.
    gg.print.warn("General settings are not ready yet; they apply as soon as gg_lib has them")
end)
