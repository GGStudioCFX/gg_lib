local state = { enabled = false, open = false }

local SELF = GetCurrentResourceName()

local function send(action, data)
    SendNUIMessage({ action = action, data = data })
end

local function generic(path)
    local held = GenericStore and GenericStore.current and GenericStore.current()

    return held and held.values and held.values[path] or nil
end

--------------------------------------------------
-- MARK: Place
--------------------------------------------------

-- Where the panel sits: the player's own place when they moved it (Sag 12-19: "they want to swap left or right side
-- of the screen and then move it up and down"), kept on their machine for this server, else the server's default
-- (/ggsettings, Job Panel: popup.panel_side, popup.panel_height).
local OWN_KVP = "panel_place"

local server = { side = "right", height = 50 }
local own    = nil

local function clampHeight(height)
    return math.max(5, math.min(95, height))
end

local function readOwn()
    local ok, decoded = pcall(json.decode, GetResourceKvpString(OWN_KVP) or "")

    if not ok or type(decoded) ~= "table" then return nil end

    local side, height = decoded.side, tonumber(decoded.height)

    if (side ~= "left" and side ~= "right") or not height then return nil end

    return { side = side, height = clampHeight(height) }
end

own = readOwn()

local function placement()
    return own or server
end

local function readPlacement(values)
    if type(values) ~= "table" then return false end

    local side   = values["popup.panel_side"]
    local height = tonumber(values["popup.panel_height"])
    local moved  = false

    if (side == "left" or side == "right") and side ~= server.side then
        server.side = side
        moved = true
    end

    if height then
        height = clampHeight(height)

        if height ~= server.height then
            server.height = height
            moved = true
        end
    end

    return moved
end

--------------------------------------------------
-- MARK: Words and money
--------------------------------------------------

-- The page has no language until Script Studio opens, so the panel's own words go with it, in the server's language
-- (English under it).
local WORDS = {
    "panel_hold_move", "panel_move_title", "panel_move_help",
    "panel_payout", "panel_experience", "panel_level_reached", "util_level", "util_cancel",
    "position_left", "position_right", "position_reset", "position_save",
    -- The short marks of the server's language (491K, 1,25 Mio., 49.1万), the jobs tablet's own.
    "util_num_base", "util_num_unit_1", "util_num_unit_2", "util_num_unit_3", "util_num_unit_4",
}

local wordsCache = {}

local function words()
    local lang = generic("general.language")

    if type(lang) ~= "string" or not lang:match("^[%a%-]+$") then lang = "en" end

    if wordsCache[lang] then return wordsCache[lang] end

    local out = {}

    for _, file in ipairs({ "en", lang }) do
        local ok, decoded = pcall(json.decode, LoadResourceFile(SELF, ("locales/%s.json"):format(file)) or "")

        if ok and type(decoded) == "table" then
            for index = 1, #WORDS do
                local key = WORDS[index]

                if type(decoded[key]) == "string" and decoded[key] ~= "" then out[key] = decoded[key] end
            end
        end
    end

    wordsCache[lang] = out

    return out
end

-- The page writes money and numbers as gg.util.formatMoney does (web/src/lib/money.ts): the currency and grouping.
local function money()
    return {
        currency_type = generic("general.currency_type") or "USD",
        number_format = generic("general.number_format") or "1,234.56",
    }
end

-- What changes the panel's place, words or money: sent whenever one of them does.
local function looks()
    local at = placement()

    return { side = at.side, height = at.height, defaults = { side = server.side, height = server.height }, words = words(), money = money() }
end

--------------------------------------------------
-- MARK: Panel
--------------------------------------------------

local editing = false

local function stopEditing()
    if not editing then return end

    editing = false

    SetNuiFocus(false, false)
    GG_ESC.guard(false, "panel_edit")

    send("panel_update", { editing = false })
end

-- Each script's colour, as its panel last named it: its progress bars, prompts and mini games take the same (Sag 12-23,
-- on garbage's bar: "should obviously match the garbage job theme").
local accents = {}

function GGAccentOf(owner)
    return owner and accents[owner] or nil
end

