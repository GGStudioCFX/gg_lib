-- gg.vehicle: read a vehicle's whole look and state into one table and put it back.
--
--   local props = gg.vehicle.getProps(vehicle)          -- nil if the vehicle doesn't exist
--   gg.vehicle.setProps(vehicle, props, fix?, opts?)    -- true when this client owns it
--
-- Field names and value shapes are the ones FiveM garages already store (model, plate, color1,
-- modEngine, extras, tyres...), so saved rows load unchanged both ways.
-- Runs in the calling script's own Lua state: no export round trip for ~80 fields, and it keeps
-- working while gg_lib restarts. gg_lib's own tools use the same file (core/client/vehicleprops.lua).

gg.vehicle = gg.vehicle or {}

local RESOURCE = GetCurrentResourceName()

local function warn(message, ...)
    print(("^3[gg.vehicle] %s: " .. message .. "^7"):format(RESOURCE, ...))
end

-- MARK: Field tables

-- Mod slots read with GetVehicleMod and written with SetVehicleMod.
-- Front and back wheels (23, 24) are handled with their custom-tyre flags below.
local MODS = {
    { "modSpoilers", 0 }, { "modFrontBumper", 1 }, { "modRearBumper", 2 }, { "modSideSkirt", 3 },
    { "modExhaust", 4 }, { "modFrame", 5 }, { "modGrille", 6 }, { "modHood", 7 },
    { "modFender", 8 }, { "modRightFender", 9 }, { "modRoof", 10 }, { "modEngine", 11 },
    { "modBrakes", 12 }, { "modTransmission", 13 }, { "modHorns", 14 }, { "modSuspension", 15 },
    { "modArmor", 16 }, { "modNitrous", 17 },
    { "modPlateHolder", 25 }, { "modVanityPlate", 26 }, { "modTrimA", 27 }, { "modOrnaments", 28 },
    { "modDashboard", 29 }, { "modDial", 30 }, { "modDoorSpeaker", 31 }, { "modSeats", 32 },
    { "modSteeringWheel", 33 }, { "modShifterLeavers", 34 }, { "modAPlate", 35 }, { "modSpeakers", 36 },
    { "modTrunk", 37 }, { "modHydrolic", 38 }, { "modEngineBlock", 39 }, { "modAirFilter", 40 },
    { "modStruts", 41 }, { "modArchCover", 42 }, { "modAerials", 43 }, { "modTrimB", 44 },
    { "modTank", 45 }, { "modWindows", 46 }, { "modDoorR", 47 }, { "modLivery", 48 },
    { "modLightbar", 49 },
}

-- On/off slots.
local TOGGLES = {
    { "modTurbo", 18 }, { "modSmokeEnabled", 20 }, { "modHydraulics", 21 }, { "modXenon", 22 },
}

-- Rounded on the way out, floats on the way in.
local LEVELS = {
    { "bodyHealth", GetVehicleBodyHealth, SetVehicleBodyHealth },
    { "engineHealth", GetVehicleEngineHealth, SetVehicleEngineHealth },
    { "tankHealth", GetVehiclePetrolTankHealth, SetVehiclePetrolTankHealth },
    { "fuelLevel", GetVehicleFuelLevel, SetVehicleFuelLevel },
    { "oilLevel", GetVehicleOilLevel, SetVehicleOilLevel },
    { "dirtLevel", GetVehicleDirtLevel, SetVehicleDirtLevel },
}

local WINDOWS, DOORS, TYRES = 7, 5, 7   -- highest index of each
local EXTRAS = 15
local DRIFT_BUILD = 2372

local function int(value)
    value = tonumber(value)

    return value and math.floor(value + 0.5) or nil
end

-- { r, g, b } or { r =, g =, b = }, as three integers.
local function rgb(value)
    if type(value) ~= "table" and type(value) ~= "vector3" then return nil end

    local r, g, b = int(value[1] or value.r or value.x), int(value[2] or value.g or value.y), int(value[3] or value.b or value.z)

    if not (r and g and b) then return nil end

    return r, g, b
end

local function list(...)
    return { ... }
end

-- MARK: Read

