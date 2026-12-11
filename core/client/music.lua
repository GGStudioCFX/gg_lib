-- gg_lib music zones on this client: what the server says each zone plays, and where the player
-- stands and looks while one is in range. The page (web/src/lib/music.ts) does the playing: one
-- stream per zone, each speaker placed by distance and direction from the camera, every client
-- on the server's second.
--
-- Cost: with no zone anywhere nothing runs. With zones, one distance check a second; only while a
-- zone is in range does the listener go to the page, ten times a second, and only when it moved.

local CHECK_MS  = 1000
local LISTEN_MS = 100
local RESEND_MS = 1000
local MARGIN    = 5.0   -- metres past a zone's range before the page lets it go

local shapes   = {}     -- zoneId -> { speakers = { vector3 }, range, volume, rolloff, label }
local states   = {}     -- zoneId -> the last state the server sent
local received = {}     -- zoneId -> GetGameTimer() when it came
local songs    = {}
local near     = {}     -- zoneId -> true while the page plays it
local watching = false

-- The server's clock: the last serverNow heard and when, so a state can be told as of any moment.
local serverAt, serverNow = nil, nil

local function serverClock()
    if not serverAt then return nil end

    return serverNow + (GetGameTimer() - serverAt) / 1000.0
end

local function copy(value)
    if type(value) ~= "table" then return value end

    local out = {}

    for key, item in pairs(value) do out[key] = copy(item) end

    return out
end

--- A state as of now: serverNow moved on by the time since it came, and the song's elapsed with it.
local function current(id)
    local state = states[id]

    if not state then return nil end

    local out = copy(state)

    out.serverNow = (state.serverNow or 0) + (GetGameTimer() - (received[id] or GetGameTimer())) / 1000.0

    if out.now and out.now.startedAt then out.now.elapsed = math.max(0.0, out.serverNow - out.now.startedAt) end

    return out
end

local function shapeForPage(shape)
    local speakers = {}

    for index, at in ipairs(shape.speakers) do speakers[index] = { x = at.x, y = at.y, z = at.z } end

    return { speakers = speakers, range = shape.range, volume = shape.volume, rolloff = shape.rolloff }
end

local function nearest(shape, at)
    local best = math.huge

    for _, speaker in ipairs(shape.speakers) do
        local distance = #(speaker - at)

        if distance < best then best = distance end
    end

    return best
end

local function enter(id)
    near[id] = true
    SendNUIMessage({ action = "music:zone", data = { id = id, zone = shapeForPage(shapes[id]), state = current(id) } })
end

local function leave(id)
    near[id] = nil
    SendNUIMessage({ action = "music:leave", data = { id = id } })
end

local function round(value, step)
    return math.floor(value / step + 0.5) * step
end

--- Where the player is (how far each speaker is) and where the camera looks from (which side each
--- speaker is on), as the speaker system hears it.
local function listener()
    local at  = GetEntityCoords(PlayerPedId())
    local cam = GetFinalRenderedCamCoord()
    local rot = GetFinalRenderedCamRot(2)

    return {
        now   = serverClock(),
        p     = { x = round(at.x, 0.05), y = round(at.y, 0.05), z = round(at.z, 0.05) },
        c     = { x = round(cam.x, 0.05), y = round(cam.y, 0.05), z = round(cam.z, 0.05) },
        yaw   = round(rot.z, 0.5),
        pitch = round(rot.x, 0.5),
    }
end

local function watch()
    if watching then return end

    watching = true

    CreateThread(function()
        local lastKey, lastSent = nil, 0

        while next(shapes) ~= nil do
            local at, any = GetEntityCoords(PlayerPedId()), false

            for id, shape in pairs(shapes) do
                local inside = nearest(shape, at) <= shape.range + MARGIN

                if inside and not near[id] then enter(id) elseif not inside and near[id] then leave(id) end

                any = any or inside
            end

            if any then
                local heard = listener()
                local key   = ("%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%.1f,%.1f"):format(heard.p.x, heard.p.y, heard.p.z,
                    heard.c.x, heard.c.y, heard.c.z, heard.yaw, heard.pitch)
                local now   = GetGameTimer()

                if key ~= lastKey or now - lastSent >= RESEND_MS then
                    lastKey, lastSent = key, now
                    SendNUIMessage({ action = "music:listener", data = heard })
                end

                Wait(LISTEN_MS)
            else
                lastKey = nil
                Wait(CHECK_MS)
            end
        end

        watching = false
    end)
end

RegisterNetEvent("gg_lib:music:library", function(list)
    songs = type(list) == "table" and list or {}
end)

RegisterNetEvent("gg_lib:music:zone", function(id, shape)
    if type(shape) ~= "table" or type(shape.speakers) ~= "table" then
        shapes[id], states[id], received[id] = nil, nil, nil

        if near[id] then leave(id) end

        return
    end

    local speakers = {}

    for index, at in ipairs(shape.speakers) do speakers[index] = vector3(at.x + 0.0, at.y + 0.0, at.z + 0.0) end

    shapes[id] = { speakers = speakers, range = shape.range or 30.0, volume = shape.volume or 0.7,
        rolloff = shape.rolloff, label = shape.label }

    -- Moved or turned up while being heard: the page takes the new shape at once.
    if near[id] then SendNUIMessage({ action = "music:zone", data = { id = id, zone = shapeForPage(shapes[id]) } }) end

    watch()
end)

RegisterNetEvent("gg_lib:music:state", function(id, state)
    if type(state) ~= "table" then
        states[id], received[id] = nil, nil
        return
    end

    states[id], received[id] = state, GetGameTimer()

    if state.serverNow then serverAt, serverNow = received[id], state.serverNow end

    if near[id] then SendNUIMessage({ action = "music:state", data = { id = id, state = state } }) end
end)

--- The zone's last state, as of this moment (now.elapsed and serverNow moved on), or nil.
exports("musicState", function(zoneId)
    return current(type(zoneId) == "number" and tostring(zoneId) or zoneId)
end)

exports("musicLibrary", function()
    return copy(songs)
end)

CreateThread(function()
    TriggerServerEvent("gg_lib:music:hello")
end)
