-- gg.points: spots in the world that run your code when the player comes within
-- a distance of them:
--
--   local point = gg.points.new({ coords = vec3(..), distance = 50.0,
--       onEnter = function(self) end, onExit = function(self) end, nearby = function(self) end })
--   gg.points.new(coords, distance, data)        -- the older positional form
--
--   point:remove()  point:isActive()
--   point.currentDistance  point.isClosest  point.inside  point.coords  point.distance  point.id
--   gg.points.getAllPoints()  gg.points.getNearbyPoints()  gg.points.getClosestPoint()
--
-- One thread wakes every 250 ms. While the player is near a point it checks all
-- of this script's points. While nothing is near it remembers how far the
-- nearest edge was and only reads the player's position until they have moved
-- that far (a teleport counts), so 500 far points cost one native call a beat.
-- A per-frame tick runs only while the player is near a point with `nearby`.
-- Both threads stop when nothing needs them. Points live in this script's Lua
-- state only and go when the script stops. The data table passed in is copied,
-- never changed, so one config table can build any number of points. Removing
-- a point runs no onExit.

gg.points = gg.points or {}

local RESOURCE = GetCurrentResourceName()

local SCAN_MS  = 250
local MAX_SKIP = 2000   -- a full check at least this often, so a changed point.distance is seen

local sqrt = math.sqrt

local points = {}   -- every live point, in no set order
local slot   = {}   -- point -> its index in points
local lastId = 0

local entering, enterN = {}, 0
local exiting, exitN = {}, 0
local near, nearN = {}, 0       -- points the player is within distance of
local framed, framedN = {}, 0   -- the near ones with a nearby callback

local closest = nil
local scanning, ticking = false, false
local dirty = false
local lastX, lastY, lastZ = 0.0, 0.0, 0.0   -- where the player was at the last full check
local budget2 = 0.0                         -- squared distance they can move before one is due
local lastFull = 0
local scans = 0                             -- full checks run, for tests and tuning

-- MARK: Helpers

-- x, y, z of a vector3/4, a { x =, y =, z = } or a { x, y, z } table.
local function read(point)
    local kind = type(point)

    if kind == "vector3" or kind == "vector4" then return point.x, point.y, point.z end
    if kind == "vector2" then return point.x, point.y, 0.0 end
    if kind ~= "table" then return nil end

    local x, y, z = point.x or point[1], point.y or point[2], point.z or point[3]

    return tonumber(x), tonumber(y), tonumber(z) or 0.0
end

local function playerPosition()
    local coords = GetEntityCoords(PlayerPedId())

    return coords.x, coords.y, coords.z
end

local function warn(message, ...)
    print(("^3[gg.points] %s: " .. message .. "^7"):format(RESOURCE, ...))
end

local function failed(err)
    return debug.traceback(tostring(err), 2)
end

-- The callback is read from the point when it fires, so one set after new() works.
local function fire(point, name)
    local ok, err = xpcall(point[name], failed, point)

    if ok then return end

    -- `nearby` runs every frame: one failure turns it off instead of filling the console.
    if name == "nearby" then point.nearby = nil end

    print(("^1[gg.points] %s: point %s %s failed%s^7\n%s"):format(
        RESOURCE, point.id, name, name == "nearby" and " and was turned off" or "", err))
end

local function farthestFirst(a, b) return (a._d or 0) > (b._d or 0) end
local function nearestFirst(a, b) return a._d < b._d end

-- MARK: Point

local Point = {}
Point.__index = Point

function Point:remove()
    local index = slot[self]

    if not index then return end

    local count = #points
    local last = points[count]

    points[index] = last
    slot[last] = index
    points[count] = nil
    slot[self] = nil

    if closest == self then closest = nil end

    self._near = false
    self.inside = nil
    self.isClosest = false
    self.currentDistance = nil
end

function Point:isActive()
    return slot[self] ~= nil
end

-- MARK: Loop

local function tick()
    if ticking then return end

    ticking = true

    CreateThread(function()
        while framedN > 0 do
            local px, py, pz = playerPosition()

            for i = 1, framedN do
                local point = framed[i]

                if point and slot[point] and point._near and point.nearby then
                    local dx, dy, dz = point._x - px, point._y - py, point._z - pz

                    point.currentDistance = sqrt(dx * dx + dy * dy + dz * dz)

                    fire(point, "nearby")
                end
            end

            Wait(0)
        end

        ticking = false
    end)
end

