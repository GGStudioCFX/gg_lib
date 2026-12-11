--------------------------------------------------
-- MARK: Esc guard
--------------------------------------------------

-- One guard for every GG surface: while anything holds it, and for a moment after a hold lets go,
-- Esc and the pause key (controls 199 and 200) never open the pause menu. A page drops the NUI
-- focus when Esc goes down and the game opens the pause menu when the key comes back up, so every
-- release keeps the guard on until Esc (or P) is let go and 400 ms more, however long it is held
-- (the rule the dev copy's editor.lua guard had since 2026-11-25, S230).
--
--   exports.gg_lib:escGuard(on, key)  hold (true) or let go (false). One hold per resource and key
--                                     (key defaults to "default"): setting it twice is still one
--                                     hold, and the guard runs while any resource or key holds it.
--                                     A resource's holds go when it stops.
--   exports.gg_lib:holdPause(ms)      keep the pause menu shut for ms (default 400, at most 5000)
--   exports.gg_lib:escHeld()          true while the guard runs
--
-- Other resources: gg.ui.escGuard, gg.ui.holdPause, gg.ui.escHeld (modules/ui). Inside gg_lib:
-- GG_ESC.guard, GG_ESC.hold, GG_ESC.held, and GG_PAUSE_GUARD.acquire / release, taken over below.

GG_ESC = GG_ESC or {}

local SELF    = GetCurrentResourceName()
local PAUSE   = { 199, 200 }
local TAIL_MS = 400
local MAX_MS  = 5000

local holds   = {}     -- "resource/key" -> the resource holding it
local tailTo  = 0      -- game timer the hold after a release runs to
local quietTo = 0      -- and while it runs, TAIL_MS past the last frame a pause key was down
local running = false

local function held()
    local now = GetGameTimer()

    return next(holds) ~= nil or now < tailTo or now < quietTo
end

-- One thread, and only while something holds the guard.
local function run()
    if running or not held() then return end

    running = true

    CreateThread(function()
        while held() do
            local now = GetGameTimer()

            for index = 1, #PAUSE do
                local control = PAUSE[index]

                DisableControlAction(0, control, true)

                if IsDisabledControlPressed(0, control) or IsDisabledControlJustReleased(0, control) then
                    quietTo = now + TAIL_MS
                end
            end

            if IsPauseMenuActive() then SetPauseMenuActive(false) end

            Wait(0)
        end

        running = false
    end)
end

local function hold(ms)
    ms = math.floor(tonumber(ms) or TAIL_MS)
    ms = math.max(0, math.min(MAX_MS, ms))

    tailTo = math.max(tailTo, GetGameTimer() + ms)

    run()

    return true
end

local function keyOf(key)
    if type(key) == "string" and key ~= "" then return key:sub(1, 64) end
    if type(key) == "number" then return tostring(key) end

    return "default"
end

local function guard(owner, on, key)
    local id = owner .. "/" .. keyOf(key)

    if on then
        holds[id] = owner

        run()
    else
        holds[id] = nil

        hold(TAIL_MS)
    end

    return true
end

function GG_ESC.guard(on, key) return guard(SELF, on and true or false, key) end
function GG_ESC.hold(ms) return hold(ms) end
function GG_ESC.held() return held() end

exports("escGuard", function(on, key)
    return guard(GetInvokingResource() or SELF, on and true or false, key)
end)

exports("holdPause", function(ms) return hold(ms) end)
exports("escHeld", function() return held() end)

AddEventHandler("onClientResourceStop", function(resource)
    if resource == SELF then return end

    local dropped = false

    for id, owner in pairs(holds) do
        if owner == resource then
            holds[id] = nil
            dropped = true
        end
    end

    if dropped then hold(TAIL_MS) end
end)

--------------------------------------------------
-- MARK: The older pause guard
--------------------------------------------------

-- editor.lua's GG_PAUSE_GUARD (acquire / release, counted) keeps its callers: the editor, menus,
-- minigames, placement and the world list. Both now run on this guard, so each of them also gets
-- the hold after a release. Set again on the first tick, so the order the files load in does not
-- matter.
local function takeOver()
    GG_PAUSE_GUARD = GG_PAUSE_GUARD or { holders = 0 }

    GG_PAUSE_GUARD.acquire = function()
        GG_PAUSE_GUARD.holders = (tonumber(GG_PAUSE_GUARD.holders) or 0) + 1

        guard(SELF, true, "pause")
    end

    GG_PAUSE_GUARD.release = function()
        GG_PAUSE_GUARD.holders = math.max(0, (tonumber(GG_PAUSE_GUARD.holders) or 0) - 1)

        guard(SELF, GG_PAUSE_GUARD.holders > 0, "pause")
    end
end

takeOver()
CreateThread(takeOver)
