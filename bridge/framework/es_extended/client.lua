gg.framework = gg.framework or {}

local ESX = exports.es_extended:getSharedObject()
local PlayerData = ESX.GetPlayerData()

gg.framework.getItemTable = function(item)
    if not item then return exports.ox_inventory:Items() end
    local itemData = exports.ox_inventory:Items(item)
    return itemData or item
end

gg.framework.GetPlayerGroupInfo = function()
    local jobInfo = {
        name = PlayerData.job.name,
        grade = PlayerData.job.grade,
        label = PlayerData.job.label
    }
    return jobInfo
end

local cachedVehicles = nil
local cachedAt = 0
local cacheDuration = 600000    -- 10 Minutes until able to refresh

gg.framework.ValidateVehicleHash = function(modelHash)
    if not modelHash then return 0 end

    if not cachedVehicles or (GetGameTimer() - cachedAt) > cacheDuration then
        -- Only a list is kept. A failed or busy ask (nil, code) keeps the last list and asks again
        -- on the next call, so one lost answer can't leave an empty list for 10 minutes.
        local list = GGCallback.await(("%s:server:retrieveVehicleList"):format(GetCurrentResourceName()))

        if type(list) == "table" then
            cachedVehicles, cachedAt = list, GetGameTimer()
        end
    end

    for _, vehicle in pairs(cachedVehicles or {}) do
        if joaat(vehicle.model) == modelHash then
            return vehicle.model
        end
    end

    return false
end

AddEventHandler('esx:onPlayerSpawn', function(noAnim)
    TriggerEvent(GetCurrentResourceName()..':client:OnPlayerLoaded')
    TriggerEvent(GetCurrentResourceName()..':client:onResourceStart')
end)

RegisterNetEvent('esx:setJob', function(job)
    PlayerData.job = job
end)

RegisterNetEvent('esx:playerLoaded', function()
    PlayerData = ESX.GetPlayerData()
    -- the server's half fires :server:OnPlayerLoaded itself (esx:playerLoaded); sent from here it was never a net
    -- event, so the server logged "was not safe for net" on every load
end)
