-- One menu screen for every script: a side menu, an input dialog or a confirm card,
-- drawn on gg_lib's own page. A script's gg.menu module keeps its menus and callbacks
-- in its own VM and sends only what to draw; what the player does goes back to that
-- script as a local event named for it ("gg_lib:menu:<resource>"), so no function
-- reference ever crosses resources and a restarted script never leaves one dangling.
--
-- One screen at a time. A show from another script takes the screen and tells the old
-- owner it was taken. The owner stopping closes the screen and gives the focus back.

local SELF = GetCurrentResourceName()

local KINDS = { menu = true, input = true, confirm = true }

local WORDS = {
    menu_back      = "Back",
    menu_cancel    = "Cancel",
    menu_close     = "Close",
    menu_confirm   = "Confirm",
    menu_empty     = "Nothing here yet",
    menu_max       = "At most %s",
    menu_min       = "At least %s",
    menu_number    = "Enter a number",
    menu_ok        = "OK",
    menu_option    = "Choose one of the options",
    menu_pay_from  = "Pay from",
    menu_range     = "%s to %s",
    menu_required  = "Required",
    menu_select    = "Choose one",
    menu_too_long  = "Up to %s characters",
    menu_total     = "Total",
    menu_whole     = "Whole numbers only",
}

local screen = nil   -- { owner, token, kind, guard }
local counter = 0
local wordsCache = {}

local function generic(path)
    local held = GenericStore and GenericStore.current and GenericStore.current()

    return held and held.values and held.values[path] or nil
end

local function words()
    local lang = generic("general.language")

    if type(lang) ~= "string" or not lang:match("^[%a%-]+$") then lang = "en" end

    if wordsCache[lang] then return wordsCache[lang] end

    local out = {}

    for key, text in pairs(WORDS) do out[key] = text end

    for _, file in ipairs({ "en", lang }) do
        local raw = LoadResourceFile(SELF, ("locales/%s.json"):format(file))
        local ok, decoded = pcall(json.decode, raw or "")

        if ok and type(decoded) == "table" then
            for key in pairs(WORDS) do
                if type(decoded[key]) == "string" and decoded[key] ~= "" then out[key] = decoded[key] end
            end
        end
    end

    wordsCache[lang] = out

    return out
end

local function tell(owner, token, event, data)
    TriggerEvent(("gg_lib:menu:%s"):format(owner), token, event, data or {})
end

local function guard(on)
    if not GG_PAUSE_GUARD then return end

    if on then GG_PAUSE_GUARD.acquire() else GG_PAUSE_GUARD.release() end
end

-- keep: the page says another gg_lib surface (Script Studio) still needs the cursor.
local function release(keep)
    local held = screen

    screen = nil

    SendNUIMessage({ action = "gg_menu", data = { kind = "hide" } })

    if held and held.guard then guard(false) end

    if not keep then SetNuiFocus(false, false) end

    return held
end

local function show(kind, payload)
    if not KINDS[kind] or type(payload) ~= "table" then return nil end

    local owner = GetInvokingResource() or SELF

    if screen and screen.owner ~= owner then
        local old = screen

        screen = nil

        if old.guard then guard(false) end

        tell(old.owner, old.token, "closed", { reason = "taken" })
    end

    counter = counter + 1

    local token = counter
    local held = screen and screen.guard

    screen = { owner = owner, token = token, kind = kind, guard = true }

    if not held then guard(true) end

    SetNuiFocus(true, true)

    SendNUIMessage({
        action = "gg_menu",
        data   = { kind = kind, token = token, owner = owner, payload = payload, words = words() },
    })

    return token
end

exports("ggMenuShow", show)

exports("ggMenuClose", function(token)
    local caller = GetInvokingResource() or SELF

    if not screen or screen.owner ~= caller then return false end
    if token ~= nil and screen.token ~= token then return false end

    release(false)

    return true
end)

exports("ggMenuOwner", function()
    return screen and screen.owner or nil, screen and screen.kind or nil
end)

exports("ggMenuStyle", function()
    return generic("interface.contextmenu")
end)

-- The menu words in the server's language: the progress bar's cancel word, and the input
-- errors a script words itself when qb-input draws its dialog.
GGMenuWords = words

exports("ggMenuWords", function()
    return words()
end)

local RELAY = { pick = true, back = true, submit = true, answer = true }

RegisterNUICallback("gg_menu", function(data, cb)
    cb({ ok = true })

    if type(data) ~= "table" or not screen or data.token ~= screen.token then return end

    local event = data.event
    local held = screen

    if event == "close" then
        release(data.keep == true)

        tell(held.owner, held.token, "closed", { reason = data.reason == "button" and "button" or "esc" })

        return
    end

    if not RELAY[event] then return end

    tell(held.owner, held.token, event, {
        index  = tonumber(data.index),
        values = type(data.values) == "table" and data.values or nil,
        yes    = data.yes == true,
        keep   = data.keep == true,
    })

    -- A submit or answer is settled by the owner at once: it closes the screen or shows
    -- it again. An owner that never answers (an old module, an error) loses the screen.
    if event == "submit" or event == "answer" then
        SetTimeout(2000, function()
            if screen and screen.token == held.token then
                release(data.keep == true)
                tell(held.owner, held.token, "closed", { reason = "timeout" })
            end
        end)
    end
end)

AddEventHandler("onClientResourceStop", function(resource)
    if resource == SELF then
        if screen then
            screen = nil
            SetNuiFocus(false, false)
        end

        return
    end

    if screen and screen.owner == resource then release(false) end
end)

-- An owner that died without a stop event (an error in its main thread does not stop it,
-- but a crash of the resource does) never keeps the cursor.
CreateThread(function()
    while true do
        Wait(1000)

        if screen and screen.owner ~= SELF and GetResourceState(screen.owner) ~= "started" then
            release(false)
        end
    end
end)
