gg.vehicleManager = gg.vehicleManager or {}

local EXISTS_TIMEOUT_MS = 5000

local PROPS_BAG = "gg_props"

-- A vehicle's look (gg.vehicle props) goes to its owner, who applies it with gg_lib's own code
-- (core/client/vehicleprops.lua). Before 1.0.33 it needed a third-party setter and skipped silently without one.
local LOOK_BAG = "gg_look"

-- Cars this resource put in the world, so a client naming one by net id can be
-- told apart from one naming any car on the server.
local spawned = {}

-- A deleted car's handle can come back on another car, so its entry goes when the game removes it.
-- Hooked on the first car, so a script that never spawns one never hears about every removal.
local watching = false

local function remember(entity)
    spawned[entity] = true

    if watching then return end

    watching = true

    AddEventHandler("entityRemoved", function(removed)
        spawned[removed] = nil
    end)
end

gg.vehicleManager.spawnedHere = function(entity)
    if type(entity) ~= "number" or entity == 0 or not spawned[entity] then return false end

    if not DoesEntityExist(entity) then
        spawned[entity] = nil

        return false
    end

    return true
end

-- A car this script made another way (on the player's side, say) and has already checked with its
-- own server code: from now on it counts as spawned here, so the keys bridge hands out its keys
-- (bridge/keys/server.lua). Server code only. Never call it straight from an event or callback
-- with a net id a player sent, or any player could claim any car on the server.
-- Returns true, or false when the net id names no vehicle.
gg.vehicleManager.vouch = function(netId)
    if type(netId) ~= "number" then return false end

    local entity = NetworkGetEntityFromNetworkId(netId)

    if not entity or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then return false end

    remember(entity)

    return true
end

gg.vehicleManager.spawnVehicle = function(model, coords, options)
    local hash = type(model) == "string" and GetHashKey(model) or model

    if not hash then return nil, "no vehicle model" end
    if not coords then return nil, "no spawn point" end

    coords = type(coords) == "table" and vec4(coords.x, coords.y, coords.z, coords.w or 0.0) or coords

    -- options.type ("automobile", "bike", "boat", ...): made by the server itself rather than asked
    -- of a game near the spot, for a car made where no player is yet (a garage still loading).
    local kind = type(options) == "table" and type(options.type) == "string" and options.type or nil
    local vehicle = gg.cleanup.track(kind and CreateVehicleServerSetter(hash, kind, coords.x, coords.y, coords.z, coords.w)
        or CreateVehicle(hash, coords.x, coords.y, coords.z, coords.w, true, true))

    local waited = 0

    while not DoesEntityExist(vehicle) do
        if waited >= EXISTS_TIMEOUT_MS then
            return nil, ("%s would not spawn"):format(tostring(model))
        end

        Wait(0)
        waited = waited + 1
    end

    remember(vehicle)

    if type(options) == "table" then
        local look = {}

        if type(options.properties) == "table" then
            for key, value in pairs(options.properties) do look[key] = value end
        end

        if type(options.plate) == "string" and options.plate ~= "" then
            look.plate = options.plate
        end

        local fuel = tonumber(options.fuel)

        if fuel then look.fuelLevel = fuel + 0.0 end

        if next(look) then Entity(vehicle).state:set(LOOK_BAG, look, true) end

        if type(options.props) == "table" and type(options.props.list) == "table" and options.props.list[1] then
            Entity(vehicle).state:set(PROPS_BAG, options.props, true)
        end
    end

    return NetworkGetNetworkIdFromEntity(vehicle)
end

gg.vehicleManager.dressVehicle = function(netid, options)
    local entity = NetworkGetEntityFromNetworkId(netid or 0)

    if not entity or entity == 0 or not DoesEntityExist(entity) then return false end
    if type(options) ~= "table" then return false end

    if type(options.properties) == "table" then
        Entity(entity).state:set(LOOK_BAG, options.properties, true)
    end

    if options.props ~= nil then
        Entity(entity).state:set(PROPS_BAG, options.props or false, true)
    end

    return true
end

gg.vehicleManager.removeVehicle = function(netid)
    local entity = NetworkGetEntityFromNetworkId(netid)
    if not netid or type(entity) ~= "number" or entity == 0 then
        return false
    end

    spawned[entity] = nil

    if GetResourceState("AdvancedParking") == "started" then
            exports["AdvancedParking"]:DeleteVehicle(entity, false)
        return true
    end

    if not DoesEntityExist(entity) then
        return false
    end

    DeleteEntity(entity)
    return not DoesEntityExist(entity)
end
