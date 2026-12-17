-- Every minigame on gg_lib's page, one at a time. A game ends with true or false and a result
-- table ({ name, quality, cuts, stopped } for the cutting games; release adds passed, centre,
-- centres and miss, spam emptied, timeout, variant, mode and presses). The cutting games (release,
-- spam) also stream their progress to the script that called them as a
-- local event named for it ("gg_lib:minigame:<resource>": token, event, data), the way gg.menu
-- does, so no function reference crosses resources. "any" picks one at random from opts.pool.

local RESOURCE = GetCurrentResourceName()

local GAMES = {
    skillcheck = { cursor = false, defaults = { rounds = 3, zone = 40, speed = 220 } },
    keymash    = { cursor = false, defaults = { time = 6, decay = 16, gain = 6 } },
    timing     = { cursor = false, defaults = { rounds = 3, zone = 16, speed = 0.7 } },
    sequence   = { cursor = false, defaults = { length = 6, time = 5 } },
    memory     = { cursor = true,  defaults = { size = 4, flashes = 5, time = 8 } },
    wordwiz    = { cursor = false, defaults = { length = 6, time = 10 } },
    connect    = { cursor = true,  defaults = { pairs = 4, time = 45 } },
    hold       = { cursor = false, defaults = { rounds = 3, zone = 18, speed = 55, time = 8 } },
    reflex     = { cursor = false, defaults = { rounds = 4, window = 1.3 } },
    breach     = { cursor = true,  defaults = { size = 5, length = 4, time = 30 } },
    lockpick   = { cursor = false, defaults = { rounds = 3, zone = 34, speed = 150, time = 25 } },
    codecrack  = { cursor = false, defaults = { length = 4, rounds = 5, time = 45 } },
    pathfind   = { cursor = true,  defaults = { nodes = 5, time = 15 } },
    untangle   = { cursor = true,  defaults = { nodes = 6, time = 20 } },
    wires      = { cursor = true,  defaults = { pairs = 4, time = 20 } },
    release    = { cursor = false, mouse = true, defaults = { cuts = 1, difficulty = 0.5 } },
    spam       = { cursor = false, mouse = true, keyed = true, defaults = { cuts = 1, difficulty = 0.5 } },
}

