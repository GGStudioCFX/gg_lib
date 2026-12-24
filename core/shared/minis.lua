-- Mini scripts: small GG scripts that ship inside gg_lib (minis/<folder>/), each off until the owner
-- turns it on in /ggsettings, under Mini Scripts.
--
-- A mini script is written like any other GG script. It gets its own globals, its own gg, its own
-- settings page and its own name (gg_cityhall), all inside gg_lib's resource, so the rest of gg_lib
-- treats that name as a started script. Loaded by core/server/minis.lua and core/client/minis.lua.
--
-- minis/<folder>/mini.lua returns { id, version, gg_lib_version, shared = {...}, server = {...}, client = {...} }.
-- This file is the first script of the resource: what is global here is Lua's and FiveM's own, and
-- everything after it belongs to gg_lib and stays out of a mini script's sight.

local LIB = "gg_lib"

GGMinis = { FOLDERS = { "cityhall" } }

local base = {}
for name in pairs(_G) do base[name] = true end

local loadNative = Citizen.LoadNative
local active = {} -- id -> definition, once its page or its client is loaded

-- MARK: A mini script by its own name

local stateOf, metaOf, metaCountOf, fileOf, invokerOf =
    GetResourceState, GetResourceMetadata, GetNumResourceMetadata, LoadResourceFile, GetInvokingResource

local caller = nil -- the mini script whose call into gg_lib is running right now

local function metaList(def, key)
    if key == "shared_script" then return { "@gg_lib/init.lua" } end

    local value = def.meta[key]

    if type(value) == "table" then return value end

    return value ~= nil and { value } or {}
end

function GetResourceState(name)
    if active[name] then return "started" end

    return stateOf(name)
end

function GetNumResourceMetadata(name, key)
    if active[name] then return #metaList(active[name], key) end

    return metaCountOf(name, key)
end

function GetResourceMetadata(name, key, index)
    if active[name] then return metaList(active[name], key)[(index or 0) + 1] end

    return metaOf(name, key, index)
end

function LoadResourceFile(name, path)
    if active[name] then return fileOf(LIB, active[name].root .. path) end

    return fileOf(name, path)
end

function GetInvokingResource()
    return caller or invokerOf()
end

function GGMinis.isActive(id)
    return active[id] ~= nil
end

--- A real script of that name on the server wins over the one in here.
function GGMinis.isTaken(id)
    local state = stateOf(id)

    return state == "started" or state == "starting"
end

--- minis/<folder>/mini.lua, or nil and why.
function GGMinis.define(folder)
    local root = ("minis/%s/"):format(folder)
    local chunk, err = load(fileOf(LIB, root .. "mini.lua") or "", ("@@%s/%smini.lua"):format(LIB, root), "t", {})
    local def = chunk and chunk()

    if type(def) ~= "table" or type(def.id) ~= "string" then return nil, err or "it has no mini.lua" end

    def.root = root
    def.meta = { version = def.version, gg_lib_version = def.gg_lib_version, gg_lib = "settings", gg_lib_mode = def.mode }

    return def
end

-- MARK: Its own globals

-- The name gg_lib stops and starts under is, to the mini script, its own.
local LIFECYCLE = {
    onResourceStop = true, onResourceStart = true, onClientResourceStop = true, onClientResourceStart = true,
    onServerResourceStop = true, onServerResourceStart = true, onResourceStarting = true,
}

-- Runs fn as the mini script `id`: who is calling is read before the first wait, so it is set until then only.
local function runAs(id, fn, ...)
    local args, result, waiting = table.pack(...), nil, nil

    Citizen.CreateThreadNow(function()
        caller = id
        result = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
        caller = nil

        if waiting then waiting:resolve(true) end
    end)

    caller = nil

    if not result then
        waiting = promise.new()
        Citizen.Await(waiting)
    end

    if not result[1] then error(result[2], 0) end

    return table.unpack(result, 2, result.n)
end

