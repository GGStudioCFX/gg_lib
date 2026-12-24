CityHall = CityHall or {}

--------------------------------------------------
-- MARK: The phone and tablet app
--------------------------------------------------

-- One page on whichever phone and tablet gg_lib found (Open It On). The page posts cityhall_<action>.
-- sd-tablet shows sd-phone's apps, so on that pair the app is added once, naming the screens it belongs on.

local APP  = "gg_cityhall"
local ROOT = "https://cfx-nui-gg_lib/web/dist/cityhall/"

local on = { phone = false, tablet = false }
local shared = false -- the two are one app list (sd-phone with sd-tablet)
local applied = nil  -- what is on the devices now, as one string

local function bridges()
    local phone, tablet = gg.phone, gg.tablet

    phone = type(phone) == "table" and type(phone.app) == "table" and phone.resource and phone or nil
    tablet = type(tablet) == "table" and type(tablet.app) == "table" and tablet.resource and tablet or nil

    return phone, tablet
end

local function spec(devices)
    return {
        key = APP, identifier = APP, name = lang:get("ui_brand"), description = lang:get("app_description"), developer = "GG Studio",
        defaultApp = true, size = 4200, ui = ROOT .. "index.html", icon = ROOT .. "icon.png", fixBlur = true, devices = devices,
    }
end

local function add(bridge, devices)
    local added, why = bridge.app.add(spec(devices))

    if not added and why then gg.print.warn(("City Hall could not add its app: %s"):format(tostring(why))) end

    return added == true
end

local function remove()
    local phone, tablet = bridges()

    if (on.tablet or shared) and tablet then tablet.app.remove(APP) end
    if on.phone and not shared and phone then phone.app.remove(APP) end

    on.phone, on.tablet, shared, applied = false, false, false, nil
end

-- Two app lists: each device is put on or taken off by itself, so one that is ready later leaves the other alone.
local function put(device, bridge, want, devices)
    if want == on[device] then return end
    if on[device] then bridge.app.remove(APP) end

    on[device] = want and add(bridge, devices)
end

--- Puts the app where it belongs. False while a phone or tablet it belongs on is still loading.
local function apply()
    local phone, tablet = bridges()
    local general = cfg.general
    local forPhone = general.enabled and general.phone and phone ~= nil
    local forTablet = general.enabled and general.tablet and tablet ~= nil
    local wantPhone = forPhone and phone.app.ready()
    local wantTablet = forTablet and tablet.app.ready()
    local pair = phone and tablet and tablet.shared and tablet.shared == phone.resource or false
    local wanted = ("%s %s"):format(tostring(pair), lang.code())

    if pair then wanted = ("%s %s %s"):format(wanted, tostring(wantPhone), tostring(wantTablet)) end

    if applied and wanted ~= applied then
        remove()

        -- Taken off and put on in one go, a phone can keep the old one.
        Wait(250)
    end

    if not pair then
        if phone then put("phone", phone, wantPhone) end
        if tablet then put("tablet", tablet, wantTablet, { "tablet" }) end
    elseif not applied then
        local devices = {}

        if wantPhone then devices[#devices + 1] = "phone" end
        if wantTablet then devices[#devices + 1] = "tablet" end

        shared = #devices > 0 and add(tablet, devices)
        on.phone, on.tablet = shared and wantPhone, shared and wantTablet
    end

    applied = wanted

    return wantPhone == forPhone and wantTablet == forTablet
end

local waiting, again = false, false

-- A phone is ready once the player has one, which can be long after they join.
local function follow()
    again = true

    if waiting then return end

    waiting = true

    CreateThread(function()
        while again do
            again = false

            repeat Wait(1000) until again or not cfg.general.enabled or apply()
        end

        waiting = false

        if not cfg.general.enabled then remove() end
    end)
end

gg.ready(function()
    follow()
    settings.onChange(function() if cfg.general.enabled then follow() else remove() end end)
    settings.generic.onChange(follow)
end)

AddEventHandler("onClientResourceStart", function(resource)
    local phone, tablet = bridges()

    if (phone and resource == phone.resource) or (tablet and resource == tablet.resource) then
        if phone and resource == phone.resource then on.phone = false end
        if tablet and resource == tablet.resource then on.tablet = false end

        applied, shared = nil, false
        follow()
    end
end)

AddEventHandler("onResourceStop", function(resource)
    if resource == GetCurrentResourceName() then remove() end
end)

--------------------------------------------------
-- MARK: Talking to the page
--------------------------------------------------

-- An open page says so every few seconds; only then is anything pushed to it.
local ALIVE_MS = 8000
local seen = { phone = -ALIVE_MS, tablet = -ALIVE_MS }

local function surfaceOf(data)
    local surface = type(data) == "table" and data.surface == "tablet" and "tablet" or "phone"

    if on[surface] then return surface end

    return on.phone and "phone" or on.tablet and "tablet" or nil
end

local function isOpen(surface) return on[surface] and GetGameTimer() - seen[surface] < ALIVE_MS end

function CityHall.IsAppOpen() return isOpen("phone") or isOpen("tablet") end

function CityHall.Push(action, data)
    local phone, tablet = bridges()

    if shared then
        if tablet and CityHall.IsAppOpen() then tablet.app.send(APP, action, data) end

        return
    end

    if phone and isOpen("phone") then phone.app.send(APP, action, data) end
    if tablet and isOpen("tablet") then tablet.app.send(APP, action, data) end
end

local function answer(name, fn)
    RegisterNUICallback("cityhall_" .. name, function(data, cb)
        local surface = surfaceOf(data)

        if not surface then return cb({ ok = false }) end

        seen[surface] = GetGameTimer()
        cb(fn(data, surface))
    end)
end

for _, name in ipairs(CityHall.ACTIONS) do
    answer(name, function(data) return CityHall.Run(name, data, "app") end)
end

answer("alive", function() return { ok = true } end)

-- For a phone that cannot push into an app: the page asks for what is waiting.
answer("drain", function(_, surface)
    local phone, tablet = bridges()
    local bridge = (surface == "tablet" or shared) and tablet or phone

    return bridge and bridge.app.drain(APP) or {}
end)

answer("focus", function(data)
    local phone = bridges()

    return phone and phone.app.focus and phone.app.focus(data.focused == true) or false
end)