local function scan(px, py, pz)
    local count = #points
    local nearCount, framing = 0, 0
    local gap = math.huge
    local best, bestD = nil, math.huge

    for i = 1, count do
        local point = points[i]
        local dx, dy, dz = point._x - px, point._y - py, point._z - pz
        local d = sqrt(dx * dx + dy * dy + dz * dz)
        local reach = point.distance
        local hit = d <= reach

        point._d = d

        if hit then
            point.currentDistance = d

            nearCount = nearCount + 1
            near[nearCount] = point

            if d < bestD then best, bestD = point, d end

            if point.nearby then
                framing = framing + 1
                framed[framing] = point
            end

            if not point._near then
                point._near = true
                point.inside = true

                enterN = enterN + 1
                entering[enterN] = point
            end
        else
            if d - reach < gap then gap = d - reach end

            if point._near then
                point._near = false

                exitN = exitN + 1
                exiting[exitN] = point
            end
        end
    end

    for i = nearCount + 1, nearN do near[i] = nil end
    for i = framing + 1, framedN do framed[i] = nil end

    nearN, framedN = nearCount, framing

    if closest ~= best then
        if closest then closest.isClosest = false end
        if best then best.isClosest = true end

        closest = best
    end

    -- Nothing near: no point can be reached before the player moves `gap` metres.
    lastX, lastY, lastZ = px, py, pz
    lastFull = GetGameTimer()
    budget2 = nearCount > 0 and 0.0 or gap * gap

    -- Exits before enters, so walking from one point into the next leaves first.
    if exitN > 0 then
        local n = exitN

        exitN = 0

        if n > 1 then table.sort(exiting, farthestFirst) end

        for i = 1, n do
            local point = exiting[i]

            exiting[i] = nil

            -- A callback before it may have removed it, or walked the player back in.
            if slot[point] and not point._near then
                if point.onExit then fire(point, "onExit") end

                if not point._near then
                    point.inside = nil
                    point.currentDistance = nil
                end
            end
        end
    end

    if enterN > 0 then
        local n = enterN

        enterN = 0

        if n > 1 then table.sort(entering, nearestFirst) end

        for i = 1, n do
            local point = entering[i]

            entering[i] = nil

            if slot[point] and point._near and point.onEnter then fire(point, "onEnter") end
        end
    end

    if framedN > 0 then tick() end
end

local function wake()
    dirty = true

    if scanning then return end

    scanning = true

    CreateThread(function()
        while #points > 0 do
            local px, py, pz = playerPosition()
            local dx, dy, dz = px - lastX, py - lastY, pz - lastZ

            if dirty or dx * dx + dy * dy + dz * dz >= budget2 or GetGameTimer() - lastFull >= MAX_SKIP then
                dirty = false
                scans = scans + 1
                scan(px, py, pz)
            end

            Wait(SCAN_MS)
        end

        for i = 1, nearN do near[i] = nil end
        for i = 1, framedN do framed[i] = nil end

        nearN, framedN = 0, 0
        closest = nil
        scanning = false
    end)
end

-- MARK: Building

-- gg.points.new(data) or gg.points.new(coords, distance, data).
function gg.points.new(first, distance, extra)
    local data, coords

    if type(first) == "table" and getmetatable(first) == nil and (first.coords ~= nil or first.distance ~= nil) then
        data = first
        coords = first.coords
        distance = first.distance or distance
    else
        coords = first
        data = type(extra) == "table" and extra or nil
    end

    local x, y, z = read(coords)

    if not x or not y then
        warn("gg.points.new needs coords")

        return nil
    end

    distance = tonumber(distance)

    if not distance or distance <= 0 then
        warn("gg.points.new needs a distance above 0")

        return nil
    end

    local point = setmetatable({}, Point)

    if data then
        for key, value in pairs(data) do point[key] = value end
    end

    -- new(data, nil, more): the third table's fields go on top.
    if data ~= extra and type(extra) == "table" then
        for key, value in pairs(extra) do point[key] = value end
    end

    lastId = lastId + 1

    point.id = lastId
    point._x, point._y, point._z = x + 0.0, y + 0.0, z + 0.0
    point.coords = vector3(point._x, point._y, point._z)
    point.distance = distance + 0.0
    point.radius = point.distance
    point.currentDistance = nil
    point.isClosest = false
    point.inside = nil
    point._near = false
    point._d = math.huge

    points[#points + 1] = point
    slot[point] = #points

    wake()

    return point
end

-- MARK: Lists

-- id -> point, for every live point of this script.
function gg.points.getAllPoints()
    local out = {}

    for i = 1, #points do out[points[i].id] = points[i] end

    return out
end

-- The points the player is within distance of, as a list.
function gg.points.getNearbyPoints()
    local out = {}

    for i = 1, nearN do
        local point = near[i]

        if slot[point] and point._near then out[#out + 1] = point end
    end

    return out
end

-- The nearest point the player is within distance of, or nil.
function gg.points.getClosestPoint()
    if closest and slot[closest] and closest._near then return closest end

    return nil
end

gg.points.closest = gg.points.getClosestPoint

function gg.points.count()
    return #points
end

-- How many full checks have run in this script, for tests and tuning.
function gg.points.scanCount()
    return scans
end

-- Removes every point of this script. No onExit runs.
function gg.points.clear()
    for i = #points, 1, -1 do points[i]:remove() end
end

AddEventHandler("onResourceStop", function(resource)
    if resource == RESOURCE then gg.points.clear() end
end)