-- A rolled-down window reads as broken. Roll it up to look, and back down if it was only open.
local function brokenWindows(vehicle)
    local broken = {}

    for index = 0, WINDOWS do
        if not IsVehicleWindowIntact(vehicle, index) then
            RollUpWindow(vehicle, index)

            if IsVehicleWindowIntact(vehicle, index) then
                RollDownWindow(vehicle, index)
            else
                broken[#broken + 1] = index
            end
        end
    end

    return broken
end

function gg.vehicle.getProps(vehicle)
    if type(vehicle) ~= "number" or vehicle == 0 or not DoesEntityExist(vehicle) then return nil end

    local props = {
        model          = GetEntityModel(vehicle),
        plate          = GetVehicleNumberPlateText(vehicle),
        plateIndex     = GetVehicleNumberPlateTextIndex(vehicle),
        lockState      = GetVehicleDoorLockStatus(vehicle),
        paintType1     = GetVehicleModColor_1(vehicle),
        paintType2     = GetVehicleModColor_2(vehicle),
        interiorColor  = GetVehicleInteriorColor(vehicle),
        dashboardColor = GetVehicleDashboardColour(vehicle),
        wheelWidth     = GetVehicleWheelWidth(vehicle),
        wheelSize      = GetVehicleWheelSize(vehicle),
        wheels         = GetVehicleWheelType(vehicle),
        windowTint     = GetVehicleWindowTint(vehicle),
        xenonColor     = GetVehicleXenonLightsColor(vehicle),
        neonColor      = list(GetVehicleNeonLightsColour(vehicle)),
        tyreSmokeColor = list(GetVehicleTyreSmokeColor(vehicle)),
        modSubwoofer   = GetVehicleMod(vehicle, 19),
        modFrontWheels = GetVehicleMod(vehicle, 23),
        modBackWheels  = GetVehicleMod(vehicle, 24),
        modCustomTiresF = GetVehicleModVariation(vehicle, 23),
        modCustomTiresR = GetVehicleModVariation(vehicle, 24),
        modRoofLivery  = GetVehicleRoofLivery(vehicle),
        livery         = GetVehicleLivery(vehicle),
        bulletProofTyres = GetVehicleTyresCanBurst(vehicle),
        driftTyres     = GetGameBuildNumber() >= DRIFT_BUILD and GetDriftTyresEnabled(vehicle) or false,
    }

    for index = 1, #LEVELS do
        local field = LEVELS[index]

        props[field[1]] = int(field[2](vehicle))
    end

    -- A custom paint is { r, g, b }; a stock one is its colour index.
    local primary, secondary = GetVehicleColours(vehicle)

    props.color1 = GetIsVehiclePrimaryColourCustom(vehicle) and list(GetVehicleCustomPrimaryColour(vehicle)) or primary
    props.color2 = GetIsVehicleSecondaryColourCustom(vehicle) and list(GetVehicleCustomSecondaryColour(vehicle)) or secondary
    props.pearlescentColor, props.wheelColor = GetVehicleExtraColours(vehicle)

    for index = 1, #MODS do
        local field = MODS[index]

        props[field[1]] = GetVehicleMod(vehicle, field[2])
    end

    for index = 1, #TOGGLES do
        local field = TOGGLES[index]

        props[field[1]] = IsToggleModOn(vehicle, field[2])
    end

    local neons = {}

    for index = 0, 3 do neons[index + 1] = IsVehicleNeonLightEnabled(vehicle, index) end

    props.neonEnabled = neons

    -- 0 = on, 1 = off, only for extras the model has.
    local extras = {}

    for id = 1, EXTRAS do
        if DoesExtraExist(vehicle, id) then extras[id] = IsVehicleExtraTurnedOn(vehicle, id) and 0 or 1 end
    end

    props.extras = extras

    local doors = {}

    for index = 0, DOORS do
        if IsVehicleDoorDamaged(vehicle, index) then doors[#doors + 1] = index end
    end

    -- 1 = burst, 2 = down to the rim, 3 = wheel off.
    local tyres = {}

    for index = 0, TYRES do
        if IsVehicleTyreBurst(vehicle, index, false) then
            tyres[index] = IsVehicleWheelBrokenOff(vehicle, index) and 3 or (IsVehicleTyreBurst(vehicle, index, true) and 2 or 1)
        end
    end

    props.windows = brokenWindows(vehicle)
    props.doors = doors
    props.tyres = tyres

    return props
end

-- MARK: Write

-- An extra that changes state makes GTA repair the car, so extras go first and only where they differ.
local function applyExtras(vehicle, extras)
    for key, state in pairs(extras) do
        local id = tonumber(key) -- Lua 5.5 (Enhanced) refuses writes to a loop's own variable

        if id and DoesExtraExist(vehicle, id) then
            local on = state == 0 or state == true

            if IsVehicleExtraTurnedOn(vehicle, id) ~= on then SetVehicleExtra(vehicle, id, not on) end
        end
    end
end

local function applyPaint(vehicle, props)
    local primary, secondary = GetVehicleColours(vehicle)
    local color1, color2 = props.color1, props.color2

    if color1 ~= nil then
        if type(color1) == "table" or type(color1) == "vector3" then
            local r, g, b = rgb(color1)

            if r then
                if props.paintType1 then SetVehicleModColor_1(vehicle, int(props.paintType1), 0, int(props.pearlescentColor) or 0) end

                SetVehicleCustomPrimaryColour(vehicle, r, g, b)
            end
        elseif int(color1) then
            primary = int(color1)
            ClearVehicleCustomPrimaryColour(vehicle)
            SetVehicleColours(vehicle, primary, secondary)
        end
    end

    if color2 ~= nil then
        if type(color2) == "table" or type(color2) == "vector3" then
            local r, g, b = rgb(color2)

            if r then
                if props.paintType2 then SetVehicleModColor_2(vehicle, int(props.paintType2), 0) end

                SetVehicleCustomSecondaryColour(vehicle, r, g, b)
            end
        elseif int(color2) then
            ClearVehicleCustomSecondaryColour(vehicle)
            SetVehicleColours(vehicle, primary, int(color2))
        end
    end

    if props.pearlescentColor ~= nil or props.wheelColor ~= nil then
        local pearl, wheel = GetVehicleExtraColours(vehicle)

        SetVehicleExtraColours(vehicle, int(props.pearlescentColor) or pearl, int(props.wheelColor) or wheel)
    end

    if int(props.interiorColor) then SetVehicleInteriorColor(vehicle, int(props.interiorColor)) end
    if int(props.dashboardColor) then SetVehicleDashboardColor(vehicle, int(props.dashboardColor)) end
    if int(props.windowTint) then SetVehicleWindowTint(vehicle, int(props.windowTint)) end
end

local function applyLights(vehicle, props)
    if type(props.neonEnabled) == "table" then
        for index = 1, 4 do
            local on = props.neonEnabled[index]

            if on ~= nil then SetVehicleNeonLightEnabled(vehicle, index - 1, on == true or on == 1) end
        end
    end

    local r, g, b = rgb(props.neonColor)

    if r then SetVehicleNeonLightsColour(vehicle, r, g, b) end

    if props.modSmokeEnabled ~= nil then ToggleVehicleMod(vehicle, 20, props.modSmokeEnabled == true or props.modSmokeEnabled == 1) end

    r, g, b = rgb(props.tyreSmokeColor)

    if r then SetVehicleTyreSmokeColor(vehicle, r, g, b) end
end

local function applyMods(vehicle, props)
    for index = 1, #MODS do
        local field = MODS[index]
        local value = int(props[field[1]])

        if value then SetVehicleMod(vehicle, field[2], value, false) end
    end

    for index = 1, #TOGGLES do
        local field = TOGGLES[index]
        local value = props[field[1]]

        -- modSmokeEnabled went in with the smoke colour.
        if value ~= nil and field[2] ~= 20 then ToggleVehicleMod(vehicle, field[2], value == true or value == 1) end
    end

    -- Read as a mod index (-1 = none), but slot 19 is an on/off slot.
    local sub = props.modSubwoofer

    if sub ~= nil then ToggleVehicleMod(vehicle, 19, sub == true or (type(sub) == "number" and sub >= 0)) end

    if int(props.xenonColor) then SetVehicleXenonLightsColor(vehicle, int(props.xenonColor)) end

    -- Wheel type before the wheels, the wheels before their size.
    if int(props.wheels) then SetVehicleWheelType(vehicle, int(props.wheels)) end
    if int(props.modFrontWheels) then SetVehicleMod(vehicle, 23, int(props.modFrontWheels), props.modCustomTiresF == true) end
    if int(props.modBackWheels) then SetVehicleMod(vehicle, 24, int(props.modBackWheels), props.modCustomTiresR == true) end
    if tonumber(props.wheelSize) then SetVehicleWheelSize(vehicle, tonumber(props.wheelSize) + 0.0) end
    if tonumber(props.wheelWidth) then SetVehicleWheelWidth(vehicle, tonumber(props.wheelWidth) + 0.0) end

    if int(props.modRoofLivery) then SetVehicleRoofLivery(vehicle, int(props.modRoofLivery)) end
    if int(props.livery) then SetVehicleLivery(vehicle, int(props.livery)) end
end

local function applyDamage(vehicle, props)
    if type(props.windows) == "table" then
        for _, index in pairs(props.windows) do
            if int(index) then RemoveVehicleWindow(vehicle, int(index)) end
        end
    end

    if type(props.doors) == "table" then
        for _, index in pairs(props.doors) do
            if int(index) then SetVehicleDoorBroken(vehicle, int(index), true) end
        end
    end

    if type(props.tyres) == "table" then
        for key, value in pairs(props.tyres) do
            local index, state = tonumber(key), tonumber(value)

            if index and state == 3 then
                BreakOffVehicleWheel(vehicle, index, false, true, true, false)
            elseif index and (state == 1 or state == 2) then
                SetVehicleTyreBurst(vehicle, index, state == 2, 1000.0)
            end
        end
    end
end

-- fix: repair the vehicle after the look is on (saved damage is skipped).
-- opts.lockState: also set the door lock from props.lockState. Off unless the
-- `gg:setLockState` convar is on, since a garage or key script usually owns the locks.
function gg.vehicle.setProps(vehicle, props, fix, opts)
    if type(vehicle) ~= "number" or vehicle == 0 or not DoesEntityExist(vehicle) then
        warn("setProps: vehicle %s does not exist", tostring(vehicle))
        return false
    end

    if type(props) ~= "table" then
        warn("setProps: props must be a table, got %s", type(props))
        return false
    end

    SetVehicleModKit(vehicle, 0)

    if type(props.extras) == "table" then applyExtras(vehicle, props.extras) end

    if props.plate ~= nil then SetVehicleNumberPlateText(vehicle, tostring(props.plate)) end
    if int(props.plateIndex) then SetVehicleNumberPlateTextIndex(vehicle, int(props.plateIndex)) end

    local lock = nil

    if type(opts) == "table" then lock = opts.lockState end
    if lock == nil then lock = GetConvarBool and GetConvarBool("gg:setLockState", false) or false end
    if lock and int(props.lockState) then SetVehicleDoorsLocked(vehicle, int(props.lockState)) end

    for index = 1, #LEVELS do
        local field = LEVELS[index]
        local value = tonumber(props[field[1]])

        if value then field[3](vehicle, value + 0.0) end
    end

    applyPaint(vehicle, props)
    applyLights(vehicle, props)
    applyMods(vehicle, props)

    if props.bulletProofTyres ~= nil then SetVehicleTyresCanBurst(vehicle, props.bulletProofTyres == true) end

    if props.driftTyres ~= nil and GetGameBuildNumber() >= DRIFT_BUILD then
        SetDriftTyresEnabled(vehicle, props.driftTyres == true)
    end

    if fix then
        SetVehicleFixed(vehicle)
    else
        applyDamage(vehicle, props)
    end

    -- Only the owner's changes reach other players.
    return not NetworkGetEntityIsNetworked(vehicle) or NetworkGetEntityOwner(vehicle) == PlayerId()
end
