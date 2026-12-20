--------------------------------------------------
-- MARK: Esc guard
--------------------------------------------------

-- One guard for every GG surface: while anything holds it, and for a moment after a hold lets go,
-- Esc and the pause key (controls 199 and 200) never open the pause menu. A page drops the NUI
-- focus when Esc goes down and the game opens the pause menu when the key comes back up, so every
-- release keeps the guard on until Esc (or P) is let go and 400 ms more, however long it is held
-- (the rule the dev copy's editor.lua guard had since 2026-11-25, S230).
--
-- Only the press that closed the UI is held off that way (Sag 12-19, after a job tablet: "I can't even hit
-- escape right now ... Here we go"). Once that key has come up, a fresh Esc or P ends the guard and the pause
-- menu opens at once: quick retries after the closing Esc no longer keep it shut until he stops pressing.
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
local GRACE_MS = 150   -- a press this soon after the hold let go is still the closing one: the page drops its
                       -- focus a frame or two after Esc went down, so the game may see that key only now
local OPEN_FRAMES = 3  -- after a fresh press comes up: frames the game has to open its pause menu before we do
local PAUSE_MENU = GetHashKey("FE_MENU_VERSION_MP_PAUSE")

local holds   = {}     -- "resource/key" -> the resource holding it
local tailTo  = 0      -- game timer the hold after a release runs to
local quietTo = 0      -- and while it runs, TAIL_MS past the last frame the closing press was down
local freedAt = 0      -- game timer the last hold let go (or holdPause was called)
local carry   = {}     -- control -> true while its press is the one that closed the UI (not yet seen up)
local running = false

local function held()
    local now = GetGameTimer()

    return next(holds) ~= nil or now < tailTo or now < quietTo
end

-- A fresh Esc or P after the guard's tail: the game opens its pause menu as the key comes up; if it has not a
-- few frames later (that press went down on a frame we still held off), open it here. Nothing if a GG UI took
-- the guard again meanwhile.
local function letPauseOpen(control)
    while next(holds) == nil and IsDisabledControlPressed(0, control) do Wait(0) end

    for _ = 1, OPEN_FRAMES do
        if next(holds) ~= nil or IsPauseMenuActive() then return end

        Wait(0)
    end

    if next(holds) == nil and not IsPauseMenuActive() then ActivateFrontendMenu(PAUSE_MENU, false, -1) end
end

-- One frame of the guard. Returns the control of a fresh press that ended it, if one did.
local function step(now)
    local holding = next(holds) ~= nil

    for index = 1, #PAUSE do
        local control = PAUSE[index]
        local down = IsDisabledControlPressed(0, control)

        if holding or carry[control] then
            -- a UI holds it, or this is the press that closed one: held off until it is up and TAIL_MS more
            DisableControlAction(0, control, true)

            if down or IsDisabledControlJustReleased(0, control) then
                quietTo = now + TAIL_MS
            elseif not holding and now - freedAt >= GRACE_MS then
                carry[control] = nil
            end

            if holding then carry[control] = true end
        elseif down then
            -- a fresh press: its key was up after the hold let go
            return control
        else
            DisableControlAction(0, control, true)
        end
    end

    if IsPauseMenuActive() then SetPauseMenuActive(false) end

    return nil
end

-- One thread, and only while something holds the guard.
local function run()
    if running or not held() then return end

    running = true

    CreateThread(function()
        while held() do
            local fresh = step(GetGameTimer())

            if fresh then
                tailTo, quietTo = 0, 0
                carry = {}

                letPauseOpen(fresh)
            else
                Wait(0)
            end
        end

        running = false
    end)
end

local function hold(ms)
    ms = math.floor(tonumber(ms) or TAIL_MS)
    ms = math.max(0, math.min(MAX_MS, ms))

    local now = GetGameTimer()

    tailTo = math.max(tailTo, now + ms)

    -- whatever pause key is down now (or goes down in the next GRACE_MS) closed what let go
    freedAt = now

    for index = 1, #PAUSE do carry[PAUSE[index]] = true end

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
