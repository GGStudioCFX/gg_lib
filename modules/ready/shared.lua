--------------------------------------------------
-- MARK: gg.ready
--------------------------------------------------

-- gg.ready(fn) runs fn once everything this script needs is up, whatever order the server started
-- things in: gg_lib, the framework, oxmysql, the script's own settings and, on a client, the player.
-- A script puts its start-up code in it and never depends on server.cfg's order.
--
-- A required piece still missing well after the server booted is said once in the console, naming
-- it and what to do; the moment it shows up the script starts. A target resource is never waited
-- for: without one gg.target answers with gg_lib's own press-E interaction (bridge/target/_native).
--
-- The fxmanifest says the oldest gg_lib the script works with: gg_lib_version '1.1.0'. On an older
-- gg_lib the gate never opens, one red line says so, and so does the script's /ggsettings page.
-- More pieces to wait for: gg_lib_require 'inventory' (a bridge category) or a resource name.
--
-- init.lua loads this for every script, so a too-old gg_lib is said as the script starts. Nothing
-- else happens until the script calls gg.ready: a script without it runs as it always did.

local RESOURCE = GetCurrentResourceName()
local GG_LIB   = "gg_lib"
local DOWNLOAD = "https://github.com/GGStudioCFX/gg_lib/releases/latest"

local ready = setmetatable({}, {
    __call = function(self, fn) return self.add(fn) end,
})

gg.ready = ready

--------------------------------------------------
-- MARK: Versions
--------------------------------------------------

