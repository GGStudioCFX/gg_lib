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
--   words             true: the words at rest too, not only while looked at (mid and high; opt-in, 12-22)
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

--------------------------------------------------
-- MARK: The work vehicle's kickoff
--------------------------------------------------

-- Sag 12-22: "the one with the pin that also has like a compass on it so that they see it ... your taxi ... once they
-- get in it, it'll just remove that ... whenever the first team member gets in it ... it'll remove the compass for all of
-- them. It's really just that initial like kickoff to get people in there."
--
--   local mark = gg.markers.workVehicle({ netid = net, label = 'Your taxi', icon = 'taxi', accent = '#fcba03',
--                                         style = function() return cfg.settings.blip_theme.vehicle_marker end })
--   mark:raise()    -- Mark / Find: back until he is 6 m from it or in it
--   mark:remove()   -- the vehicle is handed back, or the shift ends
--
--   entity | netid   the vehicle; with a network id the marker follows it when it streams back in under a new handle
--   label, accent    a string, or a function read as it is placed
--   style            a STYLE below or a function giving one (looked at again, so a setting changes it live)
--   boarded          true: the job knows it was boarded, so there is no kickoff (Mark still raises it)
--   crew             true: anyone at its wheel ends it for everyone; without it only this player does
--
-- Boarding is kept on the vehicle (its ggBoarded state bag), so it stays gone for a member who comes near later, for one
-- who rejoins and after a restart of the script.
local STYLES = {
    pin    = { priority = 'high', pin = true },   -- the pin with its words, and the screen edge with an arrow
    circle = { priority = 'high', pin = false },  -- the same, a circle until looked at
    dot    = { priority = 'low',  pin = false },  -- a small dot, on screen only
    off    = false,
}

local KICK_RANGE = 250.0
local FIND_RANGE = 1000.0
local FIND_NEAR  = 6.0
local BOARD_MS   = 250
local FAR_MS     = 1000

local function valueOf(v)
    if type(v) ~= 'function' then return v end

    local ok, now = pcall(v)

    return ok and now or nil
end

local function vehicleOf(o)
    if o.netid then
        if not NetworkDoesNetworkIdExist(o.netid) then return nil end

        local entity = NetworkGetEntityFromNetworkId(o.netid)

        return entity ~= 0 and DoesEntityExist(entity) and entity or nil
    end

    return o.entity and DoesEntityExist(o.entity) and o.entity or nil
end

local function boardedAlready(entity)
    local ok, on = pcall(function() return Entity(entity).state.ggBoarded end)

    return ok and on == true
end

function gg.markers.workVehicle(opts)
    assert(type(opts) == 'table' and (opts.netid or opts.entity), 'gg.markers.workVehicle: netid or entity')

    local mark = { boarded = opts.boarded == true, finding = false, gone = false }
    local id, shown -- the marker, and what it was placed as

    local function clear()
        if id then gg.markers.remove(id) end

        id, shown = nil, nil
    end

    local function place(entity, name)
        local look = STYLES[name]

        if not look then return clear() end

        local key = ('%s:%s:%s'):format(entity, name, mark.finding)

        if shown == key then return end

        clear()

        if gg.util and gg.util.units then gg.markers.set('units', gg.util.units() == 'imperial' and 'ft' or 'm') end

        id = gg.markers.add({
            entity     = entity,
            priority   = look.priority,
            pin        = look.pin,
            words      = look.priority == 'high',
            walls      = 'through',
            label      = valueOf(opts.label),
            icon       = opts.icon,
            accent     = valueOf(opts.accent),
            range      = mark.finding and FIND_RANGE or KICK_RANGE,
            hideInside = true,
        })
        shown = id and key or nil
    end

    -- One look at it: who sits in it, how near he is, and what should show. Returns how long until the next.
    local function look()
        local entity = vehicleOf(opts)

        if not entity then
            clear()

            return FAR_MS
        end

        local ped = PlayerPedId()
        local mine = GetVehiclePedIsIn(ped, false) == entity

        if not mark.boarded then
            local driver = opts.crew and GetPedInVehicleSeat(entity, -1) or 0

            if mine or (driver ~= 0 and IsPedAPlayer(driver)) then
                mark.boarded = true

                -- told to the rest of the crew by the vehicle itself
                if mine then pcall(function() Entity(entity).state:set('ggBoarded', true, true) end) end
            elseif boardedAlready(entity) then
                mark.boarded = true
            end
        end

        if mark.finding and (mine or #(GetEntityCoords(ped) - GetEntityCoords(entity)) <= FIND_NEAR) then mark.finding = false end

        if mark.finding then
            local style = valueOf(opts.style) or 'pin'

            -- his own press always shows the way, whatever the kickoff's style
            place(entity, style == 'circle' and 'circle' or 'pin')
        elseif mark.boarded then
            clear()
        else
            local style = valueOf(opts.style)

            place(entity, STYLES[style] == nil and 'pin' or style)
        end

        return BOARD_MS
    end

    local watching = false

    -- Only while there is something to show: it ends once the vehicle was boarded, and a raise starts it again.
    local function watch()
        if watching then return end

        watching = true

        CreateThread(function()
            while not mark.gone do
                local ms = look()

                if mark.boarded and not mark.finding then break end

                Wait(ms)
            end

            watching = false
        end)
    end

    function mark:raise()
        if self.gone or not vehicleOf(opts) then return false end

        self.finding = true
        look()
        watch()

        return true
    end

    function mark:remove()
        self.gone = true
        clear()
    end

    watch()

    return mark
end
