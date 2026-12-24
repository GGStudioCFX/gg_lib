CityHall = CityHall or {}

--------------------------------------------------
-- MARK: City Hall on the player's side
--------------------------------------------------

-- The app (app.lua) and the clerks (clerk.lua) show the same list and send the same few actions through here.

CityHall.route = nil -- what the GPS leads to, by its id

local listed = {} -- [id] = the row the server last sent

local function say(key, ...) return lang:get(key, ...) end

function CityHall.Notify(message, status)
    if message then gg.display.notify({ msg = message, status = status or "error" }) end
end

local function hold(result)
    if type(result.listings) ~= "table" then return end

    listed = {}

    for _, row in ipairs(result.listings) do listed[row.id] = row end
end

local function server(name, data, from)
    data = data or {}
    data.from = from

    local result = gg.callback.await("gg_cityhall:server:" .. name, data)

    if type(result) ~= "table" then return { ok = false, error = say("default_error") } end

    hold(result)

    return result
end

--------------------------------------------------
-- MARK: GPS
--------------------------------------------------

local ARRIVED = 30.0
local routeBlip

function CityHall.ClearRoute()
    if routeBlip and DoesBlipExist(routeBlip) then RemoveBlip(routeBlip) end

    local had = CityHall.route

    routeBlip, CityHall.route = nil, nil

    if had then CityHall.Push("route", { id = false }) end
end

local function setRoute(id)
    local row = listed[id]

    CityHall.ClearRoute()

    if not row then return { ok = true, route = false } end

    local at = vector3(row.x + 0.0, row.y + 0.0, row.z + 0.0)
    local blip = AddBlipForCoord(at.x, at.y, at.z)

    SetBlipSprite(blip, 162)
    SetBlipColour(blip, 5)
    SetBlipScale(blip, 0.7)
    SetBlipRoute(blip, true)
    SetBlipRouteColour(blip, 5)
    BeginTextCommandSetBlipName("STRING")
    AddTextComponentSubstringPlayerName(row.label)
    EndTextCommandSetBlipName(blip)

    routeBlip, CityHall.route = blip, row.id

    CreateThread(function()
        while routeBlip == blip do
            if #(GetEntityCoords(PlayerPedId()) - at) < ARRIVED then return CityHall.ClearRoute() end

            Wait(1000)
        end
    end)

    CityHall.Push("route", { id = row.id })

    return { ok = true, route = row.id }
end

local function distanceTo(id)
    local row = listed[id]

    if not row then return { ok = false } end

    local here = GetEntityCoords(PlayerPedId())
    local road = CalculateTravelDistanceBetweenPoints(here.x, here.y, here.z, row.x + 0.0, row.y + 0.0, row.z + 0.0)

    -- 100000 is the game's answer for no road between the two.
    return { ok = true, straight = math.floor(#(here.xy - vector2(row.x, row.y))), road = road > 0 and road < 100000 and math.floor(road) or false }
end

--------------------------------------------------
-- MARK: Actions
--------------------------------------------------

local function tenth(value) return math.floor(value * 10 + 0.5) / 10 end

local ACTIONS = {
    boot = function(_, from)
        local result = server("boot", {}, from)

        if not result.ok then return result end

        local here = GetEntityCoords(PlayerPedId())

        result.here  = { x = tenth(here.x), y = tenth(here.y), heading = tenth(GetEntityHeading(PlayerPedId())) }
        result.route = CityHall.route or false
        result.constants = {
            theme         = schema.accent(),
            strings       = lang.strings,
            units         = settings.generic.get("general.unit_system"),
            currency      = settings.generic.get("general.currency_type"),
            number_format = settings.generic.get("general.number_format"),
        }

        return result
    end,

    take_job    = function(data, from) return server("take_job", { id = data.id }, from) end,
    quit_job    = function(_, from) return server("quit_job", {}, from) end,
    crew        = function() return server("crew") end,
    crew_action = function(data) return server("crew_action", { action = data.action, id = data.id, group = data.group }) end,
    gps         = function(data) return setRoute(data.id) end,
    distance    = function(data) return distanceTo(data.id) end,
}

CityHall.ACTIONS = { "boot", "take_job", "quit_job", "crew", "crew_action", "gps", "distance" }

--- Runs one action for the app or the clerk.
function CityHall.Run(name, data, from)
    if not cfg.general.enabled then return { ok = false } end

    local ok, result = pcall(ACTIONS[name], type(data) == "table" and data or {}, from)

    if ok then return result end

    gg.print.error(("City Hall could not run %s: %s"):format(name, tostring(result)))

    return { ok = false, error = say("default_error") }
end

--------------------------------------------------
-- MARK: Changes from elsewhere
--------------------------------------------------

local asking = false

-- The group is shared with every GG job, so any of them can change it.
local function refreshCrew()
    if asking or not CityHall.IsAppOpen() then return end

    asking = true

    SetTimeout(250, function()
        asking = false

        local result = CityHall.Run("crew")

        if result.ok then CityHall.Push("crew", result.crew) end
    end)
end

local function stale() CityHall.Push("stale", {}) end

RegisterNetEvent("gg_cityhall:client:crew", refreshCrew)
RegisterNetEvent("gg_lib:group:sync", function(kind) if kind == "gg_jobs" then refreshCrew() end end)
RegisterNetEvent("gg_jobs:invite", refreshCrew)
RegisterNetEvent("gg_jobs:kicked", refreshCrew)

RegisterNetEvent("QBCore:Client:OnJobUpdate", stale)
RegisterNetEvent("esx:setJob", stale)

settings.onChange(function()
    if not cfg.general.enabled then CityHall.ClearRoute() end

    stale()
end)
settings.generic.onChange(stale)

AddEventHandler("onResourceStop", function(resource)
    if resource == GetCurrentResourceName() then CityHall.ClearRoute() end
end)
