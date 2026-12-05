-- gg.entity: things in the world near a point.
--
--   gg.entity.closestVehicle(coords?, maxDistance?, includeMine?)
--       the nearest vehicle within maxDistance (2.0 when left out) of coords (the
--       player when left out), and its coords; nil when there is none. The vehicle the
--       player sits in counts only with includeMine.

gg.entity = gg.entity or {}

local function point(coords)
    local kind = type(coords)

    if kind == "vector3" or kind == "vector4" then return vector3(coords.x, coords.y, coords.z) end

    if kind == "table" and tonumber(coords.x) and tonumber(coords.y) then
        return vector3(tonumber(coords.x) + 0.0, tonumber(coords.y) + 0.0, (tonumber(coords.z) or 0.0) + 0.0)
    end

    return nil
end

function gg.entity.closestVehicle(coords, maxDistance, includeMine)
    local ped = PlayerPedId()
    local from = point(coords) or GetEntityCoords(ped)
    local reach = tonumber(maxDistance) or 2.0
    local mine = includeMine and 0 or GetVehiclePedIsIn(ped, false)

    local best, bestCoords = nil, nil

    for _, vehicle in ipairs(GetGamePool("CVehicle")) do
        if vehicle ~= mine then
            local at = GetEntityCoords(vehicle)
            local distance = #(from - at)

            if distance <= reach then
                best, bestCoords, reach = vehicle, at, distance
            end
        end
    end

    return best, bestCoords
end
