-- gg_lib's own tools (attach editor, customs, screenshots) read and write a vehicle's look
-- with the same code scripts get as gg.vehicle (modules/vehicle/client.lua), so there is one
-- copy of it. It runs here in a private table and never touches a global `gg`.

GGVehicle = GGVehicle or {}

local PATH = "modules/vehicle/client.lua"

local api do
    local source = LoadResourceFile(GetCurrentResourceName(), PATH)
    local env = setmetatable({ gg = {} }, { __index = _ENV })
    local chunk = source and load(source, "@@gg_lib/" .. PATH, "t", env)

    if not chunk then error(("gg_lib could not load %s for GGVehicle"):format(PATH)) end

    chunk()

    api = env.gg.vehicle
end

GGVehicle.getProperties = api.getProps

-- Callers wrap this in pcall and report the error, so a missing vehicle or look still raises.
function GGVehicle.setProperties(vehicle, props, fixVehicle)
    if not DoesEntityExist(vehicle) then
        error(("GGVehicle.setProperties: vehicle '%s' does not exist"):format(tostring(vehicle)))
    end

    if type(props) ~= "table" then
        error(("GGVehicle.setProperties: props must be a table, got %s"):format(type(props)))
    end

    return api.setProps(vehicle, props, fixVehicle)
end

-- A server script sets a vehicle's look through the "gg_look" state bag (gg.vehicleManager on the
-- server). The client that owns the vehicle applies it; the network then shows it to everyone.
-- Ownership can land a moment after the vehicle appears, so each client waits a little for it.
local LOOK_WAIT_MS = 10000

AddStateBagChangeHandler("gg_look", "", function(bagName, _, look, _, replicated)
    if replicated or type(look) ~= "table" then return end

    CreateThread(function()
        local deadline = GetGameTimer() + LOOK_WAIT_MS
        local me = PlayerId()

        while GetGameTimer() < deadline do
            local entity = GetEntityFromStateBagName(bagName)

            if entity and entity ~= 0 and NetworkGetEntityOwner(entity) == me then
                local ok, err = pcall(GGVehicle.setProperties, entity, look)

                if not ok then print(("^3[gg_lib] vehicle look not applied: %s^0"):format(tostring(err))) end

                return
            end

            Wait(100)
        end
    end)
end)
