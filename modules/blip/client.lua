gg.blip = gg.blip or {}

local activeBlips = {}
local blipCounter = 1
local Waypoints = {}

gg.blip.createBlip = function(data)
        local id = blipCounter
        if activeBlips[id] then
            while not activeBlips[id] do
                blipCounter = blipCounter + 1
                id = blipCounter
                Wait(10)
            end
        end
        activeBlips[id] = gg.cleanup.track(AddBlipForCoord(data.coords), "blip")
        SetBlipAsShortRange(activeBlips[id], true)
        SetBlipSprite(activeBlips[id], data.sprite)
        SetBlipColour(activeBlips[id], data.color or 1)
        SetBlipScale(activeBlips[id], data.scale or 0.7)
        SetBlipDisplay(activeBlips[id], (data.disp or 6))
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentString(tostring(data.name))
        EndTextCommandSetBlipName(activeBlips[id])
        if data.job then gg.blip.job(activeBlips[id], data.name, data.jobHeading) end
    return id
end

gg.blip.createRadiusBlip = function(data, b_id)
    local id = b_id
    if activeBlips[id] then
        while not activeBlips[id] do
            blipCounter = blipCounter + 1
            id = blipCounter
            Wait(10)
        end
    end
    activeBlips[id] = gg.cleanup.track(AddBlipForRadius(data.coords.x, data.coords.y, data.coords.z or 0.0, data.radius), "blip")

    SetBlipColour(activeBlips[id], data.color or 5)
    SetBlipAlpha(activeBlips[id], 150) -- must be 0–255 int, not 0.0–1.0
    return id
end

gg.blip.createFadingBlip = function(data, duration)
        local id = blipCounter
        activeBlips[id] = gg.cleanup.track(AddBlipForCoord(data.coords), "blip")
        SetBlipAsShortRange(blip, true)
        SetBlipSprite(blip, data.sprite or 106)
        SetBlipColour(blip, data.color or 5)
        SetBlipScale(blip, data.scale or 0.7)
        SetBlipDisplay(blip, (data.disp or 6))
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentString(tostring(data.name))
        EndTextCommandSetBlipName(blip)
        blipCounter = blipCounter + 1
    return id
end

-- MARK: Vehicle blips
-- A job vehicle's blip goes from the minimap and the big map while the player sits in that vehicle, and comes back when
-- they get out (Sag 12-19: "if you're inside the vehicle, I don't think we'll show it on the on your radar as well").
-- One gg.cache.on("vehicle") listener for all of this script's vehicle blips (gg.cache's one watcher, 200 ms), only
-- while one exists.
local vehicleBlips = {}   -- blip handle -> { vehicle = entity, display = its display when shown }
local vehicleWatch = nil

local function forgetVehicleBlip(handle)
    if not vehicleBlips[handle] then return end

    vehicleBlips[handle] = nil

    if vehicleWatch and not next(vehicleBlips) then
        vehicleWatch:remove()
        vehicleWatch = nil
    end
end

local function showVehicleBlip(handle, entry, inside)
    if not DoesBlipExist(handle) then return end

    SetBlipDisplay(handle, inside and 0 or entry.display)
end

local function sitIn(vehicle)
    for handle, entry in pairs(vehicleBlips) do
        -- A blip removed some other way (RemoveBlip, its vehicle gone) is let go here.
        if DoesBlipExist(handle) then
            showVehicleBlip(handle, entry, vehicle ~= false and vehicle ~= nil and vehicle == entry.vehicle)
        else
            forgetVehicleBlip(handle)
        end
    end
end

local function watchVehicles()
    if vehicleWatch or not next(vehicleBlips) then return end

    vehicleWatch = gg.cache.on("vehicle", function(vehicle)
        sitIn(vehicle)
    end)
end

