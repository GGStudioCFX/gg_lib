local places = gg.places

-- MARK: Server: pick places for a job
--
--   gg.places.kinds()                    { { kind, label, jobs, count }, ... }
--   gg.places.areas(kind?)               { [area name] = count }
--   gg.places.find(opts)                 a list of places (see modules/places/shared.lua for a place)
--   gg.places.get(id)                    one place by id, or nil
--   gg.places.toRows(list, field?)       { { x, y, z, heading }, ... } for settings.shape.positions defaults
--
--   gg.places.area(coords)               the area a spot is in: { code, name, region, regionName, km2, places,
--                                        center, label } or nil at sea ("Rockford Hills", region "west")
--   gg.places.areaInfo(nameOrCode)       the same for one area by its name or GTA zone code
--   gg.places.areaList(region?)          every area (or one region's), most places first
--   gg.places.regions()                  { { id, name, areas = { code, ... } }, ... } the 9 bigger chunks
--
-- Areas are GTA's own districts (the name the game shows when you drive there, the game's own borders)
-- cut to the coast of the game's radar map, grouped in regions: Downtown Los Santos, Vinewood, West
-- Los Santos, South Los Santos, Port & Airport, Chumash & the West Hills, Tataviam & the East, Sandy
-- Shores & Grand Senora, Paleto & the North. Every place's area is the area its spot falls in.
--
-- find options:
--   kind     "mailbox" | { "mailbox", "entrance:shop" }   "entrance:<type or business>" filters doorways
--   area     "Mirror Park" | { "Davis", "STRAW" }          area name or GTA zone code
--   region   "north" | { "south", "port" }                 region id (gg.places.regions())
--   near     vector3 / { x, y }, radius (m, default 500)
--   curb     false keeps places with no vehicle stop (default: only places a vehicle can reach)
--   curbMax  the vehicle stop at most this far (m)
--   spread   keep results at least this far apart (m)
--   count    at most this many
--   order    "random" (default) | "near" (closest to `near`/`start` first) | "route" (a drivable
--            nearest-next order from `start`, or `near`)
--   seed     a number for a repeatable random order
--   filter   function(place) -> boolean, last word on each place

local GG_LIB_NAME = GG_LIB or "gg_lib"
local loaded = {}
local index = nil
local byId = {}

local function vec4(t)
    if type(t) ~= "table" or not t[1] then return nil end
    return vector4(t[1] + 0.0, t[2] + 0.0, t[3] + 0.0, (t[4] or 0) + 0.0)
end

local function readJson(path)
    local raw = LoadResourceFile(GG_LIB_NAME, path)
    if not raw then return nil end
    local ok, data = pcall(json.decode, raw)
    if not ok then
        print(("^3[gg_lib] places: %s could not be read: %s^7"):format(path, tostring(data)))
        return nil
    end
    return data
end

local function loadIndex()
    if index then return index end
    index = readJson("data/places/index.json") or { kinds = {} }
    return index
end