-- The butcher family: shapes over the game, played on the left mouse button alone. They never take
-- the mouse (Sag, 2026-11-25, S229: "it's not actually like taking control of their like mouse or
-- anything, it's just using their mouse as the example"): no cursor, the page has the keyboard
-- and the game keeps its input, read here: the left button is passed to the page (INPUT_ATTACK, its
-- other actions off while it runs), and the right button, moving, Esc and Backspace stop the game
-- (S230; the page stops on those keys too, and keeps every other key to itself). They finish silently (the
-- calling script's own clip carries the sound), and "any" picks from these when no pool is given.
local CUTTING  = { release = true, spam = true }
local CUT_POOL = { "release", "spam" }
local BUTTON = 24 -- INPUT_ATTACK (left mouse)
-- what stops a mouse game: aim (right mouse), the moves (W S A D), jump, the pause keys (Esc, P), the
-- cancels (Backspace, Esc, right mouse) and the arrows
local STOPS = { 25, 32, 33, 34, 35, 22, 199, 200, 177, 194, 202, 172, 173, 174, 175 }
local LOOK = { 1, 2 } -- the camera still turns with the mouse

-- The click game on a key (opts.key; Sag 2026-11-30: "for this one, we'll just make it spam E"): the
-- control read for each letter, and the others on the same key kept off while it runs, so nothing else
-- fires. Any other letter plays on E; the moves (W A S D) and the stops are never keys for it.
local SPAM_KEYS = {
    E = { read = 38, off = { 51 } }, -- INPUT_PICKUP; INPUT_CONTEXT off
    F = { read = 23, off = {} },     -- INPUT_ENTER
    G = { read = 47, off = {} },     -- INPUT_DETONATE
    H = { read = 74, off = {} },     -- INPUT_VEH_HEADLIGHT
    Q = { read = 44, off = {} },     -- INPUT_COVER
    R = { read = 45, off = {} },     -- INPUT_RELOAD
    X = { read = 73, off = {} },     -- INPUT_VEH_DUCK
    Z = { read = 20, off = {} },     -- INPUT_MULTIPLAYER_INFO
}

-- The key a click game plays on: { letter, read, off }, or nil for the left mouse button (no key asked).
local function spamKey(opts)
    local asked = type(opts) == "table" and opts.key or nil

    if type(asked) ~= "string" or not asked:find("%S") then return nil end

    local letter = (asked:match("^%s*(%a)%s*$") or ""):upper()
    local entry = SPAM_KEYS[letter]

    if not entry then letter, entry = "E", SPAM_KEYS.E end

    return { letter = letter, read = entry.read, off = entry.off }
end

local WATCHDOG_MS = 120000

local active = nil    -- the running game's promise
local running = nil   -- { name, owner, token }
local button = nil    -- a mouse game's left button: { token, armed, down }
local counter = 0
local wordsCache = {}

local function generic(path)
    local held = GenericStore and GenericStore.current and GenericStore.current()

    return held and held.values and held.values[path] or nil
end

-- Every minigame word in the server's language (English under it), sent with each start so a
-- game never shows English just because Script Studio has not been opened yet.
local function words()
    local lang = generic("general.language")

    if type(lang) ~= "string" or not lang:match("^[%a%-]+$") then lang = "en" end

    if wordsCache[lang] then return wordsCache[lang] end

    local out = {}

    for _, file in ipairs({ "en", lang }) do
        local raw = LoadResourceFile(RESOURCE, ("locales/%s.json"):format(file))
        local ok, decoded = pcall(json.decode, raw or "")

        if ok and type(decoded) == "table" then
            for key, text in pairs(decoded) do
                if type(key) == "string" and key:sub(1, 9) == "minigame_" and type(text) == "string" and text ~= "" then
                    out[key] = text
                end
            end
        end
    end

    wordsCache[lang] = out

    return out
end

-- "any" picks one game at random from opts.pool, or from the butcher set when there is none.
local function pick(name, opts)
    if name ~= "any" then return name end

    local from = type(opts) == "table" and type(opts.pool) == "table" and opts.pool or CUT_POOL
    local pool = {}

    for _, entry in ipairs(from) do
        if type(entry) == "string" and GAMES[entry] then pool[#pool + 1] = entry end
    end

    if #pool == 0 then pool = CUT_POOL end

    return pool[math.random(#pool)]
end

local function tell(event, data)
    if not running then return end

    TriggerEvent(("gg_lib:minigame:%s"):format(running.owner), running.token, event, data or {})
end

-- A whole number from low to high, or nil when it is not a number.
local function whole(value, low, high)
    value = tonumber(value)

    if not value or value ~= value then return nil end

    return math.max(low, math.min(high, math.floor(value + 0.5)))
end

local function resolveConfig(name, opts)
    local merged = {}

    for key, value in pairs(GAMES[name].defaults) do merged[key] = value end

    if type(opts) == "table" then
        for key, value in pairs(opts) do merged[key] = value end
    end

    if merged.keys == nil and type(merged.key) == "string" then
        local pool = {}

        for character in merged.key:upper():gmatch("[A-Z0-9]") do
            pool[#pool + 1] = character
        end

        if #pool > 0 then merged.keys = pool end
    end

    -- A cutting game called one cut at a time (hunting walks to the next joint between calls):
    -- step and steps place this call among all the cuts in the markers, grades are the earlier
    -- cuts' qualities. Sent as a plain list, with false where a grade is missing.
    if merged.step ~= nil then merged.step = whole(merged.step, 1, 32) end
    if merged.steps ~= nil then merged.steps = whole(merged.steps, 1, 32) end

    if merged.grades ~= nil then
        local grades, last = {}, 0

        if type(merged.grades) == "table" then
            for index in pairs(merged.grades) do
                if type(index) == "number" and index % 1 == 0 and index > last and index <= 32 then last = index end
            end
        end

        for index = 1, last do
            local grade = tonumber(merged.grades[index])

            grades[index] = grade and grade == grade and math.max(0.0, math.min(1.0, grade)) or false
        end

        merged.grades = grades
    end

    merged.key = nil
    merged.pool = nil

    return merged
end

local function play(name, opts, owner)
    name = pick(name, opts)

    local game = GAMES[name]

    if not game then return false, ("'%s' is not a minigame"):format(tostring(name)) end
    if active then return false, "a minigame is already running" end

    active = promise.new()
    counter = counter + 1
    running = { name = name, owner = owner or RESOURCE, token = counter }

    local hadFocus = IsNuiFocused()

    GG_PAUSE_GUARD.acquire()
    SetNuiFocus(true, game.cursor)

    -- A mouse game: the left button read here and sent to the page each time it changes (and given
    -- to the page when it asks, as it comes up: minigame_input_sync), STOPS as a stop, every other
    -- action of his off while it runs (no swing, no step, no menu). A button already held as the game
    -- comes up counts once it has been let go. The click game on a key (opts.key) reads that key
    -- instead and sends no left button.
    local token = running.token
    local keyed = game.keyed and spamKey(opts) or nil

    if game.mouse then
        SetNuiFocusKeepInput(true)

        button = { token = token, armed = false, down = false }

        CreateThread(function()
            local state = button

            while running and running.token == token do
                DisableAllControlActions(0)

                for _, control in ipairs(LOOK) do EnableControlAction(0, control, true) end

                if keyed then
                    -- each press of the key is one tap, down and up. Read as a disabled control: the
                    -- caller's own loop may disable every control each frame (hunting's kill scene does).
                    for _, control in ipairs(keyed.off) do DisableControlAction(0, control, true) end

                    local tapped = IsDisabledControlJustPressed(0, keyed.read)

                    if tapped == true or tapped == 1 then
                        SendNUIMessage({ action = "minigame_input", data = { down = true } })
                        SendNUIMessage({ action = "minigame_input", data = { down = false } })
                    end
                else
                    -- a boolean for the page: the native gives 1 held (not true), and the page took only true
                    -- or false, so no press ever reached it (S230, Sag 11-25: "the minigame doesn't work")
                    local pressed = IsDisabledControlPressed(0, BUTTON)
                    local down = pressed == true or pressed == 1

                    if not state.armed and not down then state.armed = true end

                    down = state.armed and down

                    if down ~= state.down then
                        state.down = down
                        SendNUIMessage({ action = "minigame_input", data = { down = down } })
                    elseif state.armed and not down and not state.down then
                        -- a click quicker than a frame (pressed and let go between two reads): down and up
                        -- both, so the click game counts it once and never drops it (Sag 11-25 on the click
                        -- game: "a bit janky")
                        local tapped = IsDisabledControlJustPressed(0, BUTTON)

                        if tapped == true or tapped == 1 then
                            SendNUIMessage({ action = "minigame_input", data = { down = true } })
                            SendNUIMessage({ action = "minigame_input", data = { down = false } })
                        end
                    end
                end

                for _, control in ipairs(STOPS) do
                    if IsDisabledControlJustPressed(0, control) then
                        SendNUIMessage({ action = "minigame_input", data = { other = true } })
                        break
                    end
                end

                Wait(0)
            end

            if button == state then button = nil end
        end)
    end

    local config = resolveConfig(name, opts)

    -- the click game's key, as read here: one letter, and the page draws its key cap
    if keyed then config.key = keyed.letter end

    SendNUIMessage({
        action = "minigame_start",
        data   = { NAME = name, CONFIG = config, WORDS = words() },
    })

    tell("start", { name = name })

    local watchdog = active

    SetTimeout(WATCHDOG_MS, function()
        if active ~= watchdog then return end

        SendNUIMessage({ action = "minigame_cancel", data = {} })
        watchdog:resolve(false)
    end)

    local outcome = Citizen.Await(active)

    active = nil
    running = nil

    if game.mouse then SetNuiFocusKeepInput(false) end

    SetNuiFocus(hadFocus, hadFocus)
    GG_PAUSE_GUARD.release()

    if type(outcome) ~= "table" then outcome = { success = outcome == true, result = {} } end

    local result = outcome.result or {}

    result.name = name

    return outcome.success == true, result
end

local function shout(name)
    local ped = PlayerPedId()
    local id  = GetSoundId()

    PlaySoundFromEntity(id, name, ped, nil, false, 0)

    SetTimeout(6000, function() ReleaseSoundId(id) end)

    TriggerServerEvent("gg_lib:sound:shout", name, nil, 12.0)
end

RegisterNUICallback("minigame_click", function(data, cb)
    cb({ ok = true })

    PlaySoundFrontend(-1, (data and data.good) and "HACKING_CLICK_GOOD" or "HACKING_CLICK_BAD", nil, false)
end)

RegisterNUICallback("minigame_finish", function(data, cb)
    cb("ok")

    if not active then return end

    local won = data and data.success == true
    local result = {}

    if type(data) == "table" then
        if type(data.quality) == "number" then result.quality = math.max(0.0, math.min(1.0, data.quality)) end
        if data.stopped == true then result.stopped = true end

        if type(data.cuts) == "table" then
            result.cuts = {}

            for index, quality in ipairs(data.cuts) do
                if type(quality) == "number" then result.cuts[index] = math.max(0.0, math.min(1.0, quality)) end
            end
        end

        -- hold and let go: every cut in its mark (strict: the game won), how near the marks' middles
        -- (1 dead centre .. 0 at the ends, each cut's and their mean) and the first miss, early or late
        if type(data.passed) == "boolean" then result.passed = data.passed end
        if type(data.centre) == "number" then result.centre = math.max(0.0, math.min(1.0, data.centre)) end
        if data.miss == "early" or data.miss == "late" then result.miss = data.miss end

        if type(data.centres) == "table" then
            result.centres = {}

            for index, centre in ipairs(data.centres) do
                if type(centre) == "number" then result.centres[index] = math.max(0.0, math.min(1.0, centre)) end
            end
        end

        -- click: the bar run down to the bottom, a top or taps run out of time, the run's variant, how
        -- it was played ("taps", "top" or the variant) and every press made
        if data.emptied == true then result.emptied = true end
        if data.timeout == true then result.timeout = true end
        if data.variant == "steady" or data.variant == "slow" or data.variant == "more" then result.variant = data.variant end
        if data.mode == "taps" or data.mode == "top" or data.mode == "steady" or data.mode == "slow" or data.mode == "more" then result.mode = data.mode end
        if type(data.presses) == "number" then result.presses = math.max(0, math.floor(data.presses + 0.5)) end
    end

    if not (running and CUTTING[running.name]) then
        shout(won and "HACKING_SUCCESS" or "HACKING_FAILURE")
    end

    tell("finish", {
        success = won, quality = result.quality, cuts = result.cuts, stopped = result.stopped,
        passed = result.passed, centre = result.centre, centres = result.centres, miss = result.miss,
        emptied = result.emptied, timeout = result.timeout, variant = result.variant, mode = result.mode,
        presses = result.presses,
    })

    active:resolve({ success = won, result = result })
end)

-- A mouse game's page, as it comes up: where the left button is now (a press made before it was
-- listening is never lost).
RegisterNUICallback("minigame_input_sync", function(_, cb)
    local state = button

    cb({ down = state ~= nil and running ~= nil and running.token == state.token and state.down == true })
end)

-- A cutting game's progress through the current cut (0..1), at most once a frame.
RegisterNUICallback("minigame_progress", function(data, cb)
    cb("ok")

    if not active or type(data) ~= "table" then return end

    tell("progress", {
        progress = math.max(0.0, math.min(1.0, tonumber(data.progress) or 0.0)),
        cut      = math.floor(tonumber(data.cut) or 1),
        cuts     = math.floor(tonumber(data.cuts) or 1),
        state    = type(data.state) == "string" and data.state or "cutting",
    })
end)

-- A cut is through: its number (from 1) and its quality (0..1).
RegisterNUICallback("minigame_cut", function(data, cb)
    cb("ok")

    if not active or type(data) ~= "table" then return end

    tell("cut", {
        cut     = math.floor(tonumber(data.cut) or 1),
        quality = math.max(0.0, math.min(1.0, tonumber(data.quality) or 0.0)),
    })
end)

RegisterNUICallback("minigame_try", function(data, cb)
    cb({ ok = true })

    local name = data and data.name

    if type(name) ~= "string" or not GAMES[name] then return end

    CreateThread(function()
        play(name, {})
    end)
end)

exports("ggMinigame", function(name, opts)
    return play(name, opts, GetInvokingResource())
end)

exports("ggMinigameCancel", function()
    if not active then return false end

    SendNUIMessage({ action = "minigame_cancel", data = {} })

    return true
end)

exports("ggMinigameActive", function()
    return active ~= nil
end)

for name in pairs(GAMES) do
    exports(("gg%s%s"):format(name:sub(1, 1):upper(), name:sub(2)), function(opts)
        return play(name, opts, GetInvokingResource())
    end)
end

AddEventHandler("onResourceStop", function(resource)
    if not active then return end

    if resource == RESOURCE then
        active:resolve(false)
        return
    end

    -- The script that started the game stopped: take the game down with it.
    if running and running.owner == resource then
        SendNUIMessage({ action = "minigame_cancel", data = {} })
        active:resolve(false)
    end
end)
