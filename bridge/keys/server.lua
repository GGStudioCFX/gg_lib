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

-- One row per key script the client may ask for (bridge/keys/client.lua viaServer).
local grants = {
    -- JG's entity exports return true when something changed and nil when the
    -- key was already held, the car is excluded or it failed.
    ["jg-vehiclekeys"] = {
        give = function(source, veh)
            if exports["jg-vehiclekeys"]:giveKeysToEntity(source, veh, true) then return true end

            return exports["jg-vehiclekeys"]:hasKeysForEntity(source, veh) == true
        end,
        -- Nothing taken back (a key cut by plate is not tied to the car): the asking game then
        -- takes it back by plate.
        remove = function(source, veh)
            return exports["jg-vehiclekeys"]:removeKeysFromEntity(source, veh, true) == true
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

-- A car made through gg.vehicleManager gets its plate from the game that owns it (the "gg_look"
-- bag), and this server sees that plate a moment after that game does: on the first car after
-- joining, longer. A key script that reads the plate here refuses the car until then, so the key
-- waits for it, up to PLATE_WAIT_MS, once per car.
local PLATE_WAIT_MS = 3000
local plated, platedCount = {}, 0

local function plateText(text)
    local trimmed = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")

    return (trimmed:upper():sub(1, 8):gsub("%s+$", ""))
end

local function plateHere(veh)
    local look = Entity(veh).state.gg_look

    if type(look) ~= "table" or type(look.plate) ~= "string" then return end

    local want = plateText(look.plate)

    if want == "" or plated[veh] == want then return end

    local deadline = GetGameTimer() + PLATE_WAIT_MS

    while DoesEntityExist(veh) and plateText(GetVehicleNumberPlateText(veh)) ~= want and GetGameTimer() < deadline do
        Wait(100)
    end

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

    local ok, given = pcall(grant.give, source, veh)

    return ok and given == true
end

-- Detection can run again when a key script starts late; the answer is
-- registered once and checks what is running each time it is asked.
return function()
    if rawget(gg, "__keys_grant") then return true end

    rawset(gg, "__keys_grant", true)

    gg.callback.register(GRANT, answer)

    return true
end