-- "1.1.0", "v1.1", "1.1.0-beta.2" -> { 1, 1, 0, pre = { "beta", 2 } }; nil when it is no version.
local function parse(text)
    if type(text) ~= "string" and type(text) ~= "number" then return nil end

    text = tostring(text):match("^%s*[vV]?(.-)%s*$"):gsub("%+.*$", "")

    local core, pre = text:match("^(%d+[%d%.]*)%-?(.*)$")
    if not core or core:find("..", 1, true) or core:sub(-1) == "." then return nil end

    local parts = {}
    for part in core:gmatch("%d+") do parts[#parts + 1] = tonumber(part) end
    if #parts > 3 then return nil end

    for index = #parts + 1, 3 do parts[index] = 0 end

    if pre ~= "" then
        parts.pre = {}
        for id in pre:gmatch("[^%.]+") do parts.pre[#parts.pre + 1] = tonumber(id) or id end
    end

    return parts
end

-- -1, 0 or 1 as a is older, the same or newer than b (semver order: 1.0.34 < 1.1.0 < 1.1.10, and a
-- pre-release before its release); nil when either is not a version.
function ready.compareVersions(a, b)
    local x, y = parse(a), parse(b)
    if not x or not y then return nil end

    for index = 1, 3 do
        if x[index] ~= y[index] then return x[index] < y[index] and -1 or 1 end
    end

    if not x.pre or not y.pre then
        if x.pre == y.pre then return 0 end
        return x.pre and -1 or 1
    end

    for index = 1, math.max(#x.pre, #y.pre) do
        local p, q = x.pre[index], y.pre[index]

        if p == nil then return -1 end
        if q == nil then return 1 end

        if p ~= q then
            local pn, qn = type(p) == "number", type(q) == "number"

            if pn ~= qn then return pn and -1 or 1 end

            return p < q and -1 or 1
        end
    end

    return 0
end

local need = GetResourceMetadata(RESOURCE, "gg_lib_version", 0)
local have = GetResourceMetadata(GG_LIB, "version", 0)

if need == "" then need = nil end

ready.version = { need = need, have = have, ok = true, unreadable = need ~= nil and parse(need) == nil }

if need and ready.compareVersions(have, need) == -1 then
    ready.version.ok = false

    print(("^1[gg_lib] %s needs gg_lib %s or newer, this server has %s. It will not start until gg_lib is updated: %s^0")
        :format(RESOURCE, need, have, DOWNLOAD))
end

--------------------------------------------------
-- MARK: Pieces
--------------------------------------------------

local bridgeManifest

local function categories()
    if bridgeManifest == nil then
        local source = LoadResourceFile(GG_LIB, "bridge/manifest.lua")
        local chunk = source and load(source, "@@gg_lib/bridge/manifest.lua", "t", {})
        local ok, value = pcall(chunk or function() end)

        bridgeManifest = ok and type(value) == "table" and value or {}
    end

    return bridgeManifest.categories or {}, bridgeManifest.client_only or {}
end

-- gg_lib_require 'inventory' / gg_lib_requires { 'inventory', 'gg_x_props' } (FXServer keeps the
-- second as gg_lib_require), plus every resource the settings schema's requires list does not mark
-- optional.
local function declared()
    local out, seen = {}, {}

    local function take(name)
        if type(name) == "string" and name ~= "" and not seen[name] then
            seen[name] = true
            out[#out + 1] = name
        end
    end

    for _, key in ipairs({ "gg_lib_require", "gg_lib_requires" }) do
        for index = 0, GetNumResourceMetadata(RESOURCE, key) - 1 do
            take(GetResourceMetadata(RESOURCE, key, index))
        end
    end

    local info = type(settings) == "table" and type(settings.info) == "table" and settings.info.requires
    local resources = type(info) == "table" and info.resources or {}

    for index = 1, #resources do
        if type(resources[index]) == "table" and not resources[index].optional then take(resources[index].name) end
    end

    return out
end

-- The script carries gg_lib's settings module (gg_lib 'settings').
function ready._hasSettings()
    return type(settings) == "table" and type(settings.isResolved) == "function" and type(settings.generic) == "table"
end

local function bridgeUp(category)
    return function()
        local status = rawget(gg, "bridge_status")
        status = status and status[category]

        return status ~= nil and status.loaded == true and not status.stub
    end
end

local function bridgeWhy(category, candidates)
    return function()
        local status = rawget(gg, "bridge_status")
        status = status and status[category]

        if status and status.source == "stored" then
            return ("the %s picked on the Bridges page, %s, is not started"):format(category, tostring(status.resource))
        end

        return ("no %s is running (start one of: %s)"):format(category, table.concat(candidates, ", "))
    end
end

-- Rebuilt on every look: cheap, and a schema or bridge that changes is always read as it is now.
local function pieces()
    local list = {}

    local function add(id, test, why)
        list[#list + 1] = { id = id, test = test, why = why }
    end

    add("gg_lib", function() return GetResourceState(GG_LIB) == "started" end, "gg_lib is not started (ensure gg_lib)")

    local known, clientOnly = categories()
    local wanted = {}

    -- Bridges are only loaded in the default mode (no gg_lib_mode 'modules'); the framework is then
    -- always needed, every other category only when the script asks for it.
    if type(rawget(gg, "bridge_status")) == "table" then wanted[1] = "framework" end

    for _, name in ipairs(declared()) do
        if known[name] then
            if wanted[1] == "framework" and name ~= "framework" and not (gg.context == "server" and clientOnly[name]) then
                wanted[#wanted + 1] = name
            end
        else
            add(name, function() return GetResourceState(name) == "started" end, ("%s is not started (ensure %s)"):format(name, name))
        end
    end

    for _, category in ipairs(wanted) do
        add(category, bridgeUp(category), bridgeWhy(category, known[category] or {}))
    end

    if ready._pieces then ready._pieces(add) end

    return list
end

local function missingNow()
    local out = {}

    for _, piece in ipairs(pieces()) do
        local ok, up = pcall(piece.test)

        if not ok or not up then out[#out + 1] = piece end
    end

    return out
end

--------------------------------------------------
-- MARK: Gate
--------------------------------------------------

local queue, open, watching, warned = {}, false, false, false
local startedAt = GetGameTimer()

local function run(fn)
    CreateThread(function()
        local ok, err = xpcall(fn, debug.traceback)

        if not ok then
            print(("^1[gg_lib] %s: a gg.ready function failed: %s^0"):format(RESOURCE, tostring(err)))
        end
    end)
end

local function check()
    if open then return true end
    if not ready.version.ok then return false end

    local missing = missingNow()

    if #missing == 0 then
        open = true

        if warned then print(("[gg_lib] %s: everything it needs is up now, starting it"):format(RESOURCE)) end

        local list = queue
        queue = {}

        for index = 1, #list do run(list[index]) end

        return true
    end

    if not warned and ready._late and ready._late(GetGameTimer() - startedAt) then
        local said = {}

        for _, piece in ipairs(missing) do
            local why = piece.why
            if type(why) == "function" then why = why() end
            if why then said[#said + 1] = why end
        end

        -- A piece without words (the player still choosing a character) is waited for quietly.
        if #said > 0 then
            warned = true

            print(("^3[gg_lib] %s has not started yet: %s. It starts by itself as soon as %s.^0")
                :format(RESOURCE, table.concat(said, "; "), #said == 1 and "that is up" or "they are up"))
        end
    end

    return false
end

local function watch()
    if watching or open or not ready.version.ok then return end
    watching = true

    CreateThread(function()
        while not check() do
            if not ready.version.ok then return end

            Wait(warned and 2000 or 500)
        end
    end)
end

-- A late framework, inventory or target is put in by init.lua's own handler; look again on the next
-- tick instead of waiting for the next round.
AddEventHandler(gg.context == "server" and "onResourceStart" or "onClientResourceStart", function()
    if watching and not open then SetTimeout(0, check) end
end)

--------------------------------------------------
-- MARK: API
--------------------------------------------------

-- Runs fn once, in its own thread, when the script has everything it needs; at once (next tick)
-- if it already has. Functions run in the order they were given; an error is printed, never thrown.
function ready.add(fn)
    if type(fn) ~= "function" then error("gg.ready expects a function", 3) end

    ready.used = true

    if ready._added then ready._added() end

    if open then
        run(fn)
        return
    end

    queue[#queue + 1] = fn
    watch()
end

-- Looks now, so it answers right in a script that never queued a function.
function ready.isReady()
    return open or check()
end

-- Holds the calling thread until the script is ready; false after timeoutMs, if one is given.
function ready.await(timeoutMs)
    if open then return true end

    ready.used = true

    if ready._added then ready._added() end

    watch()

    local started = GetGameTimer()

    while not open do
        if timeoutMs and GetGameTimer() - started >= timeoutMs then return false end

        Wait(100)
    end

    return true
end

-- { ready, missing = { ids }, version = { need, have, ok } } -- for a debug print or a dev page.
function ready.status()
    local missing = {}
    local isOpen = open or check()

    if not isOpen and ready.version.ok then
        for _, piece in ipairs(missingNow()) do missing[#missing + 1] = piece.id end
    end

    return {
        ready   = isOpen,
        missing = missing,
        version = { need = ready.version.need, have = ready.version.have, ok = ready.version.ok },
    }
end
