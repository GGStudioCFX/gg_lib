
-- One copy of the generic settings per client. Scripts read it from here
-- instead of each asking the server for the same thing when a player joins.
GenericStore = GenericStore or {}

local held = nil   -- { revision, values }
local waiting = {}

local function copy(value)
    if type(value) ~= "table" then return value end

    local out = {}
    for key, inner in pairs(value) do out[key] = copy(inner) end
    return out
end

local function landed(payload)
    held = { revision = payload.revision or 0, values = payload.values or {} }

    local queued = waiting
    waiting = {}

    for index = 1, #queued do pcall(queued[index], held) end

    TriggerEvent("gg_lib:generic:ready", held)
end

-- A failed pull is tried again after 1 s, then 2 s, 4 s ... up to every 30 s, until it
-- lands: never once a second while the server is struggling, and never given up, since
-- a boot with many scripts or a live restart can take the server longer than a minute.

local function retryWait(try)
    local wait = math.min(1000 * 2 ^ (try - 1), 30000)

    return math.floor(wait * (0.75 + math.random() * 0.5))
end

local pulling = false

local function pull()
    if pulling then return false end

    pulling = true

    local try = 0

    while true do
        local called, ok, payload = pcall(GGCallback.await, "gg_lib:generic:snapshot")

        if called and ok and type(payload) == "table" then
            pulling = false
            landed(payload)
            return true
        end

        try = try + 1
        Wait(retryWait(try))
    end
end

function GenericStore.current()
    return held
end

function GenericStore.onReady(fn)
    if held then return fn(held) end

    waiting[#waiting + 1] = fn
end

exports("ggGenericSnapshot", function()
    return held and copy(held) or nil
end)

RegisterNetEvent("gg_lib:generic:sync", function(payload)
    if type(payload) ~= "table" or not held then return end

    local revision = payload.revision

    if revision and revision <= held.revision then return end

    -- A gap means a change was missed; the whole set is read again.
    if revision and revision > held.revision + 1 then
        CreateThread(pull)
        return
    end

    for path, value in pairs(payload.values or {}) do held.values[path] = value end

    held.revision = revision or held.revision
end)

CreateThread(pull)
