-- gg.npc: a ped says hello the way a person does (greet), and keeps busy until someone walks up (work, further down). The player comes within a few metres and stays a moment (walking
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

-- MARK: work
--
-- Sag 12-23: "having all the NPCs feel like they're interacting on their own, and then when you walk up, then they say
-- hello ... they look at you." Sag 12-24: "the turning around is a little jank. I think them just doing an animation scene
-- when you walk up is so much more dynamic and better." A ped keeps busy with something of his own; the player walks up and
-- he stops, his head follows them, hello. They leave: goodbye, and he gets on with it. He never turns: he stands as he was
-- placed. What he held goes to his pocket or is lowered in his hand, so nothing vanishes in front of them.
--
--   gg.npc.work(ped, {
--       scene = "GG_SWEEP",                 -- one of npc.SCENES, any GTA scenario, or nil (he just stands)
--       home  = vector4(x, y, z, heading),  -- only its heading is read; his spot is where he stands now
--       greet = 4.5, leave = 3.0,           -- metres: notices the player, says goodbye as they walk off past it
--       once  = true,                       -- says his hello the first time only
--       speech = { enabled = true, onEnter = { name, param, anim = "dict|clip" }, onExit = {...} }, -- his hello and goodbye
--   })
--
-- One loop per ped; it ends by itself when the ped is deleted, and takes what he held with him. While gg.payout has his
-- hands (he holds the player's pay) he does no work of his own.
--
-- A scene: dict and clip (looped), idles played between them every so often, props { model, bone, offset, rotation }.
--   low       the props that stay in his hand while someone is with him, by number: true (as held), or { bone, offset,
--             rotation } to hold it another way
--   near      true: with someone there he goes on with his plain clip (no idles)
--   pay       as low, for the pay: his right hand is free then
--   away_clip the hand goes to his pocket with it
--   one_of    he carries one of these props, picked as he is spawned
--   arms      the clips move his arms only

npc.SCENES = {
    GG_SWEEP = {
        label = "Sweeping Up",
        dict = "amb@world_human_janitor@male@base", clip = "base",
        idles = { { "amb@world_human_janitor@male@idle_a", "idle_a" }, { "amb@world_human_janitor@male@idle_a", "idle_b" }, { "amb@world_human_janitor@male@idle_a", "idle_c" } },
        every = { 3000, 7000 },
        props = { { "prop_tool_broom", 28422, -0.005, 0.0, 0.0, 0.0, 0.0, 0.0 } },
        -- Sag 12-24: "I like the broom. I don't know if the broom needs to despawn out of his hand and respawn. I would say
        -- just idle animation." He stands with it, and shifts it to his left to hand over the pay.
        near = true, low = { true }, pay = { { 60309, 0.165, 0.0, 0.074, -65.1, 135.0, -139.7 } },
    },
    GG_MAP = {
        label = "Checking a Route Map",
        dict = "amb@world_human_tourist_map@male@base", clip = "base",
        idles = { { "amb@world_human_tourist_map@male@idle_a", "idle_a" }, { "amb@world_human_tourist_map@male@idle_a", "idle_b" }, { "amb@world_human_tourist_map@male@idle_b", "idle_d" } },
        every = { 5000, 12000 },
        props = { { "prop_tourist_map_01", 28422, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 } },
    },
    GG_NOTES = {
        label = "Writing Down Calls",
        dict = "missheistdockssetup1clipboard@base", clip = "base",
        idles = { { "missheistdockssetup1clipboard@idle_a", "idle_a" }, { "missheistdockssetup1clipboard@idle_a", "idle_b" }, { "missheistdockssetup1clipboard@idle_a", "idle_c" } },
        every = { 4000, 9000 },
        props = {
            { "prop_notepad_01", 18905, 0.1, 0.02, 0.05, 10.0, 0.0, 0.0 },
            { "prop_pencil_01", 58866, 0.11, -0.02, 0.001, -120.0, 0.0, 0.0 },
        },
        low = { true }, -- the pad down at his side, the pencil away
    },
    -- His arms only: the clip is a bus passenger's, whose legs sit on nothing (Sag 12-23, the taxi office).
    GG_TABLET = {
        label = "Going Over a Tablet",
        arms = true,
        dict = "amb@code_human_in_bus_passenger_idles@female@tablet@base", clip = "base",
        idles = { { "amb@code_human_in_bus_passenger_idles@female@tablet@idle_a", "idle_a" }, { "amb@code_human_in_bus_passenger_idles@female@tablet@idle_a", "idle_b" } },
        every = { 5000, 11000 },
        props = { { "prop_cs_tablet", 60309, 0.03, 0.002, 0.0, 10.0, 160.0, 0.0 } },
        low = { true },
    },
    GG_GUARD = {
        label = "Keeping Watch, Radio",
        dict = "amb@world_human_stand_guard@male@base", clip = "base",
        idles = {
            { "amb@world_human_stand_guard@male@idle_a", "idle_a" }, { "random@arrests", "generic_radio_chatter", 49, 4500 },
            { "amb@world_human_stand_guard@male@idle_a", "idle_c" }, { "amb@world_human_stand_guard@male@idle_b", "idle_d" },
        },
        every = { 5000, 12000 },
    },
    -- Sag 12-24, the bus depot: "make him be on a phone and then when you walk up he puts it away".
    GG_PHONE = {
        label = "Texting, Puts the Phone Away",
        dict = "amb@world_human_stand_mobile@male@text@base", clip = "base",
        idles = { { "amb@world_human_stand_mobile@male@text@idle_a", "idle_a" }, { "amb@world_human_stand_mobile@male@text@idle_a", "idle_b" }, { "amb@world_human_stand_mobile@male@text@idle_a", "idle_c" } },
        every = { 5000, 11000 },
        props = { { "prop_npc_phone_02", 28422, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 } },
        away_clip = { dict = "cellphone@", clip = "cellphone_text_out", drop = 550, length = 900 },
    },
    -- Go Postal's dispatcher: counting parcels on the warehouse's own handheld.
    GG_SCANNER = {
        label = "Checking Parcels on a Scanner",
        dict = "amb@world_human_stand_mobile@male@text@base", clip = "base",
        idles = { { "amb@world_human_stand_mobile@male@text@idle_a", "idle_a" }, { "amb@world_human_stand_mobile@male@text@idle_a", "idle_b" }, { "amb@world_human_stand_mobile@male@text@idle_a", "idle_c" } },
        every = { 4000, 9000 },
        props = { { "w_am_digiscanner", 28422, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 } },
        away_clip = { dict = "cellphone@", clip = "cellphone_text_out", drop = 550, length = 900 },
    },
    -- Sag 12-24, the tow yard: "we already have 3 props that we could use. So we'll just use those": the gas can, the oil or
    -- the coolant he sells for roadside jobs, by its handle in his left hand the whole time; he talks on his radio, waves and
    -- pays with his right.
    GG_GASCAN = {
        label = "Holding Roadside Supplies",
        idles = { { "random@arrests", "generic_radio_chatter", 49, 4500 } },
        every = { 9000, 18000 },
        low = { true },
        one_of = {
            { "gg_service_gas_can", 60309, 0.107, -0.108, 0.095, -65.1, 135.0, -139.7 },
            { "gg_service_oil_jug", 60309, 0.177, -0.053, 0.096, -65.1, 135.0, -139.7 },
            { "gg_service_coolant_jug", 60309, 0.184, -0.049, 0.097, -65.1, 135.0, -139.7 },
        },
    },
}

local NOTICE    = { 60, 200 }   -- ms before he looks up
local GREET     = 4.5            -- m
local LEAVE     = 3.0            -- m
local AWAY      = 1.5            -- m they walk back from their nearest to him before it counts as leaving
local LOOK      = 4000           -- ms between asking his head to follow
local BYE       = 700            -- ms the goodbye takes before he is back at work
local SHIFT     = 350            -- ms a thing takes from one hand to the other

local working = {} -- [ped] = his work

local function between(range) return math.random(range[1], range[2]) end

local function there(work)
    return working[work.ped] == work and DoesEntityExist(work.ped)
end

-- His words; the wave only with his hands free.
local function speak(work, name)
    local speech = work.speech
    local line = type(speech) == "table" and speech.enabled ~= false and speech[name] or nil
    if type(line) ~= "table" or not there(work) then return end
    if work.once and name == "onEnter" then
        if work.said then return end
        work.said = true
    end
    if type(line.name) == "string" and line.name ~= "" then
        PlayAmbientSpeech1(work.ped, line.name, line.param or "SPEECH_PARAMS_FORCE")
    end
    if work.held or type(line.anim) ~= "string" then return end
    local dict, clip = line.anim:match("^(.-)|(.+)$")
    if IsPedUsingAnyScenario(work.ped) then return end
    if dict and gg.util.loadAnimDict(dict) and there(work) then
        TaskPlayAnim(work.ped, dict, clip, 4.0, -2.0, -1, 48, 0.0, false, false, false)
        RemoveAnimDict(dict)
    end
end

local function pause(work, ms)
    local deadline = GetGameTimer() + ms
    while there(work) and GetGameTimer() < deadline do Wait(50) end
    return there(work)
end

local function dropProp(work, index)
    local prop = work.props[index]
    work.props[index] = nil
    if prop and DoesEntityExist(prop) then
        SetEntityAsMissionEntity(prop, true, true)
        DeleteEntity(prop)
    end
end

local function dropProps(work)
    for index in pairs(work.props) do dropProp(work, index) end
    work.hold = nil
end

local function attach(work, prop, bone, x, y, z, rx, ry, rz)
    AttachEntityToEntity(prop, work.ped, GetPedBoneIndex(work.ped, bone), x, y, z, rx, ry, rz, true, true, false, false, 2, true)
end

local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function unit(v) local n = math.max(#v, 0.0001) return vector3(v.x / n, v.y / n, v.z / n) end
local function mix(a, b, t) return vector3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t) end
local function cross(a, b) return vector3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end

-- A thing goes across to another hold (his other hand) from where it is, never a jump: its place and lean are worked out in
-- the new hand and eased to the hold's own.
local function shift(work, prop, to)
    local ped, bone = work.ped, to[1]
    local function hand(x, y, z) return GetPedBoneCoords(ped, bone, x, y, z) end

    local zero = hand(0.0, 0.0, 0.0)
    local hx, hy, hz = unit(hand(1.0, 0.0, 0.0) - zero), unit(hand(0.0, 1.0, 0.0) - zero), unit(hand(0.0, 0.0, 1.0) - zero)
    local function inHand(v) return vector3(dot(v, hx), dot(v, hy), dot(v, hz)) end

    local at = GetEntityCoords(prop)
    local from = inHand(at - zero)
    local fromX = inHand(GetOffsetFromEntityInWorldCoords(prop, 1.0, 0.0, 0.0) - at)
    local fromZ = inHand(GetOffsetFromEntityInWorldCoords(prop, 0.0, 0.0, 1.0) - at)

    local rx, ry, rz = math.rad(to[5]), math.rad(to[6]), math.rad(to[7])
    local cx, sx, cy, sy, cz, sz = math.cos(rx), math.sin(rx), math.cos(ry), math.sin(ry), math.cos(rz), math.sin(rz)
    local toX = vector3(cz * cy - sz * sx * sy, sz * cy + cz * sx * sy, -cx * sy)
    local toZ = vector3(cz * sy + sz * sx * cy, sz * sy - cz * sx * cy, cx * cy)
    -- The short way round.
    if dot(fromX, toX) < -0.5 then fromX = toX end

    local started = GetGameTimer()

    repeat
        local t = math.min(1.0, (GetGameTimer() - started) / SHIFT)
        t = t * t * (3.0 - 2.0 * t)
        local z = unit(mix(fromZ, toZ, t))
        local x = mix(fromX, toX, t)
        x = unit(x - vector3(z.x * dot(x, z), z.y * dot(x, z), z.z * dot(x, z)))
        local y = cross(z, x)
        local o = mix(from, vector3(to[2], to[3], to[4]), t)

        attach(work, prop, bone, o.x, o.y, o.z, math.deg(math.asin(math.max(-1.0, math.min(1.0, y.z)))), math.deg(math.atan(-x.z, z.z)), math.deg(math.atan(-y.x, y.y)))
        if t >= 1.0 then break end
        Wait(0)
    until not there(work) or not DoesEntityExist(prop)

    if there(work) and DoesEntityExist(prop) then attach(work, prop, table.unpack(to)) end
end

-- What he holds now: "work" (all of it, as he works), "low" (someone is with him) or "pay" (his right hand is free).
local function hold(work, how)
    if work.hold == how then return end

    local spec = work.spec
    local keeps = how == "low" and spec.low or how == "pay" and (spec.pay or spec.low) or nil
    local was = work.hold

    work.hold = how

    for index, p in ipairs(work.wants) do
        local prop = work.props[index]
        local place = { p[2], p[3], p[4], p[5], p[6], p[7], p[8] }
        local keep = how == "work" or keeps and keeps[index] or nil

        if type(keep) == "table" then place = keep end

        if not keep then
            dropProp(work, index)
        elseif prop and DoesEntityExist(prop) then
            if was and work.held_at[index] ~= place[1] then shift(work, prop, place) end
        elseif how == "work" then
            if not gg.util.loadModel(p[1]) or not there(work) then return dropProps(work) end
            local at = GetEntityCoords(work.ped)
            prop = CreateObject(joaat(p[1]), at.x, at.y, at.z - 2.0, false, false, false)
            SetModelAsNoLongerNeeded(joaat(p[1]))
            if prop == 0 then return dropProps(work) end
            work.props[index] = prop
            SetEntityCollision(prop, false, false)
            attach(work, prop, table.unpack(place))
        end

        work.held_at[index] = place[1]
        if not there(work) then return dropProps(work) end
    end
end

local function playClip(work, dict, clip, flag, ms)
    if not gg.util.loadAnimDict(dict) or not there(work) then return end
    TaskPlayAnim(work.ped, dict, clip, 4.0, -4.0, ms or -1, flag, 0.0, false, false, false)
    RemoveAnimDict(dict)
end

-- His work, played again whenever it stops. With the player there he does nothing of it, or only his plain clip.
local function busy(work, standing)
    local ped, spec = work.ped, work.spec

    if not spec then
        if not standing and work.scene and not IsPedUsingAnyScenario(ped) then TaskStartScenarioInPlace(ped, work.scene, 0, true) end
        return
    end

    if standing then
        if not spec.near then return end
        hold(work, "low")
        if there(work) and not IsEntityPlayingAnim(ped, spec.dict, spec.clip, 3) then playClip(work, spec.dict, spec.clip, spec.arms and 49 or 1) end
        return
    end

    -- One of them went (deleted by something else): all of it again.
    if work.hold == "work" then
        for index in ipairs(work.wants) do
            if not DoesEntityExist(work.props[index] or 0) then dropProps(work) break end
        end
    end

    hold(work, "work")
    if not there(work) then return end

    local now = GetGameTimer()
    local idle = work.idle

    if idle then
        if now < idle.till and IsEntityPlayingAnim(ped, idle.dict, idle.clip, 3) then return end
        work.idle = nil
    end

    if spec.idles and now >= work.nextIdle then
        work.turn = (work.turn or 0) % #spec.idles + 1
        local pick = spec.idles[work.turn]
        work.nextIdle = now + 60000
        playClip(work, pick[1], pick[2], pick[3] or (spec.arms and 48 or 0), pick[4])
        local length = pick[4] or math.max(1000, math.floor(GetAnimDuration(pick[1], pick[2]) * 1000) - 250)
        work.idle = { dict = pick[1], clip = pick[2], till = GetGameTimer() + length }
        work.nextIdle = work.idle.till + between(spec.every)
        return
    end

    if spec.dict and not IsEntityPlayingAnim(ped, spec.dict, spec.clip, 3) then playClip(work, spec.dict, spec.clip, spec.arms and 49 or 1) end
end

-- gg.payout only when this script loaded it: naming it here would load it into every script.
local function pays(ped, what)
    local payout = rawget(gg, "payout")
    return payout ~= nil and payout[what] ~= nil and payout[what](ped) == true
end

-- GTA's clipboard scenario lets its board fall where he stood.
local function leaveScenario(work)
    local ped = work.ped
    if not IsPedUsingAnyScenario(ped) then return end
    ClearPedTasks(ped)
    local deadline = GetGameTimer() + 3000
    while there(work) and IsPedUsingAnyScenario(ped) and GetGameTimer() < deadline do Wait(100) end
    if not there(work) then return end
    local at = GetEntityCoords(ped)
    local board = GetClosestObjectOfType(at.x, at.y, at.z, 1.5, joaat("p_amb_clipboard_01"), false, false, false)
    if board ~= 0 and not IsEntityAttached(board) and not NetworkGetEntityIsNetworked(board) then
        SetEntityAsMissionEntity(board, true, true)
        DeleteObject(board)
    end
end

-- His work put away: the clips blend out as his arms come down, what he keeps stays in his hand ("low", "pay"), the rest is
-- gone. `how` nil: his hands are emptied.
local function putDown(work, how)
    local ped, spec, idle = work.ped, work.spec, work.idle
    leaveScenario(work)
    work.idle = nil
    if not there(work) then return end
    -- Put away, not faded: the hand goes to his pocket and it is gone in there.
    local away = work.hold == "work" and spec and spec.away_clip
    if away and gg.util.loadAnimDict(away.dict) and there(work) then
        TaskPlayAnim(ped, away.dict, away.clip, 4.0, -4.0, -1, 48, 0.0, false, false, false)
        RemoveAnimDict(away.dict)
    end
    if idle then StopAnimTask(ped, idle.dict, idle.clip, 2.0) end
    if spec and spec.dict and (how ~= "low" or not spec.near) then StopAnimTask(ped, spec.dict, spec.clip, 2.0) end
    if away then
        pause(work, away.drop)
        dropProps(work)
        pause(work, away.length - away.drop)
    elseif not how then
        dropProps(work)
    elseif spec and work.hold then
        hold(work, how)
    end
end

local function notice(work, player)
    if not pause(work, between(NOTICE)) then return end
    work.lookAt = GetGameTimer()
    TaskLookAtEntity(work.ped, player, -1, 2048, 3)
    putDown(work, "low")
    if not there(work) then return end
    busy(work, true)
    speak(work, "onEnter")
end

local function askew(work)
    return math.abs(((GetEntityHeading(work.ped) - work.heading + 540.0) % 360.0) - 180.0) > 5.0
end

-- Back as he was placed, if a scenario or a pay from his side moved him; a few centimetres are left alone, since the move
-- shows.
local function settle(work)
    local ped = work.ped
    TaskClearLookAt(ped)
    if askew(work) then
        FreezeEntityPosition(ped, false)
        TaskAchieveHeading(ped, work.heading, 2000)
        local deadline = GetGameTimer() + 2000
        repeat
            if not pause(work, 100) then return end
        until not askew(work) or GetGameTimer() >= deadline or pays(ped, "giving")
    end
    if #(GetEntityCoords(ped) - work.stood) > 0.25 then
        SetEntityCoordsNoOffset(ped, work.stood.x, work.stood.y, work.stood.z, false, false, false)
        SetEntityHeading(ped, work.heading)
    end
    FreezeEntityPosition(ped, true)
end

-- The owner's NPC Intro switch (GG settings, General). Someone broken down at the roadside always notices who came.
local function still(work)
    local generic = settings and settings.generic

    return not work.once and generic ~= nil and generic.get ~= nil and generic.get("general.npc_intro") == false
end

-- Switched off (Sag 12-23: "so they just stand still instead"): he stands as he was placed, facing the customers, nothing in
-- his hands, no look, no hello.
local function standStill(work, dist)
    if work.still then
        if dist > 3.0 and askew(work) then settle(work) end
        return
    end
    work.still, work.with, work.left = true, false, nil
    putDown(work)
    if there(work) then settle(work) end
end

local function beat(work)
    local ped, player = work.ped, PlayerPedId()
    local dist = #(GetEntityCoords(player) - GetEntityCoords(ped))
    local now = GetGameTimer()

    -- The player's pay in his hands: no work of his own meanwhile. Handing it over: left alone altogether.
    local held = pays(ped, "hands")
    if held and not work.held then putDown(work, "pay") end
    work.held = held
    if pays(ped, "giving") then return 250 end

    if still(work) then
        standStill(work, dist)
        return dist < 20.0 and 250 or 700
    end

    work.still = false

    -- Sag 12-23: he notices from further out and lets go closer in ("I'm way out of the building by the time he says bye").
    -- So leaving is walking away from him, not only a distance: past `leave` and AWAY back from their nearest. After it he
    -- notices them again only once they were out of his range or came AWAY nearer.
    if work.with then work.near = math.min(work.near or dist, dist) else work.far = math.max(work.far or dist, dist) end

    if not work.with and dist < work.greet and (not work.left or work.far >= work.greet or dist < work.far - AWAY) and HasEntityClearLosToEntity(ped, player, 17) then
        work.with, work.near = true, dist
        notice(work, player)
    elseif work.with and dist > work.leave and dist > work.near + AWAY then
        work.with, work.left, work.far = false, true, dist
        speak(work, "onExit")
        if pause(work, BYE) and not pays(ped, "giving") then settle(work) end
    elseif work.with then
        if now - (work.lookAt or 0) >= LOOK then
            work.lookAt = now
            TaskLookAtEntity(ped, player, -1, 2048, 3)
        end
    end

    if there(work) and not work.held then busy(work, work.with == true) end

    return dist < 20.0 and 250 or 700
end

--- Puts a ped to work (the top of this part). Called again for the same ped it starts over.
function npc.work(ped, opts)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return false end
    opts = type(opts) == "table" and opts or {}

    npc.rest(ped)

    local scene = type(opts.scene) == "string" and opts.scene ~= "" and opts.scene or nil
    local work = {
        ped = ped, props = {}, held_at = {}, scene = scene, spec = scene and npc.SCENES[scene] or nil,
        stood = GetEntityCoords(ped), heading = opts.home and opts.home.w or GetEntityHeading(ped),
        greet = tonumber(opts.greet) or GREET, leave = tonumber(opts.leave) or LEAVE,
        speech = opts.speech, nextIdle = 0, once = opts.once == true,
    }

    -- A scene of ours this gg_lib does not have: he just stands.
    if scene and not work.spec and scene:sub(1, 3) == "GG_" then work.scene = nil end

    local spec = work.spec
    work.wants = spec and (spec.one_of and { spec.one_of[math.random(#spec.one_of)] } or spec.props) or {}

    if spec and spec.every then work.nextIdle = GetGameTimer() + between(spec.every) end

    working[ped] = work

    CreateThread(function()
        while there(work) do Wait(beat(work)) end
        dropProps(work)
        if working[ped] == work then working[ped] = nil end
    end)

    return true
end

--- Frees his right hand for the pay (gg.payout calls it before the hand-over). Waits until it is.
function npc.freeHand(ped)
    local work = working[ped]
    if not work or work.held or work.still then return end
    work.held = true
    putDown(work, "pay")
end

--- True while a ped is at work here.
function npc.isWorking(ped) return working[ped] ~= nil end

--- Ends a ped's work: what he held goes, he stands as he is.
function npc.rest(ped)
    local work = working[ped]
    if not work then return end
    working[ped] = nil
    dropProps(work)
end

AddEventHandler("onResourceStop", function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, work in pairs(working) do
        dropProps(work)
    end
end)
