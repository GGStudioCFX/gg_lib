--------------------------------------------------
-- MARK: Server-given keys
--------------------------------------------------

-- Some key scripts only honor a key request made beside the car, and a depot
-- hands its keys over at a desk. Those keys are given from here instead, and
-- only for a car this resource spawned, so a client cannot name any car on the
-- server and walk off with it.
local GRANT = GetCurrentResourceName() .. ":gg_keys"

-- qb-vehiclekeys keys the plate as its own client reads it, trimmed: the gg_look plate for a car
-- made through gg.vehicleManager (this server may still show its stock plate), else the car's own.
local function trim(text) return (tostring(text or ""):match("^%s*(.-)%s*$")) end

local function qbPlate(veh)
    local here = trim(GetVehicleNumberPlateText(veh))
    local look = Entity(veh).state.gg_look
    local want = type(look) == "table" and type(look.plate) == "string" and trim(look.plate) or ""

    if want ~= "" and want:upper() ~= here:upper() then return want end

    return here
end

local function plateText(text)
    local trimmed = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")

    return (trimmed:upper():sub(1, 8):gsub("%s+$", ""))
end

-- The plate its script gave a car (the "gg_look" bag), "" when it gave none.
local function wantedPlate(veh)
    local look = Entity(veh).state.gg_look

    return type(look) == "table" and type(look.plate) == "string" and plateText(look.plate) or ""
end

-- Whether this server sees the car's real plate: not blank, and not the stock one it had before.
local function plateLanded(veh)
    local here, want = plateText(GetVehicleNumberPlateText(veh)), wantedPlate(veh)

    return here ~= "" and (want == "" or here == want)
end

-- One row per key script the client may ask for (bridge/keys/client.lua viaServer).
local grants = {
    -- JG's entity exports return true when something changed and nil when the
    -- key was already held, the car is excluded or it failed.
    -- Asked while this server still has no plate for the car, it refuses ("vehicleUnavailable") and
    -- shows the player a "keys could not be found" popup (ticket 294), so a car with no plate is
    -- never named to it: the asking game asks by plate instead. A car it still refuses gets its key
    -- by plate, whose answer carries a code.
    -- The model stays out: before 1.1.0 giveKeys failed with one.
    ["jg-vehiclekeys"] = {
        give = function(source, veh)
            if not plateLanded(veh) then return false, "its plate has not reached the server" end
            if exports["jg-vehiclekeys"]:giveKeysToEntity(source, veh, true) then return true end
            if exports["jg-vehiclekeys"]:hasKeysForEntity(source, veh) == true then return true end

            local result = exports["jg-vehiclekeys"]:giveKeys(source, trim(GetVehicleNumberPlateText(veh)))

            if type(result) == "table" and result.success == true then return true end

            return false, type(result) == "table" and tostring(result.code) or "no answer"
        end,
        -- A key cut by plate is not tied to the car, so it goes back by plate.
        remove = function(source, veh)
            if exports["jg-vehiclekeys"]:removeKeysFromEntity(source, veh, true) == true then return true end

            local plate = trim(GetVehicleNumberPlateText(veh))

            if plate == "" then return false end

            local result = exports["jg-vehiclekeys"]:removeKeys(source, plate)
            local data = type(result) == "table" and result.success == true and result.data

            return type(data) == "table" and (tonumber(data.removed) or 0) > 0
        end,
    },

    -- Its server exports are its supported way in (its README since 1.6.0, there since 1.3.0).
    ["qb-vehiclekeys"] = {
        give = function(source, veh)
            local plate = qbPlate(veh)

            if plate == "" then return false end

            exports["qb-vehiclekeys"]:GiveKeys(source, plate)

            return exports["qb-vehiclekeys"]:HasKeys(source, plate) == true
        end,
        remove = function(source, veh)
            local plate = qbPlate(veh)

            if plate == "" then return false end

            exports["qb-vehiclekeys"]:RemoveKeys(source, plate)

            return true
        end,
    },

    ["qbx_vehiclekeys"] = {
        give = function(source, veh)
            if exports.qbx_vehiclekeys:GiveKeys(source, veh, true) then return true end

            -- Nothing given because the key was already held.
            return exports.qbx_vehiclekeys:HasKeys(source, veh) == true
        end,
        remove = function(source, veh)
            exports.qbx_vehiclekeys:RemoveKeys(source, veh, true)

            return true
        end,
    },
}

--------------------------------------------------
-- MARK: The plate, seen here
--------------------------------------------------

-- The game that owns a car gives it its plate, and this server sees it a moment later: a new car
-- reads blank here at first (every script's, ticket 294), and one with a plate of its own (the
-- "gg_look" bag) reads its stock plate; on the first car after joining, longer. A key script that
-- reads the plate here refuses the car until then, so the key waits for it, up to PLATE_WAIT_MS.
-- A car is only noted as plated once its plate is really here.
local PLATE_WAIT_MS = 6000
local plated, platedCount = {}, 0

local function plateHere(veh)
    local want = wantedPlate(veh)

    if want ~= "" and plated[veh] == want then return end

    local deadline = GetGameTimer() + PLATE_WAIT_MS

    while DoesEntityExist(veh) and not plateLanded(veh) do
        if GetGameTimer() >= deadline then return end

        Wait(100)
    end

    if want == "" or not DoesEntityExist(veh) then return end
    if platedCount >= 256 then plated, platedCount = {}, 0 end

    plated[veh] = want
    platedCount = platedCount + 1
end

local function answer(source, action, netid, keys)
    local grant = grants[keys]

    if not grant or GetResourceState(keys) ~= "started" then return false end
    if type(netid) ~= "number" then return false end

    local veh = NetworkGetEntityFromNetworkId(netid)

    if not veh or veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then return false end

    -- Giving up your own key needs no proof.
    if action == "remove" then
        local ok, done = pcall(grant.remove, source, veh)

        return ok and done == true
    end

    if action ~= "add" or not gg.vehicleManager.spawnedHere(veh) then return false end

    plateHere(veh)

    if not DoesEntityExist(veh) then return false end

    local ok, given, why = pcall(grant.give, source, veh)

    if ok and given == true then return true end

    print(("^3[gg_lib] %s: %s gave no key for the car with plate '%s': %s^0"):format(GetCurrentResourceName(), keys,
        trim(DoesEntityExist(veh) and GetVehicleNumberPlateText(veh) or ""), tostring(not ok and given or why or "refused")))

    return false
end

-- Detection can run again when a key script starts late; the answer is
-- registered once and checks what is running each time it is asked.
return function()
    if rawget(gg, "__keys_grant") then return true end

    rawset(gg, "__keys_grant", true)

    gg.callback.register(GRANT, answer)

    return true
end