local function load(kind)
    if loaded[kind] then return loaded[kind] end
    local doc = readJson(("data/places/%s.json"):format(kind))
    if not doc then
        loaded[kind] = {}
        return loaded[kind]
    end
    local f = {}
    for i, name in ipairs(doc.fields or {}) do f[name] = i end
    local list = {}
    for _, r in ipairs(doc.rows or {}) do
        local extra = r[f.extra]
        local place = {
            id = r[f.id],
            kind = kind,
            coords = vec4(r[f.p]),
            stand = vec4(r[f.stand]),
            curb = vec4(r[f.curb]),
            curbDist = r[f.curbDist] or 0,
            area = r[f.area] or "",
            zone = r[f.zone] or "",
            street = r[f.street] or "",
            model = r[f.model] ~= "" and r[f.model] or nil,
            label = r[f.label] ~= "" and r[f.label] or doc.label,
            type = r[f.type] ~= "" and r[f.type] or nil,
            exact = r[f.exact] == 1,
            extra = type(extra) == "table" and extra or nil,
        }
        list[#list + 1] = place
        byId[place.id] = place
    end
    loaded[kind] = list
    return list
end

function places.kinds()
    local out = {}
    for _, k in ipairs(loadIndex().kinds or {}) do
        out[#out + 1] = { kind = k.kind, label = k.label, jobs = k.jobs, count = k.count }
    end
    return out
end

function places.areas(kind)
    local out = {}
    local kinds = {}
    if kind then kinds = { kind } else for _, k in ipairs(loadIndex().kinds or {}) do kinds[#kinds + 1] = k.kind end end
    for _, k in ipairs(kinds) do
        for _, p in ipairs(load(k)) do out[p.area] = (out[p.area] or 0) + 1 end
    end
    return out
end

-- An id is "<kind>_<x>_<y>" (plus "_b", "_c"... when two places round to the same metre).
function places.get(id)
    if byId[id] then return byId[id] end
    if type(id) ~= "string" then return nil end
    for _, k in ipairs(loadIndex().kinds or {}) do
        if id:sub(1, #k.kind + 1) == k.kind .. "_" and id:sub(#k.kind + 2):match("^%-?%d+_%-?%d+") then
            load(k.kind)
            if byId[id] then return byId[id] end
        end
    end
    return nil
end

local function list(v)
    if v == nil then return {} end
    if type(v) == "table" then return v end
    return { v }
end

local function xy(v)
    if not v then return nil end
    if type(v) == "vector3" or type(v) == "vector4" or type(v) == "vector2" then return v.x, v.y end
    if type(v) == "table" then return v.x or v[1], v.y or v[2] end
    return nil
end

local function dist2(p, x, y)
    local c = p.coords
    return (c.x - x) ^ 2 + (c.y - y) ^ 2
end

-- MARK: Areas (data/places/areas.json)

local areaDoc, areaByKey = nil, {}

local function loadAreas()
    if areaDoc then return areaDoc end
    local doc = readJson("data/places/areas.json")
    if type(doc) ~= "table" or not doc.grid or not doc.rows then
        areaDoc = { areas = {}, regions = {}, rows = {}, codes = {} }
        return areaDoc
    end
    local regionName = {}
    for _, r in ipairs(doc.regions or {}) do regionName[r.id] = r.name end
    for _, a in ipairs(doc.areas or {}) do
        a.regionName = regionName[a.region]
        areaByKey[a.code] = a
        areaByKey[a.code:lower()] = a
        areaByKey[a.name:lower()] = a
    end
    areaDoc = doc
    return doc
end

local function areaCopy(a)
    if not a then return nil end
    local function v2(t) return t and vector2(t[1] + 0.0, t[2] + 0.0) or nil end
    return { code = a.code, name = a.name, region = a.region, regionName = a.regionName, km2 = a.km2, places = a.places or 0,
        center = v2(a.center), label = v2(a.label) }
end

-- The area index at one cell of the radar picture. A row is runs: { start, label, start, label, ... }.
local function cellLabel(doc, col, row)
    local g = doc.grid
    if col < 0 or row < 0 or col >= g.w or row >= g.h then return 0 end
    local runs = doc.rows[row + 1]
    if not runs or #runs < 2 then return 0 end
    local lo, hi = 1, #runs // 2
    while lo < hi do
        local mid = (lo + hi + 1) // 2
        if runs[mid * 2 - 1] <= col then lo = mid else hi = mid - 1 end
    end
    return runs[lo * 2] or 0
end

function places.area(coords)
    local doc = loadAreas()
    local g = doc.grid
    local x, y = xy(coords)
    if not g or not x then return nil end
    local col, row = math.floor((x - g.x0) / g.m), math.floor((g.y0 - y) / g.m)
    local l = cellLabel(doc, col, row)
    -- off the radar's land (a pier, a boat ramp): the nearest land within about 60 m
    local r = 1
    while l == 0 and r <= 14 do
        for dy = -r, r do
            for dx = -r, r do
                if l == 0 and math.max(math.abs(dx), math.abs(dy)) == r then l = cellLabel(doc, col + dx, row + dy) end
            end
        end
        r = r + 1
    end
    if l == 0 then return nil end
    return areaCopy(areaByKey[doc.codes[l + 1]])
end

function places.areaInfo(key)
    loadAreas()
    if type(key) ~= "string" then return nil end
    return areaCopy(areaByKey[key] or areaByKey[key:lower()])
end

function places.areaList(region)
    local out = {}
    for _, a in ipairs(loadAreas().areas or {}) do
        if not region or a.region == region then out[#out + 1] = areaCopy(a) end
    end
    table.sort(out, function(a, b) if a.places ~= b.places then return a.places > b.places end return a.name < b.name end)
    return out
end

function places.regions()
    local doc = loadAreas()
    local out, byId = {}, {}
    for _, r in ipairs(doc.regions or {}) do
        local entry = { id = r.id, name = r.name, areas = {} }
        out[#out + 1] = entry
        byId[r.id] = entry
    end
    for _, a in ipairs(doc.areas or {}) do
        if byId[a.region] then table.insert(byId[a.region].areas, a.code) end
    end
    return out
end

-- zone code -> region id, for find's region filter
local regionOfZone = nil
function places._regionOfZone()
    if regionOfZone then return regionOfZone end
    regionOfZone = {}
    for _, a in ipairs(loadAreas().areas or {}) do regionOfZone[a.code] = a.region end
    return regionOfZone
end

function places.find(opts)
    opts = opts or {}
    local kinds = list(opts.kind)
    if #kinds == 0 then error("gg.places.find: kind is required", 2) end

    local areas = {}
    for _, a in ipairs(list(opts.area)) do areas[tostring(a):lower()] = true end
    local hasArea = next(areas) ~= nil
    local regionSet = {}
    for _, r in ipairs(list(opts.region)) do regionSet[tostring(r):lower()] = true end
    local hasRegion = next(regionSet) ~= nil
    local regionOfZone = hasRegion and places._regionOfZone() or nil
    local nx, ny = xy(opts.near)
    local radius2 = (opts.radius or 500) ^ 2
    local needCurb = opts.curb ~= false

    local pool = {}
    for _, spec in ipairs(kinds) do
        local kind, sub = tostring(spec):match("^([^:]+):?(.*)$")
        sub = sub ~= "" and sub:lower() or nil
        for _, p in ipairs(load(kind)) do
            local keep = true
            if sub and not ((p.type and p.type:lower() == sub) or (p.label and p.label:lower() == sub) or (p.model and p.model:lower() == sub)) then keep = false end
            if keep and hasArea and not (areas[p.area:lower()] or areas[p.zone:lower()]) then keep = false end
            if keep and hasRegion and not regionSet[regionOfZone[p.zone] or ""] then keep = false end
            if keep and nx and dist2(p, nx, ny) > radius2 then keep = false end
            if keep and needCurb and not p.curb then keep = false end
            if keep and opts.curbMax and (not p.curb or p.curbDist > opts.curbMax) then keep = false end
            if keep and opts.filter and not opts.filter(p) then keep = false end
            if keep then pool[#pool + 1] = p end
        end
    end

    -- order: random (seeded or not) or nearest first
    local order = opts.order or "random"
    local sx, sy = xy(opts.start)
    if not sx then sx, sy = nx, ny end
    if order == "near" and sx then
        table.sort(pool, function(a, b) return dist2(a, sx, sy) < dist2(b, sx, sy) end)
    else
        local seed = opts.seed and math.floor(opts.seed) or math.random(1, 2147483646)
        local function rnd(n)
            seed = (seed * 1103515245 + 12345) % 2147483648
            return seed % n + 1
        end
        for i = #pool, 2, -1 do
            local j = rnd(i)
            pool[i], pool[j] = pool[j], pool[i]
        end
    end

    -- spread and count
    local spread2 = (opts.spread or 0) ^ 2
    local count = opts.count
    local out = {}
    for _, p in ipairs(pool) do
        local ok = true
        if spread2 > 0 then
            for _, k in ipairs(out) do
                if dist2(k, p.coords.x, p.coords.y) < spread2 then ok = false break end
            end
        end
        if ok then
            out[#out + 1] = p
            if count and #out >= count then break end
        end
    end

    -- a drivable order: always the nearest next vehicle stop
    if order == "route" and #out > 1 then
        local left, tour = out, {}
        local ax, ay = sx, sy
        if not ax then ax, ay = left[1].coords.x, left[1].coords.y end
        while #left > 0 do
            local bi, bd = 1, math.huge
            for i, p in ipairs(left) do
                local c = p.curb or p.coords
                local d = (c.x - ax) ^ 2 + (c.y - ay) ^ 2
                if d < bd then bd, bi = d, i end
            end
            local p = table.remove(left, bi)
            tour[#tour + 1] = p
            local c = p.curb or p.coords
            ax, ay = c.x, c.y
        end
        out = tour
    end

    return out
end

function places.toRows(found, field)
    local rows = {}
    for _, p in ipairs(found or {}) do
        local v = (field and p[field]) or (field == nil and p.stand) or p.coords
        rows[#rows + 1] = { x = v.x, y = v.y, z = v.z, heading = v.w }
    end
    return rows
end
