-- gg.npc: a ped says hello the way a person does. The player comes within a few metres and stays a moment (walking
-- past says nothing), he greets once, and then he stays quiet toward that player for a while, however often they walk
-- in and out. There is no goodbye. Opening his card counts: it says hello only when he has not already, and a hello
-- there is his greeting.
--
--   -- every beat from the loop that watches the ped:
--   local spoke = gg.npc.greet(ped, "lodge_clerk", {
--       range    = 5.0,      -- metres from him
--       dwell    = 1000,     -- ms the player stays that near first
--       cooldown = 300000,   -- ms he stays quiet toward the player after
--       speech   = { name = "GENERIC_HOWS_IT_GOING", param = "SPEECH_PARAMS_FORCE" }, -- or "GENERIC_HI", or false
--       gesture  = { dict = "gestures@m@standing@fat", clip = "gesture_hello" },     -- or false
--   })
--
--   -- the player opened his card: no range or wait, and the quiet time still holds
--   gg.npc.greet(ped, nil, { now = true, speech = "GENERIC_HI", gesture = false })
--
--   gg.npc.greeted(keyOrPed)   -- true while he is quiet toward the player
--   gg.npc.forget(keyOrPed)    -- his next greet starts over
--
-- `key` names the greeting, so a row's tag keeps its quiet time when the ped is spawned again. Left nil it is the key
-- an earlier call gave this ped, else the ped itself. A call without `cooldown` uses the one the key was last given.
-- Returns true when he greeted, else false and why: "gone", "far", "waiting", "quiet", or "stayed" (the player came
-- near in the quiet time and has not left since: no late hello). Client only, kept in the calling script's Lua state.

gg.npc = gg.npc or {}

local npc = gg.npc

-- MARK: greet (gg_hunting keeps this part word for word, for a gg_lib without it)

local RANGE = 5.0         -- m
local DWELL = 1000        -- ms
local COOLDOWN = 300000   -- ms
local SPEECH = { name = "GENERIC_HI", param = "SPEECH_PARAMS_FORCE" }
local GESTURE = { dict = "gestures@m@standing@fat", clip = "gesture_hello" }

local states = {} -- [key] = { near = when the player came within range, spoke = his last hello, cooldown = ms }
local keys = {}   -- [ped] = the key a call gave him last

local function keyOf(ped, key)
    if key ~= nil then
        if ped then keys[ped] = key end
        return key
    end
    return ped and keys[ped] or ped
end

local function lineOf(speech, param)
    if speech == false then return nil end
    if type(speech) == "string" and speech ~= "" then return speech, param or SPEECH.param end
    if type(speech) == "table" and type(speech.name) == "string" and speech.name ~= "" then
        return speech.name, speech.param or param or SPEECH.param
    end
    return SPEECH.name, param or SPEECH.param
end

local function wave(ped, gesture)
    if gesture == false then return end
    gesture = type(gesture) == "table" and gesture or GESTURE
    local dict, clip = gesture.dict or gesture[1], gesture.clip or gesture[2]
    if type(dict) ~= "string" or type(clip) ~= "string" or not gg.util.loadAnimDict(dict) then return end
    if not DoesEntityExist(ped) then return end
    -- Never over a scenario: his hands hold its prop (a clipboard, a cup), and a wave over it can make him drop it.
    if IsPedUsingAnyScenario(ped) then return end
    TaskPlayAnim(ped, dict, clip, 8.0, -8.0, 1000, 49, 0.0, false, false, false)
    RemoveAnimDict(dict) -- the playing wave holds its clip; the dictionary goes once it is not needed
end

--- He says hello once (the top of this file). True when he greeted, else false and why.
function npc.greet(ped, key, opts)
    opts = type(opts) == "table" and opts or {}
    key = keyOf(ped, key)
    if key == nil then return false, "gone" end

    local state = states[key]
    if not state then
        state = {}
        states[key] = state
    end
    local cooldown = tonumber(opts.cooldown) or state.cooldown or COOLDOWN
    state.cooldown = cooldown

    if not ped or ped == 0 or not DoesEntityExist(ped) or IsEntityDead(ped) then
        state.near = nil
        if ped then keys[ped] = nil end
        return false, "gone"
    end

    local now = GetGameTimer()
    if not opts.now then
        local player = opts.player or PlayerPedId()
        if #(GetEntityCoords(player) - GetEntityCoords(ped)) > (tonumber(opts.range) or RANGE) then
            state.near = nil
            return false, "far"
        end
        state.near = state.near or now
    end

    if state.spoke and now - state.spoke < cooldown then return false, "quiet" end
    if not opts.now then
        if state.spoke and state.near < state.spoke + cooldown then return false, "stayed" end
        if now - state.near < (tonumber(opts.dwell) or DWELL) then return false, "waiting" end
    end

    state.spoke = now
    local name, param = lineOf(opts.speech, opts.param)
    if name then
        SetPedTalk(ped)
        PlayAmbientSpeech1(ped, name, param)
    end
    wave(ped, opts.gesture)
    return true
end

--- True while `key` (or the ped an earlier call named it for) is quiet toward the player after a hello.
function npc.greeted(key)
    local state = states[keys[key] or key]
    return state ~= nil and state.spoke ~= nil and GetGameTimer() - state.spoke < (state.cooldown or COOLDOWN)
end

--- Forgets `key` (or the ped an earlier call named it for): his next greet starts over.
function npc.forget(key)
    local name = keys[key] or key
    states[name] = nil
    for ped, of in pairs(keys) do
        if of == name or ped == key then keys[ped] = nil end
    end
end

-- MARK: end of greet
