-- gg_lib music zones on this client: what the server says each zone plays, and where the player
-- stands and looks while one is in range. The page (web/src/lib/music.ts) does the playing: one
-- stream per zone, each speaker placed by distance and direction from the camera, every client
-- on the server's second.
--
-- A zone that names its rooms (def.rooms) is heard as gg_speakersystem hears a source behind a
-- different room (acoustics.lua listener): fully in those rooms; through an opening into them (a
-- portal of the interior, its door open: the line of sight to it is clear) muffled as a wall of
-- 0.5, and from the opening's direction. Elsewhere in the same interior (a shut door, through walls) a
-- zone with neighbours = "muffled" is heard heavily muffled from the nearest opening (walls 1: about
-- 700 Hz at 28 %); with the default ("silent") not at all. Outside the interior, only through an open
-- way within PORTAL_REACH. The page glides between these, never stepping.
--
-- Cost: with no zone anywhere nothing runs. With zones, one distance check a second; only while a
-- zone is in range does the listener go to the page, ten times a second, and only when it changed.
-- The room checks run in that loop only; a line of sight is probed at most every PROBE_MS, and only
-- while the player is outside a zone's rooms. Muted, no zone is ever entered. The mute is set from a
-- script's own UI (gg.music.setMuted; the jukebox tablet), never a chat command (Sag 2026-12-11: "I
-- don't really like when there's a command for stuff").

local CHECK_MS     = 1000
local LISTEN_MS    = 100
local RESEND_MS    = 1000
local MARGIN       = 5.0   -- metres past a zone's range before the page lets it go
local PROBE_MS     = 250
local PORTAL_REACH = 20.0  -- metres from an opening into a zone's rooms that it is still heard through
local PORTAL_WALLS = 0.5   -- acoustics.lua: "a different interior is behind a wall even through an open doorway"
local THROUGH_WALLS = 1.0  -- no open way (neighbours = "muffled"): the page plays it at about 700 Hz, 28 %
local LOS_FLAGS    = 17    -- world and objects (a shut door blocks), as acoustics.lua
local LOS_OPTIONS  = 6
local MUTE_KVP     = "music_muted"

local shapes   = {}     -- zoneId -> { speakers = { vector3 }, range, volume, rolloff, label, rooms, place }
local states   = {}     -- zoneId -> the last state the server sent
local received = {}     -- zoneId -> GetGameTimer() when it came
local songs    = {}
local near     = {}     -- zoneId -> true while the page plays it
local watching = false
local muted    = GetResourceKvpInt(MUTE_KVP) == 1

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

--------------------------------------------------
-- MARK: Rooms
--------------------------------------------------

local function signed(hash)
    hash = math.floor(hash) % 4294967296

    return hash >= 2147483648 and hash - 4294967296 or hash
end

local function hashOf(room)
    if type(room) == "number" then return signed(room) end

    return tonumber(room) and signed(tonumber(room)) or signed(GetHashKey(room))
end

local function hit(value) return value == true or value == 1 end

local function warnOnce(place, text)
    if place.warned then return end

    place.warned = true
    print(("^3[gg_lib] music: %s^0"):format(text))
end

