-- gg_lib's own notices, drawn by its NUI for every script (gg.display.notify's "gg" provider).
-- The page says when it can draw them. Until it has (or on a build from before notices),
-- ggNotify answers false and the script shows the notice in GTA's feed instead.

local ready = false

RegisterNUICallback("gg_ui_features", function(data, cb)
    ready = type(data) == "table" and data.notify == true

    cb({ ok = true })
end)

local TYPES = { info = "info", success = "success", error = "error", warning = "warning" }

local POSITIONS = {
    ["top"] = true, ["top-right"] = true, ["top-left"] = true,
    ["bottom"] = true, ["bottom-right"] = true, ["bottom-left"] = true,
    ["center-right"] = true, ["center-left"] = true,
}

local MAX_TEXT = 400

-- GTA's ~colour~ codes mean nothing on a web page: ~n~ becomes a line break, the rest go.
local function clean(text)
    if text == nil then return nil end

    text = tostring(text):gsub("~n~", "\n"):gsub("~[%a_]+~", "")

    if text == "" then return nil end
    if #text > MAX_TEXT then text = text:sub(1, MAX_TEXT) end

    return text
end

local function iconName(icon)
    if type(icon) ~= "string" then return nil end

    local name = icon:match("fa%-([%w%-]+)%s*$") or icon:match("^([%w%-]+)$")

    return name and name:lower() or nil
end

-- iconColor tints the card: a hex or rgb() colour only.
local function accentOf(color)
    if type(color) ~= "string" then return nil end

    if color:match("^#%x%x%x%x%x%x$") or color:match("^#%x%x%x%x%x%x%x%x$") or color:match("^rgba?%([%d%s,%.]+%)$") then
        return color
    end

    return nil
end

exports("ggNotify", function(data)
    if not ready or type(data) ~= "table" then return false end

    local title, description = clean(data.title), clean(data.description)

    if not title and not description then return false end

    local duration = math.floor(tonumber(data.duration) or 3000)

    SendNUIMessage({
        action = "gg_notify",
        data = {
            id          = data.id ~= nil and tostring(data.id) or nil,
            title       = title,
            description = description,
            type        = TYPES[data.type] or "info",
            duration    = math.max(1000, math.min(60000, duration)),
            icon        = iconName(data.icon),
            accent      = accentOf(data.iconColor),
            position    = POSITIONS[data.position] and data.position or nil,
        },
    })

    local sound = data.sound

    if type(sound) == "table" and type(sound.name) == "string" then
        PlaySoundFrontend(-1, sound.name, type(sound.set) == "string" and sound.set or nil, true)
    end

    return true
end)

exports("ggNotifyReady", function()
    return ready
end)
