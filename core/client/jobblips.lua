-- MARK: Jobs heading for other scripts

-- exports.gg_lib:jobBlip(blip, name, heading) puts any script's blip under the same Jobs heading
-- GG jobs use (gg.blip.job in modules/blip/client.lua), named from gg_lib's Job Blips page and
-- kept current when an owner changes it. heading = false names it with the prefix instead.
-- Returns the blip.

local SLOT = 121
local marked = {} -- blip handle -> { name, heading }

local function value(path, fallback)
    local held = GenericStore and GenericStore.current and GenericStore.current()
    local got = held and held.values and held.values[path]

    if got == nil then return fallback end

    return got
end

local function slot()
    local n = math.floor(tonumber(value("job_blips.slot", SLOT)) or SLOT)

    if n < 12 or n > 133 then n = SLOT end

    return n
end

local function apply(handle, entry)
    local label = entry.name

    if entry.heading ~= false then
        local heading = value("job_blips.heading", "Jobs")

        if type(heading) ~= "string" or heading == "" then heading = "Jobs" end

        AddTextEntry(("BLIP_CAT_%d"):format(slot()), heading)
        SetBlipCategory(handle, slot())
    else
        SetBlipCategory(handle, 1)

        local prefix = value("job_blips.prefix", false) and value("job_blips.prefix_text", "Job:") or ""

        if type(prefix) == "string" and prefix ~= "" and label ~= "" then label = prefix .. " " .. label end
    end

    BeginTextCommandSetBlipName("STRING")
    AddTextComponentSubstringPlayerName(label)
    EndTextCommandSetBlipName(handle)
end

local function reapply()
    for handle, entry in pairs(marked) do
        if DoesBlipExist(handle) then apply(handle, entry) else marked[handle] = nil end
    end
end

exports("jobBlip", function(handle, name, heading)
    handle = tonumber(handle)

    if not handle or handle == 0 or not DoesBlipExist(handle) then return handle end

    local entry = { name = tostring(name or ""), heading = heading ~= false }

    marked[handle] = entry
    apply(handle, entry)

    return handle
end)

-- The owner changed the Job Blips page: rename and move every blip marked here (after generic.lua
-- has taken the change in).
RegisterNetEvent("gg_lib:generic:sync", function(payload)
    if type(payload) ~= "table" or type(payload.values) ~= "table" then return end

    for path in pairs(payload.values) do
        if tostring(path):find("^job_blips%.") then
            SetTimeout(0, reapply)
            return
        end
    end
end)

if GenericStore and GenericStore.onReady then GenericStore.onReady(function() reapply() end) end
