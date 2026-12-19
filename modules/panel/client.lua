gg.panel = gg.panel or {}

local shown  = nil   -- the payload as the caller gave it, binds unresolved
local hooked = false
local asleep = false -- something else owns the screen
local reopen = false -- asleep: open the panel again on waking (it was open, or the script asked for it)

-- Holding the panel's own key this long opens the player's editor (Sag 12-19: "they want to swap left or right side of
-- the screen and then move it up and down"); a tap still shows or hides it.
local HOLD_MS   = 600
local HOLD_TICK = 50
local holding   = false
local learned   = nil   -- a panel given only its key's name (toggleKey): the bind learned from the first press

local function resolve(payload)
    local out = {}

    for key, value in pairs(payload) do out[key] = value end

    if type(payload.hints) == "table" then
        local hints = {}

        for index = 1, #payload.hints do
            local hint = payload.hints[index]

            hints[index] = {
                key   = hint.bind and gg.keybind.current(hint.bind) or hint.key or "",
                label = hint.label or (hint.bind and gg.keybind.label(hint.bind)) or "",
            }
        end

        out.hints = hints
    end

    if payload.toggleBind then
        out.toggleKey = gg.keybind.current(payload.toggleBind)
        out.toggleBind = nil
        -- Its hint says the key also moves the panel when held.
        out.canMove = true
    elseif learned then
        out.canMove = true
    end

    return out
end

local function push()
    if asleep or not shown then return false end

    return exports.gg_lib:ggPanelUpdate(resolve(shown)) ~= false
end

local function follow()
    if hooked then return end

    hooked = true

    gg.keybind.onChange(push)
end

function gg.panel.show(data)
    if type(data) ~= "table" then return false end

    if not asleep then
        local nui = rawget(gg, "nui")

        if nui and nui.isBusy and nui.isBusy() then
            asleep = true
            reopen = false
        end
    end

    shown = shown or {}

    for key, value in pairs(data) do shown[key] = value end

    shown.enabled = true

    follow()

    if asleep then return true end

    return push()
end

-- The player's editor over the live panel (core/client/panel.lua, ggPanelEdit): the panel on the left or the right,
-- up or down, kept on their machine. A script can give it a button of its own; holding the panel's key opens it too.
function gg.panel.editPosition()
    if asleep or not shown then return false end

    return exports.gg_lib:ggPanelEdit() == true
end

-- A flip from the panel's own key: held on, it was a hold, not a tap. The panel goes back as it was and the editor
-- opens. Light: a check every 50 ms, only for the 600 ms after a press.
local function watchHold(before)
    local bind = shown and (shown.toggleBind or learned)

    if holding or not bind or not gg.keybind.isDown or not gg.keybind.isDown(bind) then return end

    holding = true

    CreateThread(function()
        local waited = 0

        while waited < HOLD_MS do
            Wait(HOLD_TICK)

            waited = waited + HOLD_TICK

            if not gg.keybind.isDown(bind) or asleep or not shown then
                holding = false

                return
            end
        end

        holding = false

        exports.gg_lib:ggPanelToggle(before)

        gg.panel.editPosition()
    end)
end

-- Asleep, an open or a close is kept for waking; a flip (a key press) does nothing.
function gg.panel.toggle(open)
    if asleep then
        if open == nil then return false end

        reopen = open == true

        return reopen
    end

    if open == nil then
        local before = exports.gg_lib:ggPanelIsOpen() == true

        -- A panel shown with toggleKey (no bind) learns its key from the press that flips it, so holding works there
        -- too and its hint says so from then on.
        if shown and not shown.toggleBind and gg.keybind.pressing then
            local id = gg.keybind.pressing()

            if id and id ~= learned then
                learned = id

                push()
            end
        end

        watchHold(before)
    end

    return exports.gg_lib:ggPanelToggle(open) == true
end

-- Where the panel is right now, in vh: { shown, folded, side = "right" | "left", top, width, height, inset } (folded:
-- the key cap's box; open: the panel's). A job's own menu docks beside it with this.
function gg.panel.layout()
    local ok, layout = pcall(function() return exports.gg_lib:ggPanelLayout() end)

    return ok and type(layout) == "table" and layout or { shown = false, folded = true, side = "right", top = 0, width = 0, height = 0, inset = 0 }
end

-- fn(layout) whenever the panel opens, folds, moves, is reset or goes (the same table as gg.panel.layout). Returns the
-- event handler, for RemoveEventHandler.
function gg.panel.onLayout(fn)
    if type(fn) ~= "function" then return nil end

    return AddEventHandler("gg_lib:panel:layout", fn)
end

function gg.panel.isOpen()
    return exports.gg_lib:ggPanelIsOpen() == true
end

function gg.panel.isShowing()
    return shown ~= nil
end

function gg.panel.hide()
    shown = nil
    reopen = false

    exports.gg_lib:ggPanelHide()
end

-- Another page takes the screen: the panel goes, and remembers whether it was open.
function gg.panel.suspend()
    if asleep then return end

    asleep = true
    reopen = shown ~= nil and exports.gg_lib:ggPanelIsOpen() == true

    exports.gg_lib:ggPanelHide()
end

-- The screen is back: the panel returns as it was, open if it was open when it went (or the script
-- opened it meanwhile), folded to its key if not. One hidden meanwhile stays hidden.
function gg.panel.resume()
    if not asleep then return end

    asleep = false

    local open = reopen

    reopen = false

    if push() and open then exports.gg_lib:ggPanelToggle(true) end
end
