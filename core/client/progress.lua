-- gg_lib's own progress bar, drawn by its NUI for every script (gg.display's "gg" provider).
-- One bar at a time for the whole client. The script that started it owns it: when that
-- script stops, the bar goes with it.

local RESOURCE = GetCurrentResourceName()

local running = nil

-- Without a `disable` table: attacks, jump, getting in and out of vehicles (the old default).
local DEFAULT_BLOCK = {
    24, 25, 257, 263, 264, -- attacking
    22,                    -- jump
    75,                    -- exit vehicle
    23,                    -- enter vehicle
}

-- `disable = { move, sprint, car, combat, mouse }`, as control ids.
local BLOCK = {
    move   = { 30, 31, 32, 33, 34, 35, 21, 22, 36 },
    sprint = { 21 },
    car    = { 59, 60, 63, 64, 71, 72, 75, 23 },
    combat = { 24, 25, 37, 44, 45, 47, 58, 140, 141, 142, 143, 257, 263, 264 },
    mouse  = { 1, 2, 106 },
}

-- Esc cancels, and X (73), the cancel key released scripts' bars used until 1.0.32.
-- The bar has no NUI focus, so the page never sees the key: it is read here, and held off
-- so the pause menu doesn't open as well.
local CANCEL_KEYS = { 200, 322, 73 }

-- The key the bar names for cancelling, and its word in the server's language.
local CANCEL_KEY = "X"

local function cancelWord()
    local words = GGMenuWords and GGMenuWords()

    return type(words) == "table" and words.menu_cancel or "Cancel"
end

local function controlsFor(disable)
    if type(disable) ~= "table" then return DEFAULT_BLOCK end

    local list, seen = {}, {}

    for name, on in pairs(disable) do
        local ids = on and BLOCK[name]

        if ids then
            for index = 1, #ids do
                local id = ids[index]

                if not seen[id] then
                    seen[id] = true
                    list[#list + 1] = id
                end
            end
        end
    end

    return list
end

local function finish(run, ok)
    if not run or running ~= run then return end

    running = nil

    SendNUIMessage({ action = "gg_progress", data = { open = false } })

    run.answer:resolve(ok == true)
end

-- A state the caller didn't allow ends the bar. Each rule is off unless the caller set it
-- to false, so a plain { label, duration } call keeps the old behaviour.
local function interrupted(run, ped)
    if run.useWhileDead == false and IsEntityDead(ped) then return true end
    if run.allowRagdoll == false and IsPedRagdoll(ped) then return true end
    if run.allowFalling == false and IsPedFalling(ped) then return true end
    if run.allowSwimming == false and IsPedSwimming(ped) then return true end
    if run.allowCuffed == false and IsPedCuffed(ped) then return true end

    return false
end

-- Runs only while a bar is up.
local function hold(run)
    CreateThread(function()
        local controls = run.controls
        local count = #controls

        while running == run do
            for index = 1, count do
                DisableControlAction(0, controls[index], true)
            end

            if run.canCancel then
                local cancelled = false

                for index = 1, #CANCEL_KEYS do
                    local key = CANCEL_KEYS[index]

                    DisableControlAction(0, key, true)

                    if IsDisabledControlJustPressed(0, key) then cancelled = true end
                end

                if cancelled then
                    finish(run, false)
                    break
                end
            end

            if run.watch and interrupted(run, PlayerPedId()) then
                finish(run, false)
                break
            end

            Wait(0)
        end
    end)
end

function GGProgress(data, owner)
    if type(data) ~= "table" then return false end

    if running then return false end

    local duration = math.max(1, math.floor(tonumber(data.duration) or 0))
    local canCancel = data.canCancel ~= false

    local run = {
        answer        = promise.new(),
        owner         = owner,
        canCancel     = canCancel,
        controls      = controlsFor(data.disable),
        useWhileDead  = data.useWhileDead,
        allowRagdoll  = data.allowRagdoll,
        allowFalling  = data.allowFalling,
        allowSwimming = data.allowSwimming,
        allowCuffed   = data.allowCuffed,
    }

    run.watch = run.useWhileDead == false or run.allowRagdoll == false or run.allowFalling == false
        or run.allowSwimming == false or run.allowCuffed == false

    running = run

    SendNUIMessage({
        action = "gg_progress",
        data = {
            open = true,
            label = tostring(data.label or ""),
            duration = duration,
            canCancel = canCancel,
            cancelKey = canCancel and CANCEL_KEY or nil,
            cancelLabel = canCancel and cancelWord() or nil,
        },
    })

    hold(run)

    -- Bound to this run: a cancelled bar's timer must not end the next one early.
    SetTimeout(duration, function() finish(run, true) end)

    return Citizen.Await(run.answer)
end

exports("ggProgress", function(data)
    return GGProgress(data, GetInvokingResource())
end)

exports("ggProgressActive", function()
    return running ~= nil
end)

-- From Lua a bar can always be cancelled; canCancel only governs the player's key.
exports("ggProgressCancel", function()
    if not running then return false end

    finish(running, false)

    return true
end)

RegisterNUICallback("gg_progress_cancel", function(_, cb)
    cb({ ok = true })

    if running and running.canCancel then finish(running, false) end
end)

AddEventHandler("onClientResourceStop", function(resource)
    if not running then return end

    if resource == RESOURCE or resource == running.owner then finish(running, false) end
end)
