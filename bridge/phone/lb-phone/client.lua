
gg.phone = gg.phone or {}

-- sd-phone and sky_phone load this file with their own resource name here. Their
-- compatibility layers answer the lb-phone export, so EXPORT stays lb-phone for
-- them and only NAME -- what GetResourceState is asked about -- changes.
local EXPORT = GG_PHONE_EXPORT or "lb-phone"
local NAME   = GG_PHONE_RESOURCE or EXPORT

local function attempt(fn, ...)
    local ok, result = pcall(fn, ...)

    if not ok then
        gg.print.warn(("%s call failed: %s"):format(NAME, tostring(result)))

        return nil
    end

    return result
end

-- lb-phone documents no return value, so there only a throw counts as failure.
-- sky_phone, answering for it, returns false with a reason instead.
gg.phone.notify = function(notification)
    if type(notification) ~= "table" then return false end

    return attempt(function()
        return exports[EXPORT]:SendNotification({
            app         = notification.app,
            title       = notification.title or "",
            content     = notification.content or notification.message or "",
            timeout     = notification.timeout,
            onClick     = notification.onClick,
            keepOnClick = notification.keepOnClick,
        }) ~= false
    end) == true
end

gg.phone.number = function()
    return attempt(function()
        return exports[EXPORT]:GetEquippedPhoneNumber()
    end)
end

gg.phone.hasPhone = function()
    local number = gg.phone.number()

    return type(number) == "string" and number ~= ""
end

gg.phone.mail = function()
    gg.print.warn("gg.phone.mail is a server call -- a client cannot address mail to anybody")

    return false
end

-- Named after this resource: every importing resource registers the relay. This file
-- can load twice in one resource (a chosen phone that starts later), so it is added once.
if not GG_PHONE_CLIENT_RELAY then
    GG_PHONE_CLIENT_RELAY = true

    RegisterNetEvent(GetCurrentResourceName() .. ":client:phone:notify", function(notification)
        gg.phone.notify(notification)
    end)
end

gg.phone.resource = NAME

--------------------------------------------------
-- MARK: Custom apps
--------------------------------------------------

gg.phone.app = {}

-- lb-phone's screen only listens for apps once the player's phone is loaded, and an app added before that never
-- shows while lb-phone itself answers "App already exists". So it is ready a moment after the phone has its number.
local LOADED_MS = 2500
local loadedAt = nil

gg.phone.app.ready = function()
    if GetResourceState(NAME) ~= "started" then
        loadedAt = nil

        return false
    end

    if NAME ~= "lb-phone" then return true end

    if not loadedAt then
        local ok, number = pcall(function() return exports[EXPORT]:GetEquippedPhoneNumber() end)

        if not ok or type(number) ~= "string" or number == "" then return false end

        loadedAt = GetGameTimer()
    end

    return GetGameTimer() - loadedAt >= LOADED_MS
end

-- lb-phone has no query for this; a defaultApp is installed the moment it is added.
gg.phone.app.installed = function(key)
    return type(key) == "string" and key ~= ""
end

-- lb-phone wants `ui` as "<resource>/<path>" and builds the origin itself, so
-- the scheme a phone-agnostic caller passes is taken off here.
gg.phone.app.add = function(spec)
    if type(spec) ~= "table" or type(spec.key) ~= "string" or spec.key == "" then
        return false, "an app needs a key"
    end

    local ui = spec.ui

    if type(ui) == "string" then
        ui = ui:gsub("^https?://cfx%-nui%-", "")
    end

    local result = attempt(function()
        return { exports[EXPORT]:AddCustomApp({
            identifier  = spec.key,
            name        = spec.name or spec.key,
            description = spec.description,
            developer   = spec.developer,
            defaultApp  = spec.defaultApp ~= false,
            size        = spec.size,
            ui          = ui,
            icon        = spec.icon,
            fixBlur     = spec.fixBlur ~= false,
        }) }
    end)

    if result == nil then return false, ("%s refused AddCustomApp"):format(NAME) end
    if not result[1] then return false, tostring(result[2]) end

    return true
end

gg.phone.app.remove = function(key)
    if GetResourceState(NAME) ~= "started" then return false end

    return attempt(function()
        exports[EXPORT]:RemoveCustomApp(key)

        return true
    end) == true
end

gg.phone.app.send = function(key, action, data)
    return attempt(function()
        exports[EXPORT]:SendCustomAppMessage(key, { action = action, data = data })

        return true
    end) == true
end

gg.phone.app.drain = function()
    return {}
end