--- The zone's interior, the indices of its named rooms and every opening out of them (a portal
--- to another room, or to outside: room 0), found once the interior is ready. place.open: no
--- rooms could be found, so the zone is heard by distance only (as one without rooms).
local function placeOf(id, shape, now)
    local place = shape.place

    if not place then
        place = { retryAt = 0, probe = {} }
        shape.place = place
    end

    if place.ready or place.open or now < place.retryAt then return place end

    place.retryAt = now + CHECK_MS

    local sum = vector3(0.0, 0.0, 0.0)

    for _, at in ipairs(shape.speakers) do sum = sum + at end

    local points = { sum / #shape.speakers }

    for _, at in ipairs(shape.speakers) do points[#points + 1] = at end

    local interior = 0

    for _, at in ipairs(points) do
        interior = GetInteriorAtCoords(at.x, at.y, at.z)

        if interior ~= 0 then break end
    end

    if interior == 0 then
        place.open = true
        warnOnce(place, ("zone %s names rooms but its speakers are in no interior; heard by distance only"):format(id))
        return place
    end

    if not IsInteriorReady(interior) then return place end

    local named, any = {}, false

    for _, room in ipairs(shape.rooms) do
        local index = GetInteriorRoomIndexByHash(interior, hashOf(room))

        if index and index > 0 then named[index], any = true, true end
    end

    if not any then
        place.open = true
        warnOnce(place, ("zone %s: none of its rooms is in interior %d; heard by distance only"):format(id, interior))
        return place
    end

    local openings = {}

    for portal = 0, GetInteriorPortalCount(interior) - 1 do
        local from, to = GetInteriorPortalRoomFrom(interior, portal), GetInteriorPortalRoomTo(interior, portal)

        if named[from] ~= named[to] then
            local centre = vector3(0.0, 0.0, 0.0)

            for corner = 0, 3 do
                local x, y, z = GetInteriorPortalCornerPosition(interior, portal, corner)

                centre = centre + vector3(x, y, z) / 4
            end

            openings[#openings + 1] = {
                room = named[from] and to or from,
                at   = GetOffsetFromInteriorInWorldCoords(interior, centre.x, centre.y, centre.z),
            }
        end
    end

    place.interior, place.named, place.openings, place.ready = interior, named, openings, true

    return place
end

--- How a zone that names rooms is heard from here: { walls = 0 } inside them, { walls = 0.5, via }
--- through an open way in (heard from the opening), { silent = true } anywhere else, or nil (distance only).
local function hearing(id, shape, ped, eye, now)
    if not shape.rooms then return nil end

    local place = placeOf(id, shape, now)

    if place.open then return nil end
    if not place.ready then return { silent = true } end

    local room, inside = 0, GetInteriorFromEntity(ped) == place.interior

    if inside then
        room = GetInteriorRoomIndexByHash(place.interior, GetRoomKeyFromEntity(ped))

        if place.named[room] then
            place.probe.clear = nil
            return { walls = 0 }
        end
    end

    -- Another room of the interior, or outside it (room 0): the nearest opening from there into the zone's rooms.
    local best, bestDistance = nil, PORTAL_REACH

    for _, opening in ipairs(place.openings) do
        if opening.room == room then
            local distance = #(opening.at - eye)

            if distance <= bestDistance then best, bestDistance = opening, distance end
        end
    end

    local probe = place.probe

    -- Elsewhere in the interior with no open way (def.neighbours = "muffled"): through the walls, heavily
    -- muffled, from the nearest opening into the zone's rooms (this room's own, else any).
    local function quiet()
        if not (inside and shape.neighbours == "muffled") then return { silent = true } end

        local from, fromDistance, any, anyDistance = nil, math.huge, nil, math.huge

        for _, opening in ipairs(place.openings) do
            local distance = #(opening.at - eye)

            if opening.room == room and distance < fromDistance then from, fromDistance = opening, distance end
            if distance < anyDistance then any, anyDistance = opening, distance end
        end

        local at = (from or any) and (from or any).at

        return { walls = THROUGH_WALLS, via = at and { x = round(at.x, 0.05), y = round(at.y, 0.05), z = round(at.z, 0.05) } or nil }
    end

    if not best then
        probe.clear = nil
        return quiet()
    end

    if probe.handle then
        local status, blocked = GetShapeTestResult(probe.handle)

        if status ~= 1 or now - probe.startedAt > 1000 then
            probe.clear = status == 2 and not hit(blocked) and probe.target == best or nil
            probe.handle, probe.doneAt = nil, now
        end
    end

    if not probe.handle and now - (probe.doneAt or -PROBE_MS) >= PROBE_MS then
        probe.handle = StartShapeTestLosProbe(eye.x, eye.y, eye.z, best.at.x, best.at.y, best.at.z, LOS_FLAGS, ped, LOS_OPTIONS)
        probe.startedAt, probe.target = now, best
    end

    if probe.clear and probe.target == best then
        return { walls = PORTAL_WALLS, via = { x = round(best.at.x, 0.05), y = round(best.at.y, 0.05), z = round(best.at.z, 0.05) } }
    end

    return quiet()
end

--------------------------------------------------
-- MARK: Listener
--------------------------------------------------

--- Where the player is (how far each speaker is) and where the camera looks from (which side each
--- speaker is on), as the speaker system hears it, and how each zone with rooms is heard from here.
local function listener(ped, cam, now)
    local at  = GetEntityCoords(ped)
    local rot = GetFinalRenderedCamRot(2)
    local occ = nil

    for id in pairs(near) do
        local heard = hearing(id, shapes[id], ped, cam, now)

        if heard then
            occ = occ or {}
            occ[id] = heard
        end
    end

    return {
        now   = serverClock(),
        p     = { x = round(at.x, 0.05), y = round(at.y, 0.05), z = round(at.z, 0.05) },
        c     = { x = round(cam.x, 0.05), y = round(cam.y, 0.05), z = round(cam.z, 0.05) },
        yaw   = round(rot.z, 0.5),
        pitch = round(rot.x, 0.5),
        occ   = occ,
    }
end

local function keyOf(heard)
    local parts = { ("%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%.1f,%.1f"):format(heard.p.x, heard.p.y, heard.p.z,
        heard.c.x, heard.c.y, heard.c.z, heard.yaw, heard.pitch) }

    for id, occ in pairs(heard.occ or {}) do
        parts[#parts + 1] = ("%s:%s:%s"):format(id, occ.silent and "x" or tostring(occ.walls),
            occ.via and ("%.2f,%.2f,%.2f"):format(occ.via.x, occ.via.y, occ.via.z) or "")
    end

    table.sort(parts, function(a, b) return a < b end)

    return table.concat(parts, ";")
end

local function watch()
    if watching then return end

    watching = true

    CreateThread(function()
        local lastKey, lastSent = nil, 0

        while next(shapes) ~= nil do
            local ped = PlayerPedId()
            local at, any = GetEntityCoords(ped), false

            for id, shape in pairs(shapes) do
                local inside = not muted and nearest(shape, at) <= shape.range + MARGIN

                if inside and not near[id] then enter(id) elseif not inside and near[id] then leave(id) end

                any = any or inside
            end

            if any then
                local now   = GetGameTimer()
                local heard = listener(ped, GetFinalRenderedCamCoord(), now)
                local key   = keyOf(heard)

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

--------------------------------------------------
-- MARK: Mute
--------------------------------------------------

--- Silence every zone for this player only (kept across sessions). Unmuted, zones in range play
--- again within a second, on the server's second.
local function setMuted(on)
    muted = on and true or false
    SetResourceKvpInt(MUTE_KVP, muted and 1 or 0)

    if muted then
        for id in pairs(near) do leave(id) end
    end

    return muted
end

exports("musicSetMuted", setMuted)
exports("musicIsMuted", function() return muted end)

--------------------------------------------------
-- MARK: Server
--------------------------------------------------

RegisterNetEvent("gg_lib:music:library", function(list)
    songs = type(list) == "table" and list or {}
end)

RegisterNetEvent("gg_lib:music:zone", function(id, shape)
    if type(shape) ~= "table" or type(shape.speakers) ~= "table" or #shape.speakers == 0 then
        shapes[id], states[id], received[id] = nil, nil, nil

        if near[id] then leave(id) end

        return
    end

    local speakers = {}

    for index, at in ipairs(shape.speakers) do speakers[index] = vector3(at.x + 0.0, at.y + 0.0, at.z + 0.0) end

    shapes[id] = { speakers = speakers, range = shape.range or 30.0, volume = shape.volume or 0.7,
        rolloff = shape.rolloff, label = shape.label,
        rooms = type(shape.rooms) == "table" and #shape.rooms > 0 and shape.rooms or nil,
        neighbours = shape.neighbours == "muffled" and "muffled" or nil }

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
