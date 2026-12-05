-- gg.request: load a model, anim dict, particle asset, audio bank and the rest,
-- and wait for it. One call per kind:
--
--   local hash = gg.request.model("prop_cs_cardbox_01")      -- or a hash; nil if it can't load
--   if gg.request.anim("mp_common") then TaskPlayAnim(...) end
--   gg.request.ptfx("core")  gg.request.audioBank("DLC_HEIST_HACKING_SNAKE_SOUNDS")
--   gg.request.animSet("move_m@drunk@a")  gg.request.weaponAsset(`WEAPON_PISTOL`)
--   gg.request.textureDict("commonmenu")  local movie = gg.request.scaleform("MP_BIG_MESSAGE_FREEMODE")
--
-- Each takes (name, timeoutMs?) (default 10 s) and returns the loaded name, hash
-- or scaleform handle, or nil with one warning naming the script. Something
-- already loaded returns at once, without a thread. Two calls for the same asset
-- at the same time share one load. One thread per script checks every asset
-- still loading each frame and ends when the last one is in. A model or weapon
-- that isn't in the game, or an anim dict that doesn't exist, fails at once
-- instead of waiting out the timeout. Must be called from a thread (it waits).
-- A loaded asset is not released for you; one that timed out is.

gg.request = gg.request or {}

local RESOURCE = GetCurrentResourceName()

local DEFAULT_TIMEOUT = 10000
local REASK_MS = 1000   -- ask the streamer again this often while an asset is still loading

local pending = {}           -- "kind:key" -> entry, for the kinds that share one load
local list, listN = {}, 0    -- every entry still loading
local loading = false

local function warn(message, ...)
    print(("^3[gg.request] %s: " .. message .. "^7"):format(RESOURCE, ...))
end

-- MARK: Kinds

local function text(name)
    if type(name) == "string" and name ~= "" then return name end

    return nil
end

local function hash(name)
    if type(name) == "number" then return name end
    if type(name) == "string" and name ~= "" then return GetHashKey(name) end

    return nil
end

-- key(name): what the natives take. exists(key): false when it can't ever load.
-- ask(key): start loading; may return a handle. done(key, handle): loaded yet?
-- give(key, handle): what the caller gets. drop(key, handle): release after a timeout.
local KINDS = {
    model = {
        label  = "model",
        key    = hash,
        exists = function(key) return IsModelInCdimage(key) or IsModelValid(key) end,
        ask    = function(key) RequestModel(key) end,
        done   = function(key) return HasModelLoaded(key) end,
        drop   = function(key) SetModelAsNoLongerNeeded(key) end,
    },
    anim = {
        label  = "anim dict",
        key    = text,
        exists = function(key) return DoesAnimDictExist(key) end,
        ask    = function(key) RequestAnimDict(key) end,
        done   = function(key) return HasAnimDictLoaded(key) end,
        drop   = function(key) RemoveAnimDict(key) end,
    },
    animSet = {
        label = "anim set",
        key   = text,
        ask   = function(key) RequestAnimSet(key) end,
        done  = function(key) return HasAnimSetLoaded(key) end,
        drop  = function(key) RemoveAnimSet(key) end,
    },
    ptfx = {
        label = "particle asset",
        key   = text,
        ask   = function(key) RequestNamedPtfxAsset(key) end,
        done  = function(key) return HasNamedPtfxAssetLoaded(key) end,
        drop  = function(key) RemoveNamedPtfxAsset(key) end,
    },
    -- An audio bank loads by asking until the answer is yes.
    audioBank = {
        label = "audio bank",
        key   = text,
        ask   = function() end,
        done  = function(key) return RequestScriptAudioBank(key, false) end,
        drop  = function(key) ReleaseNamedScriptAudioBank(key) end,
    },
    weaponAsset = {
        label  = "weapon asset",
        key    = hash,
        exists = function(key) return IsWeaponValid(key) end,
        ask    = function(key) RequestWeaponAsset(key, 31, 0) end,
        done   = function(key) return HasWeaponAssetLoaded(key) end,
        drop   = function(key) RemoveWeaponAsset(key) end,
    },
    textureDict = {
        label = "texture dict",
        key   = text,
        ask   = function(key) RequestStreamedTextureDict(key, false) end,
        done  = function(key) return HasStreamedTextureDictLoaded(key) end,
        drop  = function(key) SetStreamedTextureDictAsNoLongerNeeded(key) end,
    },
    -- Every request makes a new movie, so two callers never share one.
    scaleform = {
        label  = "scaleform",
        key    = text,
        single = true,
        ask    = function(key) return RequestScaleformMovie(key) end,
        done   = function(_, handle) return handle ~= nil and handle ~= 0 and HasScaleformMovieLoaded(handle) end,
        give   = function(_, handle) return handle end,
        drop   = function(_, handle) if handle and handle ~= 0 then SetScaleformMovieAsNoLongerNeeded(handle) end end,
    },
}

