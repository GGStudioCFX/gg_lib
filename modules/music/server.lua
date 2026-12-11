-- gg.music on a script's server: thin wrappers over gg_lib's music exports (core/server/music.lua).
-- The zones a script makes are its own: they go when it stops, so it makes them again on start.
-- Permission checks are the caller's.
gg.music = gg.music or {}

--- Every song in gg_lib/media/music/library.json: { { id, title, artist, length, cover, file }, ... }.
function gg.music.library()
    return exports.gg_lib:musicLibrary()
end

--- Make or change a zone. def = { speakers = { vector3, ... }, range = 30.0, volume = 0.7,
--- autoplay = true, label, rolloff = 0.5, rooms }. rooms (a name or hash, or a list): the interior
--- room(s) the speakers play in; given, the music is full only there, muffled through an open way in,
--- silent elsewhere; neighbours = "muffled" lets the interior's other rooms hear it through the walls,
--- heavily muffled (default "silent"). Returns ok, reason ("bad_zone" | "no_speakers").
local controls = {}

--- def.canControl(src) (optional): who may change the zone's Volume, Bass and Sub; kept in this resource.
function gg.music.zone(id, def)
    local plain = {}

    for key, value in pairs(type(def) == "table" and def or {}) do
        if key ~= "canControl" then plain[key] = value end
    end

    controls[id] = type(def) == "table" and type(def.canControl) == "function" and def.canControl or nil

    return exports.gg_lib:musicZone(id, plain)
end

--- The zone's shared Volume (0-100, 50 = the zone's volume), Bass (-10..10, 2 dB a step) and Sub boost
--- (0-10, 0 = off): whole steps, clamped, synced to everyone (state.eq), at most five changes a second.
--- With src, the player must pass def.canControl(src) and be within the zone's range of a speaker.
--- Returns ok, reason: no_zone, bad_eq, not_allowed, too_far.
function gg.music.setEq(id, eq, src)
    if src ~= nil and controls[id] then
        local ok, allowed = pcall(controls[id], src)

        if not ok or not allowed then return false, "not_allowed" end
    end

    return exports.gg_lib:musicSetEq(id, eq, src)
end

function gg.music.removeZone(id)
    return exports.gg_lib:musicRemoveZone(id)
end

--- Off is silence (the queue is kept); on starts the next song.
function gg.music.setEnabled(id, on)
    return exports.gg_lib:musicSetEnabled(id, on)
end

--- Queue a song. `by` is who asked: a player's server id (their character name is shown) or
--- { source = id, name = "..." }. Returns ok, reason ("no_zone" | "unknown_track" | "full").
function gg.music.queue(id, trackId, by)
    return exports.gg_lib:musicQueue(id, trackId, by)
end

--- Next song now. Returns ok, reason ("no_zone" | "disabled").
function gg.music.skip(id)
    return exports.gg_lib:musicSkip(id)
end

function gg.music.unqueue(id, index)
    return exports.gg_lib:musicUnqueue(id, index)
end

--- { enabled, now = { id, title, artist, length, cover, startedAt, elapsed, by }, queue, serverNow,
--- label, volume }, or nil. Changes also arrive on the server event "gg_lib:music:state" (id, state).
function gg.music.state(id)
    return exports.gg_lib:musicState(id)
end