local function exportsOf(id)
    return setmetatable({}, {
        __index = function(_, resource)
            if resource ~= LIB then return exports[resource] end

            return setmetatable({}, {
                __index = function(_, name)
                    return function(_, ...) return runAs(id, function(...) return exports[LIB][name](nil, ...) end, ...) end
                end,
            })
        end,
        __call = function(_, name, fn)
            AddEventHandler(("__cfx_export_%s_%s"):format(id, name), function(setCB) setCB(fn) end)
        end,
    })
end

local function environment(def, extra)
    local id = def.id
    local env, absent = {}, {}

    setmetatable(env, {
        __index = function(_, name)
            if name == "source" then return _G.source end
            if absent[name] then return nil end

            local value = _G[name]

            -- gg_lib's own globals (its settings, its gg) are not the mini script's.
            if value ~= nil and not base[name] and not (type(name) == "string" and loadNative(name)) then value = nil end

            if value == nil then absent[name] = true else rawset(env, name, value) end

            return value
        end,
        __newindex = function(_, name, value)
            absent[name] = nil
            rawset(env, name, value)
        end,
    })

    env._G = env
    env.exports = exportsOf(id)
    env.GetCurrentResourceName = function() return id end
    env.GetResourceState, env.GetResourceMetadata, env.GetNumResourceMetadata = GetResourceState, GetResourceMetadata, GetNumResourceMetadata
    env.LoadResourceFile, env.GetInvokingResource = LoadResourceFile, GetInvokingResource

    -- A phone or tablet opens the app's page and answers it by the resource folder it is in, which is gg_lib.
    local function forDevice(target)
        return setmetatable({ GetCurrentResourceName = GetCurrentResourceName, AddEventHandler = AddEventHandler }, {
            __index    = target,
            __newindex = function(_, name, value) target[name] = value end,
        })
    end

    env.load = function(chunk, name, mode, ...)
        local target = env

        if select("#", ...) > 0 then target = (...) end

        if target and type(name) == "string" and (name:find("/bridge/phone/", 1, true) or name:find("/bridge/tablet/", 1, true)) then
            target = forDevice(target)
        end

        return load(chunk, name, mode, target)
    end

    env.AddEventHandler = function(name, fn)
        if not LIFECYCLE[name] or type(fn) ~= "function" then return AddEventHandler(name, fn) end

        return AddEventHandler(name, function(resource, ...) return fn(resource == LIB and id or resource, ...) end)
    end

    -- What it keeps on the player's computer never meets gg_lib's own keys.
    for _, name in ipairs({ "SetResourceKvp", "SetResourceKvpInt", "SetResourceKvpFloat", "GetResourceKvpString", "GetResourceKvpInt", "GetResourceKvpFloat", "DeleteResourceKvp" }) do
        env[name] = function(key, ...) return _G[name](("%s:%s"):format(id, key), ...) end
    end

    for name, value in pairs(extra or {}) do rawset(env, name, value) end

    return env
end

-- MARK: Loading

--- Runs a mini script's files for one side ("server" or "client"). True, or false and why.
function GGMinis.run(def, side, extra)
    active[def.id] = def

    local env = environment(def, extra)

    local function file(path)
        local source = fileOf(LIB, path)

        if not source then error(("%s is missing"):format(path), 0) end

        local chunk, err = load(source, ("@@%s/%s"):format(LIB, path), "t", env)

        if not chunk then error(err, 0) end

        chunk()
    end

    local ok, err = xpcall(function()
        file("init.lua")

        for _, path in ipairs(def.shared or {}) do file(def.root .. path) end
        for _, path in ipairs(def[side] or {}) do file(def.root .. path) end
    end, function(problem) return debug.traceback(tostring(problem), 2) end)

    if not ok then
        active[def.id] = nil

        return false, err
    end

    def.env = env

    return true
end

--- The switch every client watches: GlobalState[GGMinis.key(id)] is true while the mini script is on.
function GGMinis.key(id)
    return ("gg_mini:%s"):format(id)
end
