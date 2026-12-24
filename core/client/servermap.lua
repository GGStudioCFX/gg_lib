-- The server's own map for GG maps: the pause map's six pictures, minimap_sea_<row>_<col> (a map pack replaces these
-- same names), and any land a map pack adds past them (MARK: Land past the six pictures). gg_lib's NUI reads them once
-- a session through nui-img and keeps them (web/src/lib/serverMap.ts); another script's page asks that frame for them
-- (docs/servermap.md). Each nui-img read copies a picture off the graphics card and unpacks it on the game's render
-- thread, so it is done once, one picture at a time, and the dictionaries are held only for the few seconds of that read.

local ROWS, COLS = 3, 2
local LOAD_WAIT = 5000

local function tiles()
    local out = {}
    for row = 0, ROWS - 1 do
        for col = 0, COLS - 1 do
            out[#out + 1] = { row = row, col = col, name = ("minimap_sea_%d_%d"):format(row, col) }
        end
    end
    return out
end

-- MARK: Land past the six pictures
-- A map pack adds land outside the pause map's grid (Roxwood, islands) as extra tiles that a minimap overlay draws over
-- the pause map, the ExtraMapTiles way: any dictionary and texture name, a tile 4500 units square, its top-left corner
-- (or its middle, centered) at a place in the world. Those names and places are in the pack's own Lua, so they are
-- found from what is running, never from a list of known packs:
--   1. a readable script of a running map resource holding an `extraTiles = { ... }` table (ExtraMapTiles' config; an
--      escrowed pack keeps its config readable), read as a plain table of values, never run;
--   2. failing that, ExtraMapTiles' own names, minimap_extra_tile_<n> holding extra_tile_<n>, placed by the four
--      invisible corner blips it puts round its tiles so the pause map pans to them (only when that leaves no doubt).

local TILE = 4500.0
local START_X, START_Y = -4140.0, 8400.0 -- the pause map grid's top-left corner, minimap.ymt's vBitmapStart
local PROBE = 8

local extras = {}

local function release()
    for _, tile in ipairs(tiles()) do SetStreamedTextureDictAsNoLongerNeeded(tile.name) end
    for _, extra in ipairs(extras) do SetStreamedTextureDictAsNoLongerNeeded(extra.txd) end
end

--- Where a tile sits, as { left, top, right, bottom } in world units, the way ExtraMapTiles places it.
local function place(entry)
    if type(entry) ~= "table" or type(entry.txd) ~= "string" or type(entry.txn) ~= "string" then return nil end
    local xOffset, yOffset = tonumber(entry.xOffset), tonumber(entry.yOffset)
    if tonumber(entry.x) and tonumber(entry.y) then
        xOffset = (tonumber(entry.x) - START_X) / TILE
        yOffset = (tonumber(entry.y) - START_Y) / TILE
    end
    if not xOffset or not yOffset then return nil end
    local x, y = START_X + xOffset * TILE, START_Y + yOffset * TILE
    if entry.centered then return { x - TILE / 2, y + TILE / 2, x + TILE / 2, y - TILE / 2 } end
    return { x, y, x + TILE, y - TILE }
end

--- The `{ ... }` after `extraTiles =` in a script's text, skipping strings and comments inside it.
local function tableAfter(text, from)
    local depth, at = 0, from
    while at <= #text do
        local char = text:sub(at, at)
        if char == "-" and text:sub(at, at + 1) == "--" then
            local long = text:match("^%-%-%[(=*)%[", at)
            local close = long and text:find("]" .. long .. "]", at, true) or text:find("\n", at, true)
            at = (close or #text) + (long and #long + 1 or 0)
        elseif char == "\"" or char == "'" then
            local close = at + 1
            while close <= #text and text:sub(close, close) ~= char do
                close = close + (text:sub(close, close) == "\\" and 2 or 1)
            end
            at = close
        elseif char == "{" then
            depth = depth + 1
        elseif char == "}" then
            depth = depth - 1
            if depth == 0 then return text:sub(from, at) end
        end
        at = at + 1
    end
    return nil
end

--- Every entry of the extraTiles tables in a script's text, as values only: each table is loaded with nothing to call,
--- so it can only build a table. One on a commented-out line is passed over.
local function extraTilesIn(text)
    local entries, from = {}, 1
    while true do
        local start, stop = text:find("extraTiles%s*=%s*{", from)
        if not start then return entries end
        local lineStart = text:sub(1, start):match(".*\n()") or 1
        if not text:sub(lineStart, start):find("--", 1, true) then
            local literal = tableAfter(text, stop)
            local chunk = literal and load("return " .. literal, "=extraTiles", "t", {})
            local ok, value = false, nil
            if chunk then ok, value = pcall(chunk) end
            if ok and type(value) == "table" then
                for _, entry in pairs(value) do entries[#entries + 1] = entry end
            end
        end
        from = stop + 1
    end
end

--- A running resource that can draw over the pause map: a map, or one with a .gfx overlay among its files.
local function mapResource(name)
    if GetResourceMetadata(name, "this_is_a_map", 0) == "yes" then return true end
    for index = 0, GetNumResourceMetadata(name, "file") - 1 do
        local path = GetResourceMetadata(name, "file", index)
        if path and path:lower():sub(-4) == ".gfx" then return true end
    end
    return false
end

local function scriptsOf(name)
    local out = {}
    for _, key in ipairs({ "client_script", "client_scripts", "shared_script", "shared_scripts", "file", "files" }) do
        for index = 0, GetNumResourceMetadata(name, key) - 1 do
            local path = GetResourceMetadata(name, key, index)
            if path and path:sub(-4) == ".lua" and not path:find("[%*%?]") then out[#out + 1] = path end
        end
    end
    return out
end

--- 1. Extra tiles named in a running map pack's readable script.
local function fromConfigs()
    local found, seen = {}, {}
    for index = 0, GetNumResources() - 1 do
        local name = GetResourceByFindIndex(index)
        if name and GetResourceState(name) == "started" and mapResource(name) then
            for _, path in ipairs(scriptsOf(name)) do
                local text = LoadResourceFile(name, path)
                if text and text:sub(1, 4) ~= "FXAP" and text:find("extraTiles", 1, true) then
                    for _, entry in ipairs(extraTilesIn(text)) do
                        local bounds = place(entry)
                        local key = bounds and (entry.txd .. "/" .. entry.txn)
                        if key and not seen[key] then
                            seen[key] = true
                            found[#found + 1] = { txd = entry.txd, txn = entry.txn, bounds = bounds, from = name }
                        end
                    end
                end
            end
        end
    end
    return found
end

--- The box the invisible corner blips of ExtraMapTiles mark round its tiles (each corner half a tile out), or nil.
local function cornerBox()
    local xs, ys = {}, {}
    local blip = GetFirstBlipInfoId(1)
    while DoesBlipExist(blip) do
        if GetBlipAlpha(blip) == 0 and GetBlipInfoIdDisplay(blip) == 4 then
            local at = GetBlipInfoIdCoord(blip)
            xs[#xs + 1], ys[#ys + 1] = at.x, at.y
        end
        blip = GetNextBlipInfoId(1)
    end
    if #xs ~= 4 then return nil end
    local left, right = math.min(table.unpack(xs)) + TILE / 2, math.max(table.unpack(xs)) - TILE / 2
    local top, bottom = math.max(table.unpack(ys)) - TILE / 2, math.min(table.unpack(ys)) + TILE / 2
    if right - left < TILE * 0.99 or top - bottom < TILE * 0.99 then return nil end
    return { left, top, right, bottom }
end

--- 2. ExtraMapTiles' own names, placed by its corner blips: only one tile in a one-tile box, so nothing is guessed.
local function fromNames()
    local box = cornerBox()
    if not box or math.abs(box[3] - box[1] - TILE) > 1 or math.abs(box[2] - box[4] - TILE) > 1 then return {} end
    for index = 1, PROBE do RequestStreamedTextureDict(("minimap_extra_tile_%d"):format(index), false) end
    local deadline = GetGameTimer() + 1500
    while GetGameTimer() < deadline do Wait(100) end
    local found = {}
    for index = 1, PROBE do
        local txd, txn = ("minimap_extra_tile_%d"):format(index), ("extra_tile_%d"):format(index)
        if HasStreamedTextureDictLoaded(txd) and GetTextureResolution(txd, txn).x > 4 then
            found[#found + 1] = { txd = txd, txn = txn, bounds = box, from = "minimap_extra_tile names" }
        else
            SetStreamedTextureDictAsNoLongerNeeded(txd)
        end
    end
    if #found ~= 1 then
        for _, extra in ipairs(found) do SetStreamedTextureDictAsNoLongerNeeded(extra.txd) end
        return {}
    end
    return found
end

local function findExtras()
    local found = fromConfigs()
    if #found == 0 then found = fromNames() end
    return found
end

-- Shared Settings > Server's Own Map: on unless the owner turned it off.
local function enabled()
    local held = GenericStore and GenericStore.current and GenericStore.current()
    return not (held and held.values and held.values["general.server_map"] == false)
end

-- Whether the owner turned it off, asked before a map kept from an earlier session is shown (serverMap.ts).
RegisterNUICallback("gg_servermap_state", function(_, cb) cb({ off = not enabled() }) end)

-- The page is about to read: load the six dictionaries, then hand it their nui-img addresses.
RegisterNUICallback("gg_servermap_need", function(_, cb)
    if not enabled() then return cb({ off = true }) end

    local list = tiles()
    for _, tile in ipairs(list) do RequestStreamedTextureDict(tile.name, false) end
    local found = {}
    local ok, err = pcall(function() found = findExtras() end)
    if not ok then print(("^3[gg_lib] server map: the land past the pause map could not be looked for (%s)^7"):format(err)) end
    extras = found
    for _, extra in ipairs(extras) do RequestStreamedTextureDict(extra.txd, false) end

    local deadline = GetGameTimer() + LOAD_WAIT
    while true do
        local ready = true
        for _, tile in ipairs(list) do
            if not HasStreamedTextureDictLoaded(tile.name) then
                ready = false
                break
            end
        end
        if ready then break end
        if GetGameTimer() > deadline then
            release()
            return cb({ error = "the map pictures did not load" })
        end
        Wait(50)
    end
    -- An extra tile that never loads is left out; the six still show.
    while GetGameTimer() < deadline do
        local waiting = false
        for _, extra in ipairs(extras) do
            if not HasStreamedTextureDictLoaded(extra.txd) then waiting = true end
        end
        if not waiting then break end
        Wait(50)
    end

    -- A fresh ?t= for each read: a failed nui-img read can stay cached for two hours.
    local stamp = ("%d%d"):format(GetCloudTimeAsInt(), GetGameTimer())
    for _, tile in ipairs(list) do
        tile.url = ("https://nui-img/%s/%s?t=%s"):format(tile.name, tile.name, stamp)
        tile.name = nil
    end
    local extra = {}
    for _, found in ipairs(extras) do
        if HasStreamedTextureDictLoaded(found.txd) then
            extra[#extra + 1] = { url = ("https://nui-img/%s/%s?t=%s"):format(found.txd, found.txn, stamp), bounds = found.bounds, from = found.from }
        end
    end

    cb({ tiles = list, extra = extra })
end)

-- The page has the pictures (or gave up): the dictionaries can go.
RegisterNUICallback("gg_servermap_done", function(_, cb)
    cb("ok")
    release()
end)

--- Gets the server's map ready now, in the background, so a map opened later shows it at once. Safe to call again: it
--- is read once a session, and one kept from an earlier session is ready without waiting for that read.
exports("ggServerMapWarm", function()
    SendNUIMessage({ action = "gg_servermap_warm" })
end)
