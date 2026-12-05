--------------------------------------------------
-- MARK: gg_lib's own interaction
--------------------------------------------------

-- What gg.target answers with while no target resource runs. init.lua plays the same journal into it
-- that a target script gets: walk up to a zone, a ped, a car or a prop, a prompt says "[E] Label" in
-- gg_lib's text UI and E runs the option. Several options on one spot: the mouse wheel steps through
-- them. It is cleared the moment a target script starts, and comes back if that one stops.
--
-- Options take the same fields as on ox_target: label, icon, distance, canInteract, items, groups,
-- onSelect / action / export / event / serverEvent / command. Bones are not looked at (the option
-- shows anywhere near the entity). Returns its API and never touches gg.target itself.

local RESOURCE = GetCurrentResourceName()

local KEY_USE, KEY_NEXT, KEY_PREV = 38, 14, 15  -- E, wheel down, wheel up

local REACH     = 2.0   -- an option without a distance of its own
local MAX_REACH = 3.0   -- a press-E prompt never shows from further away, whatever the option says
local SCAN      = 10.0  -- how close models and global targets are looked for
local IDLE_MS, LOOK_MS, POOL_MS = 1000, 250, 1000

local zones, entities, models = {}, {}, {}
local globals = { ped = {}, vehicle = {}, object = {}, player = {} }
local disabled, running, shown = false, false, nil
local failedOnce = {}

--------------------------------------------------
-- MARK: Registrations
--------------------------------------------------

