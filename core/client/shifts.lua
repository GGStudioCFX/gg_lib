--------------------------------------------------
-- MARK: Shifts, the player's side
--------------------------------------------------

-- The questions core/server/shifts.lua asks before a shift starts, on gg_lib's confirm card
-- (core/client/menu.lua), and the idle notices on gg_lib's notify. Each line can be translated
-- in locales/<lang>.json under the same key.

local SELF = GetCurrentResourceName()

local WORDS = {
    shift_switch_title = "End your %s shift?",
    shift_switch_text  = "End your %s shift and start %s?",
    shift_switch_yes   = "End and start",
    shift_switch_no    = "Keep my shift",
    shift_trim_title   = "Over the group limit",
    shift_trim_text    = "%s takes %s workers and your group has %s. Go with the first %s: %s? The rest stay in your group.",
    shift_trim_yes     = "Go with %s",
    shift_trim_no      = "Cancel",
    shift_idle_warn    = "No work on your %s shift. It ends in %s min unless you get back to it.",
    shift_idle_end     = "Your %s shift ended: no work for %s min.",
    shift_left_out     = "%s takes %s workers, so you are not on this shift. You are still in the group.",
}

local cache = {}

local function words()
    local held = GenericStore and GenericStore.current and GenericStore.current()
    local lang = held and held.values and held.values["general.language"]

    if type(lang) ~= "string" or not lang:match("^[%a%-]+$") then lang = "en" end

    if cache[lang] then return cache[lang] end

    local out = {}

    for key, text in pairs(WORDS) do out[key] = text end

    for _, file in ipairs({ "en", lang }) do
        local ok, decoded = pcall(json.decode, LoadResourceFile(SELF, ("locales/%s.json"):format(file)) or "")

        if ok and type(decoded) == "table" then
            for key in pairs(WORDS) do
                if type(decoded[key]) == "string" and decoded[key] ~= "" then out[key] = decoded[key] end
            end
        end
    end

    cache[lang] = out

    return out
end

local function say(key, ...)
    local args = { ... }

    for index = 1, select("#", ...) do args[index] = tostring(args[index] or "") end

    local ok, text = pcall(string.format, words()[key] or WORDS[key], table.unpack(args))

    return ok and text or WORDS[key]:format(table.unpack(args))
end

local open = {}   -- confirm card token -> the server's question

local function answer(id, yes)
    TriggerServerEvent("gg_lib:shift:answer", id, yes == true)
end

RegisterNetEvent("gg_lib:shift:ask", function(id, data)
    if type(data) ~= "table" then return answer(id, false) end

    local payload

    if data.kind == "switch" then
        payload = {
            title   = say("shift_switch_title", data.from),
            text    = say("shift_switch_text", data.from, data.to),
            confirm = say("shift_switch_yes"),
            cancel  = say("shift_switch_no"),
        }
    elseif data.kind == "trim" then
        local names = table.concat(type(data.names) == "table" and data.names or {}, ", ")

        payload = {
            title   = say("shift_trim_title"),
            text    = say("shift_trim_text", data.job, data.max, data.count, data.max, names),
            confirm = say("shift_trim_yes", data.max),
            cancel  = say("shift_trim_no"),
        }
    else
        return answer(id, false)
    end

    payload.canClose = true

    local ok, token = pcall(function() return exports[SELF]:ggMenuShow("confirm", payload) end)

    if not ok or not token then return answer(id, false) end

    open[token] = id
end)

-- The card answers like any gg.menu confirm: "answer" with yes, or "closed" (Esc, taken, timeout).
AddEventHandler(("gg_lib:menu:%s"):format(SELF), function(token, event, data)
    local id = open[token]

    if not id then return end

    open[token] = nil

    if event == "answer" then
        pcall(function() exports[SELF]:ggMenuClose(token) end)

        answer(id, type(data) == "table" and data.yes == true)
    elseif event == "closed" then
        answer(id, false)
    else
        open[token] = id
    end
end)

RegisterNetEvent("gg_lib:shift:cancel", function(id)
    for token, held in pairs(open) do
        if held == id then
            open[token] = nil

            pcall(function() exports[SELF]:ggMenuClose(token) end)
        end
    end
end)

local NOTICES = {
    idle_warn = { key = "shift_idle_warn", type = "warning" },
    idle_end  = { key = "shift_idle_end", type = "error" },
    left_out  = { key = "shift_left_out", type = "info" },
}

RegisterNetEvent("gg_lib:shift:notice", function(data)
    local kind = type(data) == "table" and NOTICES[data.kind]

    if not kind then return end

    local text = say(kind.key, data.label, data.kind == "left_out" and data.max or data.minutes)

    pcall(function()
        exports[SELF]:ggNotify({ title = data.label, description = text, type = kind.type, duration = 8000 })
    end)
end)