local function update(payload)
    if type(payload) ~= "table" then return end

    local owner = GetInvokingResource()

    if owner and type(payload.accent) == "string" and payload.accent ~= "" then accents[owner] = payload.accent end

    -- Every job draws the one panel (gg_hunting's look, Sag 2026-12-07); its only colour is `accent`.
    -- A theme from a script written for 2026-12-07's brand themes is ignored.
    payload.theme = nil

    if payload.enabled ~= nil then state.enabled = payload.enabled == true end
    if payload.open ~= nil then state.open = payload.open == true end

    if payload.enabled == true then
        for key, value in pairs(looks()) do payload[key] = value end
    end

    -- The player's place is the page's while they move it.
    if editing then
        payload.side, payload.height = nil, nil
    end

    send("panel_update", payload)
end

exports("ggPanelUpdate", update)

local function announce()
    TriggerEvent("gg_lib:panel:open", state.open)
end

exports("ggPanelToggle", function(open)
    if open == nil then open = not state.open end

    state.open = open == true

    send("panel_update", { open = state.open })
    announce()

    return state.open
end)

--------------------------------------------------
-- MARK: Layout (where the panel is, for a job's own UI)
--------------------------------------------------

-- What shows of the panel, in vh, as the page measured it: folded, the key cap; open, the panel. A job's own menu
-- docks beside it (Towing's Contracts) and follows it when it opens, folds or the player moves it:
--   { shown, folded, side = "right" | "left", top, width, height, inset }   inset: from the screen's side edge
-- gg_lib:panel:layout fires on every client with it whenever it changes.
local layout = { shown = false, folded = true, side = "right", top = 0, width = 0, height = 0, inset = 0 }

local function vhOf(value)
    local number = tonumber(value) or 0

    if number ~= number or number < 0 then return 0 end

    return math.floor(math.min(number, 100) * 10 + 0.5) / 10
end

local function copyLayout()
    local out = {}

    for key, value in pairs(layout) do out[key] = value end

    return out
end

local function setLayout(data)
    data = type(data) == "table" and data or {}

    local shown = data.shown == true
    local fresh = {
        shown  = shown,
        folded = not shown or data.folded ~= false,
        side   = data.side == "left" and "left" or (data.side == "right" and "right" or layout.side),
        top    = shown and vhOf(data.top) or 0,
        width  = shown and vhOf(data.width) or 0,
        height = shown and vhOf(data.height) or 0,
        inset  = shown and vhOf(data.inset) or 0,
    }

    local same = true

    for key, value in pairs(fresh) do
        if layout[key] ~= value then same = false end
    end

    if same then return end

    layout = fresh

    TriggerEvent("gg_lib:panel:layout", copyLayout())
end

RegisterNUICallback("panel_layout", function(data, cb)
    cb("ok")

    setLayout(data)
end)

exports("ggPanelLayout", copyLayout)

exports("ggPanelHide", function()
    stopEditing()
    setLayout({ shown = false })

    state.enabled = false
    state.open    = false

    send("panel_update", { enabled = false, open = false })
end)

exports("ggPanelIsOpen", function()
    return state.open
end)

RegisterNUICallback("panel_toggled", function(data, cb)
    cb({ ok = true })

    if type(data) == "table" then state.open = data.open == true end

    announce()
end)

--------------------------------------------------
-- MARK: The player's editor
--------------------------------------------------

-- Opens the page's editor over the live panel (web/src/surfaces/popup/PANEL_EDITOR.tsx): the mouse for the page, Esc
-- kept from the pause menu. Only while a panel shows and nothing else has the screen.
exports("ggPanelEdit", function()
    if editing then return true end
    if not state.enabled or IsNuiFocused() or IsPauseMenuActive() then return false end

    editing = true

    local at = placement()

    send("panel_update", { editing = true, side = at.side, height = at.height, defaults = { side = server.side, height = server.height } })

    SetNuiFocus(true, true)
    GG_ESC.guard(true, "panel_edit")

    return true
end)

exports("ggPanelIsEditing", function()
    return editing
end)

-- The page's answer: save (a place of the player's own, or `reset` back to the server's) or cancel.
RegisterNUICallback("panel_edit_done", function(data, cb)
    cb({ ok = true })

    if not editing then return end

    data = type(data) == "table" and data or {}

    if data.save == true then
        local side, height = data.side, tonumber(data.height)

        if data.reset == true then
            own = nil

            DeleteResourceKvp(OWN_KVP)
        elseif (side == "left" or side == "right") and height then
            own = { side = side, height = clampHeight(height) }

            SetResourceKvp(OWN_KVP, json.encode(own))
        end
    end

    stopEditing()

    local at = placement()

    send("panel_update", { side = at.side, height = at.height })
end)

AddEventHandler("onResourceStop", function(resource)
    if resource == SELF and editing then
        SetNuiFocus(false, false)
    end
end)

--------------------------------------------------
-- MARK: Server settings
--------------------------------------------------

local function refresh()
    if not state.enabled then return end

    local payload = looks()

    if editing then payload.side, payload.height = nil, nil end

    send("panel_update", payload)
end

CreateThread(function()
    Wait(2500)

    GenericStore.onReady(function(snapshot)
        readPlacement(snapshot.values)
        refresh()
    end)
end)

RegisterNetEvent("gg_lib:generic:sync", function(payload)
    local values = payload and payload.values

    if type(values) ~= "table" then return end

    local moved = readPlacement(values)
    local said  = values["general.language"] ~= nil or values["general.currency_type"] ~= nil or values["general.number_format"] ~= nil

    if moved or said then refresh() end
end)