-- A blip a script made itself on a vehicle (AddBlipForEntity) gets the same: hidden while the player sits in it.
-- display: its SetBlipDisplay when shown (default 2, the game's own for an entity blip).
gg.blip.hideInside = function(handle, vehicle, display)
    if not handle or not DoesBlipExist(handle) or not vehicle then return false end

    vehicleBlips[handle] = { vehicle = vehicle, display = tonumber(display) or 2 }

    showVehicleBlip(handle, vehicleBlips[handle], gg.cache.vehicle == vehicle)
    watchVehicles()

    return true
end

gg.blip.createVehicleBlip = function(veh, data)
    local id = data.id
    activeBlips[id] = gg.cleanup.track(AddBlipForEntity(veh), "blip")
    SetBlipAsShortRange(activeBlips[id], true)
    SetBlipSprite(activeBlips[id], data.sprite)
    SetBlipColour(activeBlips[id], data.color or 1)
    SetBlipScale(activeBlips[id], data.scale or 0.7)
    SetBlipDisplay(activeBlips[id], data.display or 6)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentString(tostring(data.name))
    EndTextCommandSetBlipName(activeBlips[id])

    -- data.inside = true keeps it on the map with the player in the seat.
    if data.inside ~= true then
        vehicleBlips[activeBlips[id]] = { vehicle = veh, display = data.display or 6 }

        showVehicleBlip(activeBlips[id], vehicleBlips[activeBlips[id]], gg.cache.vehicle == veh)
        watchVehicles()
    end

    return id
end

gg.blip.deleteBlip = function(id)
        if activeBlips[id] then
            gg.cleanup.forget(activeBlips[id], "blip")
            gg.blip.forgetJob(activeBlips[id])
            forgetVehicleBlip(activeBlips[id])

            RemoveBlip(activeBlips[id])
            activeBlips[id] = nil
        end
    return false
end

-- color: { blip_color, route_color } and, since 12-23, sprite and scale: what is there to do (Sag: "whenever we do
-- waypoints, it should have like a blip at that point resembling what the task would be"). Without a sprite it is the
-- game's own dot, as before.
gg.blip.CreateWaypoint = function(id, coords, color, name)
    if Waypoints[id] then
        return false
    end

    Waypoints[id] = gg.cleanup.track(AddBlipForCoord(coords.x, coords.y, coords.z), "blip")
    if tonumber(color.sprite) then SetBlipSprite(Waypoints[id], math.floor(tonumber(color.sprite))) end
    if tonumber(color.scale) then SetBlipScale(Waypoints[id], color.scale + 0.0) end

    SetBlipColour(Waypoints[id], color.blip_color)
    SetBlipRoute(Waypoints[id], true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentString(tostring(name or ""))
    EndTextCommandSetBlipName(Waypoints[id])
    SetBlipRouteColour(Waypoints[id], color.route_color)

    return true
end

gg.blip.DeleteWaypoint = function(id)
    if not Waypoints[id] then
        return false
    end

    gg.cleanup.forget(Waypoints[id], "blip")

    RemoveBlip(Waypoints[id] )
    Waypoints[id]  = nil

    return true
end

-- MARK: Job blips

-- A GG job's own places (its depot, terminal, yards) sit under one heading in the pause map legend:
-- Jobs, then Bus Driver, Garbage Collector... The game names legend slots 12-133 from the text
-- entry BLIP_CAT_<n>; gg_lib's Job Blips page sets the heading name and slot (121 by default).
-- Each job's own General settings say whether its blips go under it (heading = false keeps them
-- out); a blip outside the heading takes gg_lib's Name Prefix when that is on (off by default).
-- Only blips marked here change: every other blip on the server keeps its own category.
local JOB_SLOT = 121
local jobBlips = {} -- blip handle -> { name = its name without a prefix, heading = bool }
local jobWatching = false

local function jobSetting(path, fallback)
    local get = settings and settings.generic and settings.generic.get
    local ok, value = pcall(get or function() end, path)

    if not ok or value == nil then return fallback end

    return value
end

local function jobSlot()
    local slot = math.floor(tonumber(jobSetting("job_blips.slot", JOB_SLOT)) or JOB_SLOT)

    if slot < 12 or slot > 133 then slot = JOB_SLOT end

    return slot
end

local function applyJob(handle, entry)
    local label = entry.name

    if entry.heading ~= false then
        local slot = jobSlot()
        local heading = jobSetting("job_blips.heading", "Jobs")

        if type(heading) ~= "string" or heading == "" then heading = "Jobs" end

        AddTextEntry(("BLIP_CAT_%d"):format(slot), heading)
        SetBlipCategory(handle, slot)
    else
        SetBlipCategory(handle, 1)

        local prefix = jobSetting("job_blips.prefix", false) and jobSetting("job_blips.prefix_text", "Job:") or ""

        if type(prefix) == "string" and prefix ~= "" and label ~= "" then label = prefix .. " " .. label end
    end

    BeginTextCommandSetBlipName("STRING")
    AddTextComponentSubstringPlayerName(label)
    EndTextCommandSetBlipName(handle)
end

local function watchJobSettings()
    if jobWatching then return end

    local onChange = settings and settings.generic and settings.generic.onChange

    if not onChange then return end

    jobWatching = true

    onChange(function(changed)
        for _, path in ipairs(changed or {}) do
            if tostring(path):find("^job_blips%.") then
                for handle, entry in pairs(jobBlips) do
                    if DoesBlipExist(handle) then applyJob(handle, entry) else jobBlips[handle] = nil end
                end

                return
            end
        end
    end)
end

-- Marks a blip as one of a GG job's places and names it. heading = false keeps it out of the Jobs
-- heading (the job's own setting). Returns the handle.
gg.blip.job = function(handle, name, heading)
    if not handle or handle == 0 or not DoesBlipExist(handle) then return handle end

    local entry = { name = tostring(name or ""), heading = heading ~= false }

    jobBlips[handle] = entry
    watchJobSettings()
    applyJob(handle, entry)

    return handle
end

-- Call before removing a job blip yourself (gg.blip.deleteBlip does it).
gg.blip.forgetJob = function(handle)
    if handle then jobBlips[handle] = nil end
end
