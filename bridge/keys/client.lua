-- Some key scripts only honor a key request made beside the car, and a depot
-- hands its keys over at a desk. Those go through this resource's server, with
-- the plain request kept for a car the server will not vouch for.
local GRANT   = GetCurrentResourceName() .. ":gg_keys"
-- The server waits up to 6 s for its own copy of a new car's plate first (bridge/keys/server.lua).
local WAIT_MS = { add = 10000, remove = 2000 }

-- `keys` names the key script the server gives the key from (bridge/keys/server.lua).
local function viaServer(keys, action, veh, fallback)
    if GetResourceState(keys) ~= "started" or not NetworkGetEntityIsNetworked(veh) then
        return fallback()
    end

    local answered = promise.new()
    local settled = false

    local function settle(granted)
        if settled then return end

        settled = true

        answered:resolve(granted == true or fallback())
    end

    gg.callback.request(GRANT, settle, action, VehToNet(veh), keys)

    SetTimeout(WAIT_MS[action], settle)

    -- A car is usually deleted straight after its key is taken back, and once
    -- it is gone the server has nothing left to take the key from.
    if action == "remove" and coroutine.isyieldable() then
        return Citizen.Await(answered)
    end

    return true
end

-- JG Vehicle Keys' own client exports answer { success, code, data }. They only
-- work beside the car, so they are kept for a car the server will not vouch for.
local function jgKeys(give, veh, plate)
    local ok, result = pcall(function()
        if give then return exports['jg-vehiclekeys']:giveKeys(plate, GetEntityModel(veh)) end

        return exports['jg-vehiclekeys']:removeKeys(plate, GetEntityModel(veh))
    end)

    return ok and type(result) == "table" and result.success == true
end

-- A key JG cut by plate is not tied to the car, so taking it back by the car finds nothing: the
-- plate is kept here and the key goes back by plate.
local byPlate, byPlateCount = {}, 0

local function cutByPlate(veh, plate)
    if byPlateCount >= 256 then byPlate, byPlateCount = {}, 0 end

    byPlate[veh] = plate
    byPlateCount = byPlateCount + 1
end

local function takeCut(veh)
    local plate = byPlate[veh]

    byPlate[veh] = nil

    return plate
end

-- qb-vehiclekeys keys a plate. A car this resource spawned gets its key from the server
-- (bridge/keys/server.lua); its key event is kept for any other car. That event takes the car's
-- net id since 1.6.0 (and wants you beside it), a plate before. With qbx_vehiclekeys running it
-- answers both names, through its own server exports.
local function qbKeys()
    return GetResourceState("qbx_vehiclekeys") == "started" and "qbx_vehiclekeys" or "qb-vehiclekeys"
end

local function qbAcquire(veh, plate)
    local major, minor = tostring(GetResourceMetadata("qb-vehiclekeys", "version", 0) or ""):match("^(%d+)%.(%d+)")
    local byNet = major ~= nil and (tonumber(major) > 1 or (tonumber(major) == 1 and tonumber(minor) >= 6))

    TriggerServerEvent('qb-vehiclekeys:server:AcquireVehicleKeys', byNet and VehToNet(veh) or (tostring(plate or ""):match("^%s*(.-)%s*$")))

    return true
end

