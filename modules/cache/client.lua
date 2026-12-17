-- gg.cache: the player's ped, ids, vehicle, seat and weapon, read when you ask.
-- Each field holds the live value, and gg.cache.on runs code when one changes:
--
--   gg.cache.ped  gg.cache.playerId  gg.cache.serverId  gg.cache.vehicle  gg.cache.seat
--   gg.cache.weapon  gg.cache.coords  gg.cache.resource  gg.cache.game
--   local handle = gg.cache.on("vehicle", function(new, old) end)   handle:remove()
--
-- No thread polls these. A read calls the native the first time in a frame and
-- keeps the answer for the rest of that frame, so a hot loop reading
-- gg.cache.ped a hundred times pays for one PlayerPedId(). One watcher thread
-- runs only while something listens with gg.cache.on, and it only reads the
-- keys someone listens to. playerId and serverId never change, so they are read
-- once. Listeners live in this script's Lua state only and go when it stops.

local RESOURCE = GetCurrentResourceName()

local WATCH_MS = 200   -- how often the watcher compares the keys someone listens to

local cache = gg.cache or {}

gg.cache = cache

-- MARK: Readers

local stamp, value = {}, {}   -- key -> frame it was read in, and what it read
local epoch = 0               -- gg.cache.refresh() bumps it so this frame reads again

local function frame()
    return GetFrameCount() + epoch
end

local readers = {}

function readers.ped()
    return PlayerPedId()
end

-- Seat search starts at the seat the player had last time, then the driver.
local lastSeat = false

function readers.vehicle()
    local vehicle = GetVehiclePedIsIn(cache.ped, false)

    if vehicle == nil or vehicle == 0 then return false end

    return vehicle
end

function readers.seat()
    local vehicle = cache.vehicle

    if not vehicle then
        lastSeat = false

        return false
    end

    local ped = cache.ped

    if lastSeat and GetPedInVehicleSeat(vehicle, lastSeat) == ped then return lastSeat end

    for seat = -1, GetVehicleMaxNumberOfPassengers(vehicle) - 1 do
        if GetPedInVehicleSeat(vehicle, seat) == ped then
            lastSeat = seat

            return seat
        end
    end

    lastSeat = false

    return false
end

function readers.weapon()
    local armed, weapon = GetCurrentPedWeapon(cache.ped, true)

    if armed and weapon and weapon ~= 0 then return weapon end

    return false
end

function readers.coords()
    return GetEntityCoords(cache.ped)
end

-- Read once, then kept for good. serverId waits for a real id before it sticks.
local fixed = {}

function fixed.playerId()
    return PlayerId(), true
end

function fixed.serverId()
    local id = GetPlayerServerId(PlayerId())

    return id, id ~= nil and id > 0
end

local function read(key)
    local reader = readers[key]

    if reader then
        local now = frame()

        if stamp[key] == now then return value[key] end

        local result = reader()

        stamp[key], value[key] = now, result

        return result
    end

    reader = fixed[key]

    if reader then
        local result, final = reader()

        if final then rawset(cache, key, result) end

        return result
    end

    return nil
end

local LIVE = { ped = true, vehicle = true, seat = true, weapon = true, coords = true, playerId = true, serverId = true }

local warnedWrite = {}

setmetatable(cache, {
    __index = function(_, key)
        return read(key)
    end,

    -- A live key is the game's to say. Writing one would freeze it for good.
    __newindex = function(self, key, new)
        if LIVE[key] then
            if not warnedWrite[key] then
                warnedWrite[key] = true
                print(("^3[gg.cache] %s: gg.cache.%s is read from the game and can't be set; the write was ignored^7"):format(RESOURCE, key))
            end

            return
        end

        rawset(self, key, new)
    end,
})

rawset(cache, "resource", RESOURCE)
rawset(cache, "game", type(GetGameName) == "function" and GetGameName() or "fivem")

-- Reads every key fresh, even again in this frame. Only needed right after you
-- change the player's ped or vehicle yourself and read it back the same frame.
rawset(cache, "refresh", function()
    epoch = epoch + 1
end)

-- MARK: Listeners

-- The order changes fire in: the ped first, then the vehicle before its seat.
local WATCHED = { "ped", "vehicle", "seat", "weapon" }
local WATCHABLE = { ped = true, vehicle = true, seat = true, weapon = true }

local listeners = {}   -- key -> array of handles
local slot = {}        -- handle -> its index in listeners[key]
local seen = {}        -- key -> last value the watcher passed on
local total = 0
local watching = false

local firing, firingN = {}, 0   -- scratch: the listeners of one change

for _, key in ipairs(WATCHED) do listeners[key] = {} end

local function failed(err)
    return debug.traceback(tostring(err), 2)
end

local Listener = {}
Listener.__index = Listener

function Listener:remove()
    local index = slot[self]

    if not index then return end

    local list = listeners[self.key]
    local count = #list
    local last = list[count]

    list[index] = last
    slot[last] = index
    list[count] = nil
    slot[self] = nil

    total = total - 1
end

function Listener:isActive()
    return slot[self] ~= nil
end

local function changed(key, new, old)
    local list = listeners[key]
    local count = #list

    -- A listener may add or remove listeners; work from a copy of the list.
    for i = 1, count do firing[i] = list[i] end
    for i = count + 1, firingN do firing[i] = nil end

    firingN = count

    for i = 1, count do
        local handle = firing[i]

        if slot[handle] then
            local ok, err = xpcall(handle.fn, failed, new, old)

            if not ok then
                print(("^1[gg.cache] %s: a gg.cache.on('%s') listener failed^7\n%s"):format(RESOURCE, key, err))
            end
        end
    end
end

local function watch()
    -- The ped is 0 for a moment while the player's model changes. Wait it out
    -- instead of telling every listener the player has no ped.
    if read("ped") == 0 then return end

    for i = 1, #WATCHED do
        local key = WATCHED[i]

        if #listeners[key] > 0 then
            local new = read(key)
            local old = seen[key]

            if new ~= old then
                seen[key] = new
                changed(key, new, old)
            end
        end
    end
end

local function wake()
    if watching then return end

    watching = true

    CreateThread(function()
        while total > 0 do
            Wait(WATCH_MS)

            if total > 0 then watch() end
        end

        for i = 1, firingN do firing[i] = nil end

        firingN = 0
        watching = false
    end)
end

-- fn(new, old) runs when the key changes. Returns a handle with :remove().
rawset(cache, "on", function(key, fn)
    if not WATCHABLE[key] then
        print(("^3[gg.cache] %s: gg.cache.on can watch ped, vehicle, seat or weapon, not '%s'^7"):format(RESOURCE, tostring(key)))

        return nil
    end

    if type(fn) ~= "function" then
        print(("^3[gg.cache] %s: gg.cache.on('%s') needs a function^7"):format(RESOURCE, key))

        return nil
    end

    local list = listeners[key]

    -- The first listener on a key starts from what it is now, so nothing fires for the past.
    if #list == 0 then seen[key] = read(key) end

    local handle = setmetatable({ key = key, fn = fn }, Listener)

    list[#list + 1] = handle
    slot[handle] = #list
    total = total + 1

    wake()

    return handle
end)

-- Removes every listener of this script.
rawset(cache, "clear", function()
    for i = 1, #WATCHED do
        local list = listeners[WATCHED[i]]

        for j = #list, 1, -1 do list[j]:remove() end
    end

    for key in pairs(stamp) do stamp[key], value[key] = nil, nil end
end)

AddEventHandler("onResourceStop", function(resource)
    if resource == RESOURCE then cache.clear() end
end)
