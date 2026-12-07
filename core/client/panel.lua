
local state = { enabled = false, open = false }

local function send(action, data)
    SendNUIMessage({ action = action, data = data })
end

local placement = { side = "right", height = 50 }

local function readPlacement(values)
    if type(values) ~= "table" then return false end

    local side   = values["popup.panel_side"]
    local height = tonumber(values["popup.panel_height"])
    local moved  = false

    if (side == "left" or side == "right") and side ~= placement.side then
        placement.side = side
        moved = true
    end

    if height then
        height = math.max(5, math.min(95, height))

        if height ~= placement.height then
            placement.height = height
            moved = true
        end
    end

    return moved
end

--------------------------------------------------
-- MARK: Brand themes
--------------------------------------------------

-- A script's brand for the panel: `theme` in its gg.panel.show payload. Kept per calling resource,
-- so a script only ever brands its own panel, and checked here: a field that fails its check is
-- dropped and unknown fields are ignored. No theme (or none left after the checks) is the plain
-- panel, exactly as before. The page gets the theme only when the one it holds changes.

local THEME_KEYS = { "primary", "secondary", "surface", "mark", "header", "font" }
local HEADERS    = { plain = true, band = true }
local FONTS      = { plain = true, display = true }
local IMAGE_DATA = { ["svg+xml"] = true, png = true, webp = true, jpeg = true }
local MARK_MAX   = 96 * 1024
local URL_MAX    = 2048

local themes = {}   -- resource -> { raw = the fields as given, data = checked or nil, rev = n }
local drawn  = ""   -- the theme the page holds: "<resource>#<rev>", "" for none
local revs   = 0

local function byte(value)
    value = tonumber(value)

    if not value or value < 0 or value > 255 or value % 1 ~= 0 then return nil end

    return value
end

-- A hex (#rrggbb, #rrggbbaa) or rgb()/rgba() colour, as notices take it; sent on as #rrggbb.
local function themeColour(value)
    if type(value) ~= "string" or #value > 64 then return nil end

    value = value:lower()

    local hex = value:match("^#(%x%x%x%x%x%x)$") or value:match("^#(%x%x%x%x%x%x)%x%x$")

    if hex then return "#" .. hex end

    local r, g, b, rest = value:match("^rgba?%(%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*(.*)$")

    if not r or not (rest == ")" or rest:match("^,%s*[%d%.]+%s*%)$")) then return nil end

    r, g, b = byte(r), byte(g), byte(b)

    if not (r and g and b) then return nil end

    return ("#%02x%02x%02x"):format(r, g, b)
end

-- The logo: an image (nui://, https://, or a data:image svg+xml/png/webp/jpeg, at most 96 KB), or a
-- Font Awesome name ("fa-box" or "box"). Returns the image, or nil and the icon.
local function themeMark(value)
    if type(value) ~= "string" or value == "" or #value > MARK_MAX then return nil end

    local icon = value:match("^fa%-([a-z0-9%-]+)$") or value:match("^([a-z0-9%-]+)$")

    if icon then
        if #icon > 48 then return nil end

        return nil, "fa-" .. icon
    end

    if value:find("%c") then return nil end

    if value:sub(1, 5) == "data:" then
        local kind, body = value:match("^data:image/([%w%+]+);base64,(.+)$")

        if kind then
            return (IMAGE_DATA[kind] and body:match("^[%w%+/]+=*$")) and value or nil
        end

        -- Plain (not base64) data is SVG only: its markup is text.
        return value:match("^data:image/svg%+xml[%w%-=;]*,.+$") and value or nil
    end

    if #value > URL_MAX or value:find("[%s\"'<>\\]") then return nil end

    if value:match("^nui://[%w_%-%.]+/.+$") or value:match("^https://[%w%-%.]+[:%d]*/.*$") or value:match("^https://[%w%-%.]+$") then
        return value
    end

    return nil
end

local function checkTheme(theme)
    local out, any = {}, false

    local function put(key, value)
        if value ~= nil then
            out[key] = value
            any = true
        end
    end

    put("primary", themeColour(theme.primary))
    put("secondary", themeColour(theme.secondary))
    put("surface", themeColour(theme.surface))

    local image, icon = themeMark(theme.mark)

    put("mark", image)
    put("icon", icon)

    put("header", type(theme.header) == "string" and HEADERS[theme.header] and theme.header or nil)
    put("font", type(theme.font) == "string" and FONTS[theme.font] and theme.font or nil)

    return any and out or nil
end

local function sameTheme(raw, theme)
    for _, key in ipairs(THEME_KEYS) do
        if raw[key] ~= theme[key] then return false end
    end

    return true
end

-- A table sets the resource's theme (checked once, then again only when a field changes); false
-- takes it away. Anything else leaves it as it is.
local function setTheme(resource, theme)
    if theme == false then
        themes[resource] = nil
        return
    end

    if type(theme) ~= "table" then return end

    local entry = themes[resource]

    if entry and sameTheme(entry.raw, theme) then return end

    local raw = {}

    for _, key in ipairs(THEME_KEYS) do raw[key] = theme[key] end

    revs = revs + 1
    themes[resource] = { raw = raw, data = checkTheme(theme), rev = revs }
end

AddEventHandler("onClientResourceStop", function(resource)
    themes[resource] = nil
end)

local function update(payload)
    if type(payload) ~= "table" then return end

    local resource = GetInvokingResource() or GetCurrentResourceName()

    if payload.theme ~= nil then setTheme(resource, payload.theme) end

    payload.theme = nil

    if payload.enabled ~= nil then state.enabled = payload.enabled == true end
    if payload.open ~= nil then state.open = payload.open == true end

    if payload.enabled == true then
        payload.side   = placement.side
        payload.height = placement.height

        local entry = themes[resource]
        local key = entry and entry.data and (resource .. "#" .. entry.rev) or ""

        if key ~= drawn then
            drawn = key
            payload.theme = entry and entry.data or false
        end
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

exports("ggPanelHide", function()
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

CreateThread(function()
    Wait(2500)

    GenericStore.onReady(function(snapshot)
        if readPlacement(snapshot.values) and state.enabled then
            send("panel_update", { side = placement.side, height = placement.height })
        end
    end)
end)

RegisterNetEvent("gg_lib:generic:sync", function(payload)
    if not readPlacement(payload and payload.values) then return end
    if not state.enabled then return end

    send("panel_update", { side = placement.side, height = placement.height })
end)
