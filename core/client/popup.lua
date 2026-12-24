
local function generic(path)
    if settings and settings.generic and settings.generic.get then
        return settings.generic.get(path)
    end

    return nil
end

local function defaultPosition()
    local stored = generic("popup.position")

    return type(stored) == "string" and stored ~= "" and stored or "bottom-middle"
end

local VARIANTS = { info = true, keybind = true, warn = true }

local state = {
    enabled  = false,
    message  = "",
    position = "bottom-middle",
    variant  = "info",
    keybind  = "",
    accent   = "",
    icon     = "",
}

local function update(partial)
    if type(partial) ~= "table" then return end

    local out = {}

    if partial.position == nil and state.position ~= defaultPosition() then
        state.position = defaultPosition()
        out.position = state.position
    end

    if type(partial.position) == "string" and partial.position ~= state.position then
        state.position = partial.position
        out.position = partial.position
    end

    if type(partial.message) == "string" and partial.message ~= state.message then
        state.message = partial.message
        out.message = partial.message
    end

    if type(partial.variant) == "string" then
        local variant = VARIANTS[partial.variant] and partial.variant or "info"

        if variant ~= state.variant then
            state.variant = variant
            out.variant = variant
        end
    end

    if type(partial.accent) == "string" and partial.accent ~= state.accent then
        state.accent = partial.accent
        out.accent = partial.accent
    end

    if type(partial.keybind) == "string" and partial.keybind ~= state.keybind then
        state.keybind = partial.keybind
        out.keybind = partial.keybind
    end

    if type(partial.icon) == "string" and partial.icon ~= state.icon then
        state.icon = partial.icon
        out.icon = partial.icon
    end

    local enabled = partial.enabled

    if enabled == nil and type(partial.message) == "string" and partial.message ~= "" and not state.enabled then
        enabled = true
    end

    if type(enabled) == "boolean" and enabled ~= state.enabled then
        state.enabled = enabled
        out.enabled = enabled
    end

    if next(out) == nil then return end

    SendNUIMessage({
        action = "popup_update",
        data   = out,
    })
end

-- The script whose text UI the popup shows now. Another script's popup call takes the
-- popup over, so a later hideTextUI from the first can't hide what the second put up.
local textOwner = nil

exports("ggPopupUpdate", function(partial)
    textOwner = nil

    -- A new popup message drops the icon a text UI left behind.
    if type(partial) == "table" and partial.message ~= nil and partial.icon == nil and state.icon ~= "" then
        local copy = { icon = "" }

        for key, value in pairs(partial) do copy[key] = value end

        partial = copy
    end

    update(partial)
end)

-- Font Awesome names only ("hand", "fa-hand", "fas fa-hand" all give "hand").
local function iconName(icon)
    if type(icon) ~= "string" then return "" end

    local name = icon:match("fa%-([%w%-]+)%s*$") or icon:match("^([%w%-]+)$")

    return name and name:lower() or ""
end

local WARN_ICONS = { ["triangle-exclamation"] = true, ["exclamation-triangle"] = true, ["circle-exclamation"] = true, exclamation = true, warning = true }

-- gg.display.textUI's "gg" provider. opts: position (a popup anchor), keybind, icon.
exports("ggTextUI", function(text, opts)
    if type(text) ~= "string" or text == "" then return false end

    opts = type(opts) == "table" and opts or {}

    local icon = iconName(opts.icon)
    local keybind = type(opts.keybind) == "string" and opts.keybind or ""
    local variant = keybind ~= "" and "keybind" or (WARN_ICONS[icon] and "warn" or "info")

    update({
        message  = text,
        position = type(opts.position) == "string" and opts.position or nil,
        variant  = variant,
        keybind  = keybind,
        icon     = icon,
        accent   = type(opts.accent) == "string" and opts.accent or (GGAccentOf and GGAccentOf(GetInvokingResource())) or "",
        enabled  = true,
    })

    textOwner = GetInvokingResource() or GetCurrentResourceName()

    return true
end)

exports("ggHideTextUI", function()
    local caller = GetInvokingResource() or GetCurrentResourceName()

    if textOwner == nil or textOwner ~= caller then return false end

    textOwner = nil

    update({ enabled = false })

    return true
end)

AddEventHandler("onClientResourceStop", function(resource)
    if textOwner == nil then return end

    if resource == textOwner or resource == GetCurrentResourceName() then
        textOwner = nil

        update({ enabled = false })
    end
end)

GGPopup = GGPopup or {}

local flashing = 0

function GGPopup.flash(message, duration)
    if type(message) ~= "string" or message == "" then return end

    local before = {
        enabled = state.enabled,
        message = state.message,
        variant = state.variant,
    }

    flashing = flashing + 1

    local mine = flashing

    update({ enabled = true, message = message, variant = "warn" })

    SetTimeout(type(duration) == "number" and duration or 4000, function()
        if flashing ~= mine then return end

        if before.enabled then
            update(before)
        else
            update({ enabled = false, message = before.message, variant = before.variant })
        end
    end)
end