local providers = {
    -- JG also answers to the names qbx_vehiclekeys and qb-vehiclekeys, so it is
    -- detected before them (bridge/manifest.lua) and given its own calls here.
    ['jg-vehiclekeys'] = {
        add = function(veh, plate)
            return viaServer("jg-vehiclekeys", "add", veh, function()
                local given = jgKeys(true, veh, plate)

                if given then cutByPlate(veh, plate) end

                return given
            end)
        end,
        remove = function(veh, plate)
            local cut = takeCut(veh)

            if cut then jgKeys(false, veh, cut) end

            return viaServer("jg-vehiclekeys", "remove", veh, function() return cut ~= nil or jgKeys(false, veh, plate) end)
        end,
    },

    ['0r-vehiclekeys'] = {
        add    = function(veh, plate) return exports['0r-vehiclekeys']:GiveKeys(plate) end,
        remove = function(veh, plate) return exports['0r-vehiclekeys']:RemoveKeys(plate) end,
    },

    ['MrNewbVehicleKeys'] = {
        add    = function(veh, plate) return exports.MrNewbVehicleKeys:GiveKeys(veh) end,
        remove = function(veh, plate) return exports.MrNewbVehicleKeys:RemoveKeys(veh) end,
    },

    ['Renewed-Vehiclekeys'] = {
        add    = function(veh, plate) exports['Renewed-Vehiclekeys']:addKey(plate) return true end,
        remove = function(veh, plate) return exports['Renewed-Vehiclekeys']:removeKey(plate) end,
    },

    ['brutal_keys'] = {
        add    = function(veh, plate) return exports.brutal_keys:addVehicleKey(plate, plate) end,
        remove = function(veh, plate) return exports.brutal_keys:removeKey(plate, true) end,
    },

    ['mk_vehiclekeys'] = {
        add    = function(veh, plate) return exports['mk_vehiclekeys']:AddKey(veh) end,
        remove = function(veh, plate) return exports['mk_vehiclekeys']:RemoveKey(veh) end,
    },

    ['qs-vehiclekeys'] = {
        add = function(veh, plate)
            return exports['qs-vehiclekeys']:GiveKeys(plate, GetDisplayNameFromVehicleModel(GetEntityModel(veh)), true)
        end,
        remove = function(veh, plate)
            return exports['qs-vehiclekeys']:RemoveKeys(plate, GetDisplayNameFromVehicleModel(GetEntityModel(veh)))
        end,
    },

    ['tgiann-hotwire'] = {
        add = function(veh, plate) return exports['tgiann-hotwire']:GiveKeyVehicle(veh, true) end,
    },

    ['wasabi_carlock'] = {
        add    = function(veh, plate) return exports.wasabi_carlock:GiveKey(plate) end,
        remove = function(veh, plate) return exports.wasabi_carlock:RemoveKey(plate) end,
    },

    ['F_RealCarKeysSystem'] = {
        add = function(veh, plate) TriggerServerEvent('F_RealCarKeysSystem:generateVehicleKeys', plate) return true end,
    },

    ['bhd_garage'] = {
        add    = function(veh, plate) TriggerServerEvent('bhd_garage:keys:CreateKey', plate) return true end,
        remove = function(veh, plate) TriggerServerEvent('bhd_garage:keys:DeleteKey', 1, plate) return true end,
    },

    ['mono_carkeys'] = {
        add    = function(veh, plate) TriggerServerEvent('mono_carkeys:CreateKey', plate) return true end,
        remove = function(veh, plate) TriggerServerEvent('mono_carkeys:DeleteKey', 1, plate) return true end,
    },

    ['p_carkeys'] = {
        add    = function(veh, plate) TriggerServerEvent('p_carkeys:CreateKeys', plate) return true end,
        remove = function(veh, plate) TriggerServerEvent('p_carkeys:RemoveKeys', plate) return true end,
    },

    ['p_vehiclekeys'] = {
        add    = function(veh, plate) return exports['p_vehiclekeys']:createKey(plate, veh) end,
        remove = function(veh, plate) return exports['p_vehiclekeys']:removeKey(plate, veh) end,
    },

    ['qb-vehiclekeys'] = {
        add = function(veh, plate)
            return viaServer(qbKeys(), "add", veh, function() return qbAcquire(veh, plate) end)
        end,
        -- The plate request to take a key back matches far more than one car.
        remove = function(veh, plate)
            return viaServer(qbKeys(), "remove", veh, function() return false end)
        end,
    },

    ['vehicles_keys'] = {
        add    = function(veh, plate) TriggerServerEvent('vehicles_keys:selfGiveVehicleKeys', plate) return true end,
        remove = function(veh, plate) TriggerServerEvent('vehicles_keys:selfRemoveKeys', plate) return true end,
    },

    ['cd_garage'] = {
        add    = function(veh, plate) TriggerEvent('cd_garage:AddKeys', plate) return true end,
        remove = function(veh, plate) TriggerEvent('cd_garage:RemoveKeys', plate) return true end,
    },

    ['okokGarage'] = {
        add    = function(veh, plate) TriggerServerEvent('okokGarage:GiveKeys', plate) return true end,
        remove = function(veh, plate) TriggerServerEvent('okokGarage:RemoveKeys', plate, GetPlayerServerId(PlayerId())) return true end,
    },
}

providers['qbx_vehiclekeys'] = providers['qb-vehiclekeys']

--------------------------------------------------
-- MARK: The plate first
--------------------------------------------------

-- A car a server script made gets its plate from the game that owns it, a moment after it
-- appears (the "gg_look" bag, core/client/vehicleprops.lua); the first car after joining,
-- still loading, can take seconds. A key cut before then is for the stock plate: a key script
-- that ties keys to the car refuses it, or takes it back once the real plate lands. So a key
-- waits for the plate, up to PLATE_WAIT_MS, once per car.
local PLATE_WAIT_MS = 10000
local plated = {}
local platedCount = 0

local function plateText(text)
    local trimmed = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")

    return (trimmed:upper():sub(1, 8):gsub("%s+$", ""))
end

local function lookPlate(veh)
    local ok, look = pcall(function() return Entity(veh).state.gg_look end)

    if not ok or type(look) ~= "table" or type(look.plate) ~= "string" then return nil end

    local want = plateText(look.plate)

    return want ~= "" and want or nil
end

local function platePending(veh)
    local want = lookPlate(veh)
    local here = plateText(GetVehicleNumberPlateText(veh))

    if not want then return here == "" end

    return plated[veh] ~= want and here ~= want
end

-- False only when the car is gone; a plate that never lands still gets its key after the wait.
local function plateReady(veh)
    local deadline = GetGameTimer() + PLATE_WAIT_MS

    while DoesEntityExist(veh) and platePending(veh) and GetGameTimer() < deadline do
        Wait(100)
    end

    local want = DoesEntityExist(veh) and lookPlate(veh)

    if not want or platePending(veh) then return DoesEntityExist(veh) end
    if plated[veh] == want then return true end
    if platedCount >= 256 then plated, platedCount = {}, 0 end

    plated[veh] = want
    platedCount = platedCount + 1

    return DoesEntityExist(veh)
end

return function(resource)
    local provider = providers[resource]

    if not provider then return false end

    gg.keys = gg.keys or {}

    gg.keys.AddKeys = function(veh)
        if type(veh) ~= "number" or veh == 0 or not DoesEntityExist(veh) then return false end

        -- Called outside a thread there is no waiting here: the key goes once the plate is on.
        if not coroutine.isyieldable() and platePending(veh) then
            CreateThread(function()
                if plateReady(veh) then provider.add(veh, GetVehicleNumberPlateText(veh)) end
            end)

            return true
        end

        if not plateReady(veh) then return false end

        return provider.add(veh, GetVehicleNumberPlateText(veh))
    end

    gg.keys.RemoveKeys = function(veh)
        if type(veh) ~= "number" or veh == 0 or not DoesEntityExist(veh) then return false end
        if not provider.remove then return false end

        return provider.remove(veh, GetVehicleNumberPlateText(veh))
    end

    return true
end
