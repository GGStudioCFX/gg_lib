-- gg.music on a script's client: what a zone plays (gg_lib plays it; core/client/music.lua).
gg.music = gg.music or {}

--- The zone's last state as of this moment (now.elapsed and serverNow moved on), or nil.
function gg.music.state(id)
    return exports.gg_lib:musicState(id)
end

--- Every song in gg_lib's library: { { id, title, artist, length, cover, file }, ... }.
function gg.music.library()
    return exports.gg_lib:musicLibrary()
end

--- Silence every music zone for this player only (kept across sessions; called from a script's own UI, no chat command).
function gg.music.setMuted(on)
    return exports.gg_lib:musicSetMuted(on)
end

function gg.music.isMuted()
    return exports.gg_lib:musicIsMuted()
end

local watchers = {}
local hooked = false

--- Call fn(state) on every change to the zone (nil once it is removed), and once now if it is known.
--- Returns a function that stops it.
function gg.music.onState(id, fn)
    if type(fn) ~= "function" then return function() end end

    id = type(id) == "number" and tostring(id) or id

    if not hooked then
        hooked = true

        RegisterNetEvent("gg_lib:music:state", function(zoneId, state)
            for _, watcher in pairs(watchers) do
                if watcher.id == zoneId then
                    local ok, err = pcall(watcher.fn, state)

                    if not ok then print(("^1[gg_lib] gg.music.onState(%s): %s^0"):format(tostring(zoneId), tostring(err))) end
                end
            end
        end)
    end

    local watcher = { id = id, fn = fn }

    watchers[watcher] = watcher

    local known = gg.music.state(id)

    if known then
        CreateThread(function()
            if watchers[watcher] then pcall(fn, known) end
        end)
    end

    return function()
        watchers[watcher] = nil
    end
end
