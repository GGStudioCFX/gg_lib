-- gg.markers: the dot, circle and pin over a job's things, drawn by gg_lib (core/client/markers.lua) in one
-- frame-locked native thread for every script; no NUI, no DUI. docs/markers.md has the whole of it.
--
--   local id = gg.markers.add({ entity = veh, priority = 'mid', label = 'Your van', icon = 'fa-van-shuttle',
--                               accent = '#3fa3d1', hideInside = true })
--   gg.markers.update(id, { priority = 'high', untilNear = 6.0 }) -- Find: on the edge until he is there
--   gg.markers.remove(id)
--
-- Ids belong to the script that made them; a script's markers go when it stops.

gg.markers = gg.markers or {}

local reachedHooked, reachedFns = false, {}

-- Add one (or, with opts.id of one it has, change it). Returns its id.
--   entity | coords   what it marks: an entity handle, or a point (vector3)
--   priority          'low' (a dot) | 'mid' (a circle, the pin when looked at; the default) | 'high' (the same,
--                     and on the screen edge with an arrow and the distance while off screen)
--   label             the words shown while it is looked at
--   icon              car, van, truck, tow, taxi, bus, garbage, dumpster, box, money, wrench, pickup, dropoff, person,
--                     keycard (or a Font Awesome name for one: fa-truck-pickup, fa-taxi, fa-bus...); else a spot
--   accent            '#rrggbb' or 'rgb(r, g, b)' (default: gg.markers.set('accent'))
--   range             metres it shows within (25)
--   hideInside        an entity marker hides while the player sits in that vehicle
--   untilNear         with a priority: back to the one it had once he is this many metres from it (or in it)
--   bone, offset, lift   where on the entity: a bone name, a point in its own space, metres above (0.12)
--   pin               true: the pin at rest on screen, its tip on the point (opt-in, 12-21)
--   walls             this marker behind things: 'through' (full strength), 'dim' / true, 'hide' / false
--                     (default: the script's walls setting)
--   fade              false: no fading (whole in range, gone past it)
function gg.markers.add(opts)
    assert(type(opts) == 'table', 'gg.markers.add: opts')
    assert((opts.entity and opts.entity ~= 0) or opts.coords, 'gg.markers.add: entity or coords')

    return exports.gg_lib:ggMarkerAdd(opts)
end

-- Change only the keys given (false takes one away). A new priority alone ends an untilNear.
function gg.markers.update(id, fields)
    return exports.gg_lib:ggMarkerUpdate(id, fields) == true
end

function gg.markers.remove(id)
    return exports.gg_lib:ggMarkerRemove(id) == true
end

-- Every marker of this script.
function gg.markers.clear()
    return exports.gg_lib:ggMarkerClear() == true
end

function gg.markers.has(id)
    return exports.gg_lib:ggMarkerHas(id) == true
end

-- This script's settings: enabled (its markers on/off, S645), walls (seen dimmed through things; false hides
-- them behind; 'through' at full strength), distance (show the distance), units ('m' | 'ft' | 'yd'), accent.
function gg.markers.set(key, value)
    return exports.gg_lib:ggMarkerSet(key, value) == true
end

function gg.markers.get(key)
    return exports.gg_lib:ggMarkerGet(key)
end

-- fn(id) when a marker given untilNear has gone back to its own priority (he got there).
function gg.markers.onReached(fn)
    reachedFns[#reachedFns + 1] = fn

    if reachedHooked then return end

    reachedHooked = true

    local me = GetCurrentResourceName()

    AddEventHandler('gg_lib:markers:reached', function(owner, id)
        if owner ~= me then return end

        for _, f in ipairs(reachedFns) do f(id) end
    end)
end