local function optionsOf(parameters)
    if type(parameters) ~= "table" then return {} end

    local list, distance = parameters, parameters.distance
    if type(parameters.options) == "table" then list = parameters.options end

    local out = {}

    for index = 1, #list do
        local option = list[index]

        if type(option) == "table" then
            local copy = {}
            for key, value in pairs(option) do copy[key] = value end

            copy.name = option.name or option.label
            copy.distance = math.min(tonumber(option.distance or distance) or REACH, MAX_REACH)

            out[#out + 1] = copy
        end
    end

    return out
end

local function append(list, options)
    list = list or {}
    for index = 1, #options do list[#list + 1] = options[index] end
    return list
end

-- names: nil (all), a name, a list of names, or the options themselves.
local function without(list, names)
    if names == nil or list == nil then return nil end

    if type(names) == "table" and type(names.options) == "table" then names = names.options end

    local drop = {}

    for _, name in ipairs(type(names) == "table" and names or { names }) do
        if type(name) == "table" then name = name.name or name.label end
        if name ~= nil then drop[name] = true end
    end

    local out = {}

    for _, option in ipairs(list) do
        if not drop[option.name] and not drop[option.label] then out[#out + 1] = option end
    end

    return #out > 0 and out or nil
end

local function hashKey(model)
    if type(model) == "string" then model = joaat(model) end

    return (math.tointeger(model) or 0) & 0xFFFFFFFF
end

local function hashes(list)
    if type(list) ~= "table" then list = { list } end

    local out = {}
    for index = 1, #list do out[index] = hashKey(list[index]) end
    return out
end

local wake

local api = {}

local function zone(shape, name, coords, data, extra)
    if coords == nil then return nil end

    local entry = { shape = shape, coords = coords, options = optionsOf(data) }
    for key, value in pairs(extra) do entry[key] = value end

    zones[name] = entry
    wake()

    return name
end

function api.addBoxZone(data)
    if type(data) ~= "table" then return nil end

    return zone("box", data.name, data.coords, data, {
        size     = data.size or { x = 2.0, y = 2.0, z = 2.0 },
        rotation = data.rotation or (data.coords and data.coords.w) or 0.0,
    })
end

function api.addSphereZone(data)
    if type(data) ~= "table" then return nil end

    return zone("sphere", data.name, data.coords, data, { radius = tonumber(data.radius) or 1.0 })
end

function api.addPolyZone(data)
    if type(data) ~= "table" or type(data.points) ~= "table" or #data.points < 3 then return nil end

    local z = 0.0
    for index = 1, #data.points do z = z + (data.points[index].z or 0.0) end

    return zone("poly", data.name, data.points[1], data, {
        points = data.points, z = z / #data.points, thickness = tonumber(data.thickness) or 4.0,
    })
end

function api.removeZone(name)
    if name == nil then return false end

    zones[name] = nil

    return true
end

function api.addEntity(entity, parameters)
    if not entity then return false end

    entities[entity] = append(entities[entity], optionsOf(parameters))
    wake()

    return true
end

function api.removeEntity(entity, names)
    if not entity then return false end

    entities[entity] = without(entities[entity], names)

    return true
end

function api.addModel(list, parameters)
    local options = optionsOf(parameters)

    for _, hash in ipairs(hashes(list)) do models[hash] = append(models[hash], options) end

    wake()

    return true
end

function api.removeModel(list, names)
    for _, hash in ipairs(hashes(list)) do models[hash] = without(models[hash], names) end

    return true
end

-- addGlobalPed(options) or addGlobalPed(name, options), as the bridges take it.
for kind, suffix in pairs({ ped = "Ped", vehicle = "Vehicle", object = "Object", player = "Player" }) do
    api["addGlobal" .. suffix] = function(first, second)
        globals[kind] = append(globals[kind], optionsOf(type(first) == "string" and second or first))
        wake()

        return true
    end

    api["removeGlobal" .. suffix] = function(names)
        globals[kind] = without(globals[kind], names) or {}

        return true
    end
end

--------------------------------------------------
-- MARK: Shapes
--------------------------------------------------

local function boxDistance(p, min, max)
    local dx = math.max(min.x - p.x, 0.0, p.x - max.x)
    local dy = math.max(min.y - p.y, 0.0, p.y - max.y)
    local dz = math.max(min.z - p.z, 0.0, p.z - max.z)

    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function insidePolygon(points, x, y)
    local inside, j = false, #points

    for i = 1, #points do
        local a, b = points[i], points[j]

        if (a.y > y) ~= (b.y > y) and x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x then inside = not inside end

        j = i
    end

    return inside
end

local function segmentDistance(a, b, x, y)
    local vx, vy = b.x - a.x, b.y - a.y
    local length = vx * vx + vy * vy
    local t = length > 0 and math.max(0.0, math.min(1.0, ((x - a.x) * vx + (y - a.y) * vy) / length)) or 0.0
    local dx, dy = a.x + t * vx - x, a.y + t * vy - y

    return math.sqrt(dx * dx + dy * dy)
end

local function zoneDistance(entry, here)
    local c = entry.coords

    if entry.shape == "sphere" then
        local dx, dy, dz = here.x - c.x, here.y - c.y, here.z - c.z

        return math.max(0.0, math.sqrt(dx * dx + dy * dy + dz * dz) - entry.radius)
    end

    if entry.shape == "box" then
        local angle = math.rad(-(entry.rotation or 0.0))
        local dx, dy = here.x - c.x, here.y - c.y
        local half = { x = entry.size.x / 2, y = entry.size.y / 2, z = entry.size.z / 2 }
        local p = { x = dx * math.cos(angle) - dy * math.sin(angle), y = dx * math.sin(angle) + dy * math.cos(angle), z = here.z - c.z }

        return boxDistance(p, { x = -half.x, y = -half.y, z = -half.z }, half)
    end

    local points = entry.points
    local flat = 0.0

    if not insidePolygon(points, here.x, here.y) then
        flat = math.huge

        for i = 1, #points do
            flat = math.min(flat, segmentDistance(points[i], points[i % #points + 1], here.x, here.y))
        end
    end

    local low, high = entry.z - entry.thickness / 2, entry.z + entry.thickness / 2
    local dz = math.max(low - here.z, 0.0, here.z - high)

    return math.sqrt(flat * flat + dz * dz)
end

local function entityDistance(entity, here)
    local offset = GetOffsetFromEntityGivenWorldCoords(entity, here.x, here.y, here.z)
    local min, max = GetModelDimensions(GetEntityModel(entity))

    return boxDistance(offset, min, max)
end

--------------------------------------------------
-- MARK: Who may use an option
--------------------------------------------------

local function hasItems(items, any)
    local has = gg.inventory and gg.inventory.hasItem
    if type(has) ~= "function" then return true end

    local list = {}

    if type(items) == "string" then
        list[1] = { items, 1 }
    elseif type(items) == "table" then
        for key, value in pairs(items) do
            if type(key) == "number" then list[#list + 1] = { value, 1 } else list[#list + 1] = { key, tonumber(value) or 1 } end
        end
    end

    for _, need in ipairs(list) do
        local ok, yes = pcall(has, need[1], need[2])
        yes = ok and yes == true

        if any and yes then return true end
        if not any and not yes then return false end
    end

    return not any or #list == 0
end

local function inGroup(groups)
    local info = gg.framework and gg.framework.GetPlayerGroupInfo
    if type(info) ~= "function" then return true end

    local mine = {}

    for _, job in ipairs({ true, false }) do
        local ok, group = pcall(info, job)
        if ok and type(group) == "table" and group.name then mine[group.name] = tonumber(group.grade) or 0 end
    end

    if type(groups) == "string" then return mine[groups] ~= nil end

    for key, value in pairs(groups) do
        if type(key) == "number" then
            if mine[value] ~= nil then return true end
        elseif mine[key] ~= nil and mine[key] >= (tonumber(value) or 0) then
            return true
        end
    end

    return false
end

local function allowed(option, hit, distance)
    if option.canInteract then
        local ok, yes = pcall(option.canInteract, hit.entity, distance, hit.coords, option.name)

        if not ok and not failedOnce[option.canInteract] then
            failedOnce[option.canInteract] = true
            print(("^1[gg_lib] %s: canInteract of '%s' failed: %s^0"):format(RESOURCE, tostring(option.name), tostring(yes)))
        end

        if not ok or not yes then return false end
    end

    local items = option.items or option.item
    if items and not hasItems(items, option.anyItem) then return false end

    local groups = option.groups or option.job or option.gang
    if groups and not inGroup(groups) then return false end

    return true
end

--------------------------------------------------
-- MARK: Finding the spot
--------------------------------------------------

local pool, poolAt, poolKinds = {}, -math.huge, ""

local function kindOf(entity)
    local kind = GetEntityType(entity)

    if kind == 1 then return IsPedAPlayer(entity) and "player" or "ped" end
    if kind == 2 then return "vehicle" end
    if kind == 3 then return "object" end
end

-- Peds, cars and props near the player, from the game's pools, read once a second and only for what
-- has registrations.
local function nearby(here, me)
    local wantModels = next(models) ~= nil
    local kinds = {}

    if wantModels or #globals.ped > 0 or #globals.player > 0 then kinds[#kinds + 1] = "CPed" end
    if wantModels or #globals.vehicle > 0 then kinds[#kinds + 1] = "CVehicle" end
    if wantModels or #globals.object > 0 then kinds[#kinds + 1] = "CObject" end

    local key = table.concat(kinds, ",")

    if key == poolKinds and GetGameTimer() - poolAt < POOL_MS then return pool end

    pool, poolAt, poolKinds = {}, GetGameTimer(), key

    for _, name in ipairs(kinds) do
        for _, entity in ipairs(GetGamePool(name)) do
            if entity ~= me then
                local at = GetEntityCoords(entity)
                local dx, dy, dz = at.x - here.x, at.y - here.y, at.z - here.z

                if dx * dx + dy * dy + dz * dz <= SCAN * SCAN then pool[#pool + 1] = entity end
            end
        end
    end

    return pool
end

local function empty()
    if next(zones) or next(entities) or next(models) then return false end

    for _, list in pairs(globals) do
        if #list > 0 then return false end
    end

    return true
end

-- The nearest spot with at least one option the player can use right now.
local function find()
    local me = PlayerPedId()
    local here = GetEntityCoords(me)
    local best

    local function consider(distance, options, hit)
        if distance > MAX_REACH or (best and distance >= best.distance) then return end

        local usable = {}

        for _, option in ipairs(options) do
            if distance <= option.distance and allowed(option, hit, distance) then usable[#usable + 1] = option end
        end

        if #usable > 0 then
            hit.distance, hit.options = distance, usable
            best = hit
        end
    end

    for name, entry in pairs(zones) do
        consider(zoneDistance(entry, here), entry.options, { key = "zone:" .. tostring(name), zone = name, coords = entry.coords })
    end

    local lists = {}

    for entity, options in pairs(entities) do
        if DoesEntityExist(entity) then lists[entity] = { options } else entities[entity] = nil end
    end

    if next(models) or #globals.ped + #globals.vehicle + #globals.object + #globals.player > 0 then
        for _, entity in ipairs(nearby(here, me)) do
            if DoesEntityExist(entity) then
                local byModel = models[hashKey(GetEntityModel(entity))]
                local byKind = globals[kindOf(entity) or ""]

                if byModel or (byKind and #byKind > 0) then
                    local list = lists[entity] or {}
                    if byModel then list[#list + 1] = byModel end
                    if byKind and #byKind > 0 then list[#list + 1] = byKind end
                    lists[entity] = list
                end
            end
        end
    end

    for entity, list in pairs(lists) do
        local options = {}
        for _, part in ipairs(list) do append(options, part) end

        consider(entityDistance(entity, here), options, { key = "entity:" .. tostring(entity), entity = entity, coords = GetEntityCoords(entity) })
    end

    return best
end

--------------------------------------------------
-- MARK: Prompt
--------------------------------------------------

local function draw()
    local option = shown.options[shown.index]
    local text = ("[E] %s"):format(tostring(option.label or option.name))

    if #shown.options > 1 then text = ("%s  (%d/%d)"):format(text, shown.index, #shown.options) end

    gg.display.textUI(text, { icon = option.icon })
end

local function hide()
    if not shown then return end

    shown = nil
    gg.display.hideTextUI()
end

local function show(spot)
    local index = 1

    if shown and shown.key == spot.key then
        index = math.min(shown.index, #spot.options)
    end

    shown = spot
    shown.index = index
    draw()
end

local function use(spot)
    local option = spot.options[spot.index]
    if not option then return end

    local data = {}
    for key, value in pairs(option) do data[key] = value end

    data.entity, data.coords, data.distance, data.zone = spot.entity, spot.coords, spot.distance, spot.zone

    CreateThread(function()
        local ok, err = pcall(function()
            if option.onSelect then
                option.onSelect(data)
            elseif option.action then
                option.action(data)
            elseif option.export then
                local resource, name = tostring(option.export):match("^(.-)%.(.+)$")
                if resource then exports[resource][name](nil, data) end
            elseif option.event then
                TriggerEvent(option.event, data)
            elseif option.serverEvent then
                local plain = {}
                for key, value in pairs(data) do
                    if type(value) ~= "function" then plain[key] = value end
                end

                if plain.entity and plain.entity ~= 0 then
                    plain.entity = NetworkGetEntityIsNetworked(plain.entity) and NetworkGetNetworkIdFromEntity(plain.entity) or 0
                end

                TriggerServerEvent(option.serverEvent, plain)
            elseif option.command then
                ExecuteCommand(option.command)
            end
        end)

        if not ok then
            print(("^1[gg_lib] %s: interaction '%s' failed: %s^0"):format(RESOURCE, tostring(option.name), tostring(err)))
        end
    end)
end

local function frame()
    if #shown.options > 1 then
        DisableControlAction(0, KEY_NEXT, true)
        DisableControlAction(0, KEY_PREV, true)

        if IsDisabledControlJustPressed(0, KEY_NEXT) then
            shown.index = shown.index % #shown.options + 1
            draw()
        elseif IsDisabledControlJustPressed(0, KEY_PREV) then
            shown.index = (shown.index - 2) % #shown.options + 1
            draw()
        end
    end

    if IsControlJustReleased(0, KEY_USE) then use(shown) end
end

local function paused()
    local me = PlayerPedId()

    return disabled or IsNuiFocused() or IsPauseMenuActive() or IsEntityDead(me) or IsPedInAnyVehicle(me, false)
end

local function loop()
    while running do
        if empty() then
            hide()
            Wait(IDLE_MS)
        elseif paused() then
            hide()
            Wait(LOOK_MS)
        else
            local spot = find()

            if not spot then
                hide()
                Wait(LOOK_MS)
            else
                show(spot)

                local look = GetGameTimer() + LOOK_MS

                while shown and running and GetGameTimer() < look do
                    frame()
                    Wait(0)
                end
            end
        end
    end

    hide()
end

wake = function()
    if running then return end

    running = true
    CreateThread(loop)
end

function api.disable(state)
    disabled = state == true

    if disabled then hide() end
end

function api.isActive()
    return shown ~= nil
end

-- A target script took over: everything goes, the prompt first.
function api.clear()
    zones, entities, models = {}, {}, {}
    globals = { ped = {}, vehicle = {}, object = {}, player = {} }
    disabled = false
    hide()
end

return api