local function give(kind, key, handle)
    if kind.give then return kind.give(key, handle) end

    return key
end

-- MARK: Loop

local function forget(index)
    local entry = list[index]

    list[index] = list[listN]
    list[listN] = nil
    listN = listN - 1

    if entry.id then pending[entry.id] = nil end
end

local function settle(entry, result)
    local waiters = entry.waiters

    for i = 1, entry.n do
        local waiter = waiters[i]

        waiters[i] = nil
        waiter:resolve(result)
    end

    entry.n = 0
end

-- Lets go of the callers whose timeout has passed. True when none are left.
local function expire(entry, now)
    local waiters, deadlines, timeouts = entry.waiters, entry.deadlines, entry.timeouts
    local kept = 0

    for i = 1, entry.n do
        local waiter = waiters[i]

        if deadlines[i] <= now then
            if not entry.warned then
                entry.warned = true
                warn("%s '%s' did not load in %d ms", entry.kind.label, tostring(entry.name), timeouts[i])
            end

            waiter:resolve(nil)
        else
            kept = kept + 1
            waiters[kept], deadlines[kept], timeouts[kept] = waiter, deadlines[i], timeouts[i]
        end
    end

    for i = kept + 1, entry.n do waiters[i], deadlines[i], timeouts[i] = nil, nil, nil end

    entry.n = kept

    return kept == 0
end

local function wake()
    if loading then return end

    loading = true

    CreateThread(function()
        while listN > 0 do
            local now = GetGameTimer()

            -- Backwards, so forget() only moves an entry this pass already looked at.
            for i = listN, 1, -1 do
                local entry = list[i]
                local kind = entry.kind

                if kind.done(entry.key, entry.handle) then
                    forget(i)
                    settle(entry, give(kind, entry.key, entry.handle))
                elseif expire(entry, now) then
                    forget(i)
                    kind.drop(entry.key, entry.handle)
                elseif not kind.single and now - entry.asked >= REASK_MS then
                    entry.asked = now
                    kind.ask(entry.key)
                end
            end

            Wait(0)
        end

        loading = false
    end)
end

-- MARK: Calls

local function load(kindName, name, timeout)
    local kind = KINDS[kindName]
    local key = kind.key(name)

    if key == nil then
        warn("gg.request.%s needs a name, got %s", kindName, tostring(name))

        return nil
    end

    if not kind.single and kind.done(key) then return give(kind, key) end

    if kind.exists and not kind.exists(key) then
        warn("%s '%s' is not in this game", kind.label, tostring(name))

        return nil
    end

    timeout = tonumber(timeout) or DEFAULT_TIMEOUT

    local id = not kind.single and (kindName .. ":" .. tostring(key)) or nil
    local entry = id and pending[id]
    local now = GetGameTimer()

    if not entry then
        entry = {
            kind = kind, key = key, name = name, id = id, asked = now,
            waiters = {}, deadlines = {}, timeouts = {}, n = 0,
        }

        entry.handle = kind.ask(key)

        if id then pending[id] = entry end

        listN = listN + 1
        list[listN] = entry

        wake()
    end

    local waiter = promise.new()
    local n = entry.n + 1

    entry.n = n
    entry.waiters[n], entry.deadlines[n], entry.timeouts[n] = waiter, now + timeout, timeout

    return Citizen.Await(waiter)
end

for kindName in pairs(KINDS) do
    gg.request[kindName] = function(name, timeout)
        return load(kindName, name, timeout)
    end
end

-- Longer spellings, kept so code that writes them out still works.
gg.request.animDict = gg.request.anim
gg.request.namedPtfxAsset = gg.request.ptfx
gg.request.streamedTextureDict = gg.request.textureDict
gg.request.scaleformMovie = gg.request.scaleform

-- How many assets this script is still waiting on.
function gg.request.loading()
    return listN
end

-- Everything still loading gives up when the script stops (its threads are gone with it).
AddEventHandler("onResourceStop", function(resource)
    if resource ~= RESOURCE then return end

    for i = listN, 1, -1 do
        local entry = list[i]

        forget(i)
        settle(entry, nil)
    end
end)
