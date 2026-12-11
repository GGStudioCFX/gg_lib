-- gg_lib music: one library every GG script shares (media/music/library.json) and zones that play
-- it from speakers in the world, every client on the same second.
--
-- The server is the authority: it keeps each zone's song, queue and start time, and moves to the
-- next song itself when one ends (one timer per zone, at startedAt + length; nothing runs per
-- frame). Clients only play what they are told, from where they stand (core/client/music.lua and
-- the page's player, web/src/lib/music.ts). Callers do their own permission checks.
--
-- Zones live in memory only: the script that made one makes it again when it starts, and a
-- script's zones go when it stops.

local RESOURCE   = GetCurrentResourceName()
local FOLDER     = "media/music/"
local COVER_URL  = ("https://cfx-nui-%s/%s"):format(RESOURCE, FOLDER)
local QUEUE_MAX  = 20
local RANGE_MAX  = 200.0
local HELLO_MS   = 2000

local library, byId = {}, {}
local zones = {}

--- The server's clock in seconds. Every start time and serverNow is on it.
-- Volume, Bass and Sub: { low, high, default }, the speaker system's car ranges (eq-controls.tsx).
local EQ = { volume = { 0, 100, 50 }, bass = { -10, 10, 0 }, sub = { 0, 10, 0 } }
local EQ_GAP_MS = 200   -- at most five EQ states a second per zone
local EQ_REACH = 5.0    -- metres past the zone's range a player may still change it from

local function clock()
    return GetGameTimer() / 1000.0
end

local function clamp(value, low, high, fallback)
    value = tonumber(value)

    if not value or value ~= value then return fallback end

    return math.max(low, math.min(high, value + 0.0))
end

--------------------------------------------------
-- MARK: Library
--------------------------------------------------

local function loadLibrary()
    library, byId = {}, {}

    local raw = LoadResourceFile(RESOURCE, FOLDER .. "library.json")

    if not raw or raw == "" then return end

    local ok, list = pcall(json.decode, raw)

    if not ok or type(list) ~= "table" then
        print(("^1[gg_lib] music: %slibrary.json is not a JSON list, no songs loaded^0"):format(FOLDER))
        return
    end

    for index, item in ipairs(list) do
        local id     = type(item) == "table" and item.id
        local file   = type(item) == "table" and item.file
        local length = type(item) == "table" and tonumber(item.length)

        if type(id) == "number" then id = tostring(id) end

        if type(id) ~= "string" or id == "" or byId[id] then
            print(("^3[gg_lib] music: library.json entry %d has no id, or one already used; skipped^0"):format(index))
        elseif type(file) ~= "string" or file == "" or file:find("..", 1, true) then
            print(("^3[gg_lib] music: %s has no usable file; skipped^0"):format(id))
        elseif not length or length <= 0 then
            print(("^3[gg_lib] music: %s has no length (seconds); skipped^0"):format(id))
        else
            local cover = type(item.cover) == "string" and item.cover ~= "" and not item.cover:find("..", 1, true)
                and COVER_URL .. item.cover or nil

            local track = {
                id     = id,
                file   = file,
                title  = type(item.title) == "string" and item.title ~= "" and item.title or id,
                artist = type(item.artist) == "string" and item.artist or "",
                length = length + 0.0,
                cover  = cover,
            }

            library[#library + 1] = track
            byId[id] = track
        end
    end
end

--- A song as callers see it. `file` is the name in media/music/ (the page plays it from there).
local function view(track, extra)
    local out = {
        id = track.id, file = track.file, title = track.title, artist = track.artist,
        length = track.length, cover = track.cover,
    }

    if extra then
        for key, value in pairs(extra) do out[key] = value end
    end

    return out
end

--------------------------------------------------
-- MARK: Zones
--------------------------------------------------

local function copyBy(by)
    return by and { source = by.source, name = by.name } or nil
end

local function stateOf(zone)
    local now = clock()
    local playing = nil

    if zone.now then
        playing = view(zone.now.track, {
            startedAt = zone.now.startedAt,
            elapsed   = math.max(0.0, now - zone.now.startedAt),
            by        = copyBy(zone.now.by),
        })
    end

    local queue = {}

    for index, item in ipairs(zone.queue) do
        queue[index] = view(item.track, { by = copyBy(item.by) })
    end

    return {
        enabled   = zone.enabled,
        now       = playing,
        queue     = queue,
        serverNow = now,
        label     = zone.label,
        volume    = zone.volume,
        eq        = { volume = zone.eq.volume, bass = zone.eq.bass, sub = zone.eq.sub },
    }
end

--- Where a zone's sound comes from, for clients: plain tables, the speakers as {x, y, z}.
local function shapeOf(zone)
    local speakers = {}

    for index, at in ipairs(zone.speakers) do
        speakers[index] = { x = at.x, y = at.y, z = at.z }
    end

    return { speakers = speakers, range = zone.range, volume = zone.volume, rolloff = zone.rolloff, label = zone.label, rooms = zone.rooms,
        neighbours = zone.neighbours }
end

local function publish(zone)
    local state = stateOf(zone)

    TriggerEvent("gg_lib:music:state", zone.id, state)
    TriggerClientEvent("gg_lib:music:state", -1, zone.id, state)
end

local function publishShape(zone)
    TriggerClientEvent("gg_lib:music:zone", -1, zone.id, shapeOf(zone))
end

--- A fresh shuffle of the whole library; the song that just played is never first.
local function refill(zone)
    local bag = {}

    for index, track in ipairs(library) do bag[index] = track.id end

    for index = #bag, 2, -1 do
        local pick = math.random(index)
        bag[index], bag[pick] = bag[pick], bag[index]
    end

    -- Songs are taken from the end.
    if #bag > 1 and bag[#bag] == zone.lastId then bag[#bag], bag[1] = bag[1], bag[#bag] end

    zone.bag = bag
end

local function forget(zone, id)
    for index = #zone.bag, 1, -1 do
        if zone.bag[index] == id then table.remove(zone.bag, index) end
    end
end

--- What plays next: the queue first; once it is empty, the library shuffled (autoplay), every song
--- once before any plays again.
local function nextTrack(zone)
    local item = table.remove(zone.queue, 1)

    if item then return item.track, item.by end

    if not zone.autoplay or #library == 0 then return nil end

    for _ = 1, #library + 1 do
        if #zone.bag == 0 then refill(zone) end

        local track = byId[table.remove(zone.bag)]

        if track then return track, nil end
    end

    return nil
end

local advance

local function schedule(zone)
    zone.token = zone.token + 1

    if not zone.now then return end

    local token = zone.token
    local wait  = (zone.now.startedAt + zone.now.track.length - clock()) * 1000

    SetTimeout(math.max(0, math.floor(wait + 0.5)), function()
        if zones[zone.id] ~= zone or zone.token ~= token then return end

        advance(zone)
    end)
end

--- Stop what plays and start the next song, if the zone is on and has one.
advance = function(zone)
    zone.now = nil

    if zone.enabled then
        local track, by = nextTrack(zone)

        if track then
            zone.now    = { track = track, startedAt = clock(), by = by }
            zone.lastId = track.id
            forget(zone, track.id)
        end
    end

    schedule(zone)
    publish(zone)
end

local function zoneKey(zoneId)
    if type(zoneId) == "number" then return tostring(zoneId) end
    if type(zoneId) == "string" and zoneId ~= "" then return zoneId end

    return nil
end

local function point(value)
    local kind = type(value)

    if kind == "vector3" or kind == "vector4" then return { x = value.x + 0.0, y = value.y + 0.0, z = value.z + 0.0 } end

    if kind == "table" then
        local x, y, z = tonumber(value.x or value[1]), tonumber(value.y or value[2]), tonumber(value.z or value[3])

        if x and y and z then return { x = x + 0.0, y = y + 0.0, z = z + 0.0 } end
    end

    return nil
end

local function playerName(source)
    if GGName then
        local name = GGName.character(source) or GGName.account(source)

        if name then return name end
    end

    local name = GetPlayerName(source)

    if type(name) == "string" and name ~= "" then return name end

    return ("Player %d"):format(source)
end

--- Who queued a song, as the state shows it: { source = id or nil, name = "..." }, or nil.
--- `by` may be a server id (the name is their character's, from the framework bridge, else their
--- account's) or { source = id, name = "..." } (either may be left out).
local function byOf(by)
    local source, name

    if type(by) == "table" then
        source = tonumber(by.source)
        name   = type(by.name) == "string" and by.name ~= "" and by.name or nil
    else
        source = tonumber(by)
    end

    source = source and source > 0 and math.tointeger(source) or nil

    if not name and source then name = playerName(source) end
    if not name then return nil end

    return { source = source, name = name }
end

--- A zone's rooms as a list of names or hashes (a string or number is one room), or nil.
local function roomsOf(value)
    if type(value) == "string" or type(value) == "number" then value = { value } end
    if type(value) ~= "table" then return nil end

    local rooms = {}

    for _, room in ipairs(value) do
        if (type(room) == "string" and room ~= "") or type(room) == "number" then rooms[#rooms + 1] = room end
        if #rooms >= 16 then break end
    end

    return #rooms > 0 and rooms or nil
end

--------------------------------------------------
-- MARK: Exports
--------------------------------------------------

exports("musicLibrary", function()
    local out = {}

    for index, track in ipairs(library) do out[index] = view(track) end

    return out
end)

--- Make a zone, or change one (its songs keep playing). def = { speakers = { vector3, ... },
--- range = 30.0, volume = 0.7, autoplay = true, label, rolloff = 0.5, rooms }. rooms: the room name(s) or
--- hash(es) the speakers play in, inside the interior they sit in; given, the music is heard fully only in
--- those rooms, muffled through an open way into them, and nowhere else (core/client/music.lua).
--- neighbours = "muffled": the interior's other rooms hear it through the walls too, heavily muffled
--- ("silent", the default: they hear it only through an open way in).
exports("musicZone", function(zoneId, def)
    local id = zoneKey(zoneId)

    if not id then return false, "bad_zone" end
    if type(def) ~= "table" then def = {} end

    local speakers = {}

    for _, value in ipairs(type(def.speakers) == "table" and def.speakers or {}) do
        local at = point(value)

        if at then speakers[#speakers + 1] = at end
    end

    if #speakers == 0 then return false, "no_speakers" end

    local zone  = zones[id]
    local fresh = zone == nil

    if fresh then
        zone = { id = id, owner = GetInvokingResource() or RESOURCE, enabled = true, queue = {}, bag = {}, token = 0,
            eq = { volume = EQ.volume[3], bass = EQ.bass[3], sub = EQ.sub[3] } }
        zones[id] = zone
    end

    zone.speakers = speakers
    zone.range    = clamp(def.range, 1.0, RANGE_MAX, 30.0)
    zone.volume   = clamp(def.volume, 0.0, 1.0, 0.7)
    zone.rolloff  = clamp(def.rolloff, 0.0, 1.0, 0.5)
    zone.autoplay = def.autoplay ~= false
    zone.label    = type(def.label) == "string" and def.label or nil
    zone.rooms    = roomsOf(def.rooms)
    -- Heard in the interior's other rooms through the walls (muffled), or not at all ("silent", the default).
    zone.neighbours = zone.rooms and def.neighbours == "muffled" and "muffled" or nil

    publishShape(zone)

    if zone.enabled and not zone.now then advance(zone) else publish(zone) end

    return true
end)

--- Gone for everyone: the state event carries nil for it, and clients stop playing it.
local function removeZone(zoneId)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    if not zone then return false, "no_zone" end

    zones[id]  = nil
    zone.token = zone.token + 1

    TriggerEvent("gg_lib:music:state", id, nil)
    TriggerClientEvent("gg_lib:music:zone", -1, id, nil)
    TriggerClientEvent("gg_lib:music:state", -1, id, nil)

    return true
end

exports("musicRemoveZone", removeZone)

--- Off is silence: nothing plays (the queue is kept). On again starts the next song.
exports("musicSetEnabled", function(zoneId, on)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    if not zone then return false, "no_zone" end

    on = on and true or false

    if zone.enabled == on then return true end

    zone.enabled = on

    if on then
        advance(zone)
    else
        zone.now = nil
        schedule(zone)
        publish(zone)
    end

    return true
end)

exports("musicQueue", function(zoneId, trackId, by)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    if not zone then return false, "no_zone" end

    local track = byId[type(trackId) == "number" and tostring(trackId) or trackId]

    if not track then return false, "unknown_track" end
    if #zone.queue >= QUEUE_MAX then return false, "full" end

    zone.queue[#zone.queue + 1] = { track = track, by = byOf(by) }

    if zone.enabled and not zone.now then advance(zone) else publish(zone) end

    return true
end)

exports("musicSkip", function(zoneId)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    if not zone then return false, "no_zone" end
    if not zone.enabled then return false, "disabled" end

    advance(zone)

    return true
end)

exports("musicUnqueue", function(zoneId, index)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    if not zone then return false, "no_zone" end

    index = math.tointeger(tonumber(index))

    if not index or not zone.queue[index] then return false, "bad_index" end

    table.remove(zone.queue, index)
    publish(zone)

    return true
end)

--------------------------------------------------
-- MARK: Volume, Bass and Sub
--------------------------------------------------

-- The zone's shared sound, like a car's in the speaker system (Sag 2026-12-11: "players should be able to
-- adjust the volume as well. Same like the speaker system ... the bass ... the subwoofer boost"): whole
-- steps in its ranges, synced to everyone in the zone state (state.eq), and played by the page with its
-- curves (web/src/lib/music.ts eqStages). Volume 50 is the zone's own volume; Sub 0 is no boost.
local function nearZone(zone, source)
    local ped = GetPlayerPed(source)

    if not ped or ped == 0 then return false end

    local at = GetEntityCoords(ped)

    -- No position known for the player (no OneSync): the job's own check decides.
    if not at or (at.x == 0 and at.y == 0 and at.z == 0) then return true end

    for _, speaker in ipairs(zone.speakers) do
        local dx, dy, dz = at.x - speaker.x, at.y - speaker.y, at.z - speaker.z

        if math.sqrt(dx * dx + dy * dy + dz * dz) <= zone.range + EQ_REACH then return true end
    end

    return false
end

-- A slider dragged sends many changes: the newest goes out, at most one state every EQ_GAP_MS.
local function publishEq(zone)
    if zone.eqWaiting then return end

    local since = GetGameTimer() - (zone.eqAt or -EQ_GAP_MS)

    if since >= EQ_GAP_MS then
        zone.eqAt = GetGameTimer()

        return publish(zone)
    end

    zone.eqWaiting = true

    SetTimeout(EQ_GAP_MS - since, function()
        zone.eqWaiting = nil

        if zones[zone.id] ~= zone then return end

        zone.eqAt = GetGameTimer()
        publish(zone)
    end)
end

--- source (optional): the player changing it, who must be within the zone's range of a speaker.
exports("musicSetEq", function(zoneId, eq, source)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    if not zone then return false, "no_zone" end
    if type(eq) ~= "table" then return false, "bad_eq" end

    source = tonumber(source)

    if source and not nearZone(zone, source) then return false, "too_far" end

    local changed = false

    for key, range in pairs(EQ) do
        if eq[key] ~= nil then
            local value = math.floor(clamp(eq[key], range[1], range[2], zone.eq[key]) + 0.5)

            if value ~= zone.eq[key] then
                zone.eq[key] = value
                changed = true
            end
        end
    end

    if changed then publishEq(zone) end

    return true
end)

exports("musicState", function(zoneId)
    local id   = zoneKey(zoneId)
    local zone = id and zones[id]

    return zone and stateOf(zone) or nil
end)

--------------------------------------------------
-- MARK: Clients
--------------------------------------------------

-- A client that starts (a join, or gg_lib's client restarting) asks once for the library and every zone.
local helloAt = {}

RegisterNetEvent("gg_lib:music:hello", function()
    local source = source
    local now    = GetGameTimer()

    if helloAt[source] and now - helloAt[source] < HELLO_MS then return end

    helloAt[source] = now

    local songs = {}

    for index, track in ipairs(library) do songs[index] = view(track) end

    TriggerClientEvent("gg_lib:music:library", source, songs)

    for id, zone in pairs(zones) do
        TriggerClientEvent("gg_lib:music:zone", source, id, shapeOf(zone))
        TriggerClientEvent("gg_lib:music:state", source, id, stateOf(zone))
    end
end)

AddEventHandler("playerDropped", function()
    helloAt[source] = nil
end)

-- A script's zones go with it; it makes them again when it starts.
AddEventHandler("onResourceStop", function(resource)
    if resource == RESOURCE then return end

    for id, zone in pairs(zones) do
        if zone.owner == resource then removeZone(id) end
    end
end)

loadLibrary()

if #library > 0 then
    print(("[gg_lib] music: %d song%s in %s"):format(#library, #library == 1 and "" or "s", FOLDER))
end
