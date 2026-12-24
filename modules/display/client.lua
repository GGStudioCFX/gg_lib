-- gg.display: notices, the interaction prompt (text UI), progress bars and skill checks.
-- gg_lib's own UI by default. The Bridges page can hand notices, text UI and progress bars
-- to another UI resource, a framework or a notify script; one that isn't running falls back
-- to gg_lib's:
--
--   gg.display.notify({ title, description, type, duration, icon, position, id })
--   gg.display.textUI(text, { position, icon })   gg.display.hideTextUI()   gg.display.isTextUIOpen()
--   gg.display.progress({ duration, label, canCancel, useWhileDead, disable, anim, prop })
--   gg.display.progressActive()   gg.display.cancelProgress()
--   gg.display.skillCheck('easy' | { 'easy', 'medium' } | { areaSize, speedMultiplier }, inputs)
--
-- gg_lib's older shapes still work: notify({ title, msg, status, timeout }),
-- DoTextui({ msg, position }), RemoveTextui(), ProgressBar({ label, duration }).
-- A progress bar has a body: its anim plays and its props sit in the hands while the bar
-- runs, and both go when it ends, is cancelled, or the script stops.
-- Everything here lives in the calling script's Lua state and dies with it.

gg.display = gg.display or {}

local RESOURCE = GetCurrentResourceName()
local DEFAULT  = "gg"

local LOAD_TIMEOUT_MS = 5000
local WATCH_MS        = 250

-- MARK: Helpers

local function warn(message, ...)
    print(("^3[gg.display] %s: " .. message .. "^7"):format(RESOURCE, ...))
end

local function failed(err)
    return debug.traceback(tostring(err), 2)
end

local function setting(path)
    local generic = settings and settings.generic

    return generic and generic.get and generic.get(path) or nil
end

local function running(name)
    return GetResourceState(name) == "started"
end

-- Each provider needs its resource running; one that isn't falls back to gg_lib's own UI.
local NOTIFY_RESOURCE = {
    ox = "ox_lib", qb = "qb-core", esx = "es_extended",
    mythic = "mythic_notify", old_mythic = "mythic_notify", pNotify = "pNotify",
    brutal = "brutal_notify", okok = "okokNotify", stNotify = "stNotify",
    sd = "sd-notify", wasabi = "wasabi_notify",
}

local TEXTUI_RESOURCE = {
    ox = "ox_lib", qb = "qb-core", esx = "esx_textui",
    jg = "jg-textui", cd = "cd_drawtextui", lab = "lab-HintUI",
}

local BAR_RESOURCE = { ox = "ox_lib", qb = "qb-core", esx = "es_extended" }

local warned = {}

local function resolve(path, resources)
    local chosen = setting(path)

    -- Nothing picks a provider because it happens to be running: GG unless the owner chose
    -- another on the Bridges page. An "auto" saved by an old version means GG too.
    if type(chosen) ~= "string" or chosen == "" or chosen == "auto" then return DEFAULT end
    if chosen == DEFAULT or chosen == "custom" then return chosen end

    local needs = resources[chosen]

    if needs and running(needs) then return chosen end

    local key = path .. chosen

    if not warned[key] then
        warned[key] = true
        warn("%s is set to '%s', but %s is not started; using gg_lib's own", path, chosen, tostring(needs or chosen))
    end

    return DEFAULT
end

-- textUI is often called every frame, so the answer is kept until a setting changes or a
-- resource starts or stops. Only where settings say when they change (not in the
-- Bridges page test, which swaps its choice between runs).
local chosenCache = nil

if settings and settings.generic and settings.generic.onChange then
    chosenCache = {}

    local function forget() chosenCache = {} end

    settings.generic.onChange(forget)
    AddEventHandler("onClientResourceStart", forget)
    AddEventHandler("onClientResourceStop", forget)
end

local function choose(path, resources)
    if not chosenCache then return resolve(path, resources) end

    local chosen = chosenCache[path]

    if not chosen then
        chosen = resolve(path, resources)
        chosenCache[path] = chosen
    end

    return chosen
end

-- ox_lib's global `lib` exists only in a script that loads @ox_lib/init.lua, so go through
-- its exports. Returns false when ox_lib isn't running, so the caller can fall back.
local function ox(name, ...)
    if not running("ox_lib") then return false end

    return true, exports.ox_lib[name](nil, ...)
end

-- gg_lib's own UI. Returns false when the call couldn't be made.
local function ours(name, ...)
    local ok, result = pcall(function(...) return exports.gg_lib[name](nil, ...) end, ...)

    if not ok then return false end

    return true, result
end

-- MARK: GTA's own feed and help text (the last fallback)

-- A text component holds at most 99 bytes; split longer text without cutting a UTF-8 character.
local function addText(text)
    local start = 1
    while start <= #text do
        local stop = math.min(#text, start + 95)
        while stop > start and stop < #text and (text:byte(stop + 1) & 0xC0) == 0x80 do stop = stop - 1 end
        AddTextComponentSubstringPlayerName(text:sub(start, stop))
        start = stop + 1
    end
end

local function feedNotice(notice)
    local text = notice.description or ""

    if notice.title then
        text = text ~= "" and ("~h~%s~h~~n~%s"):format(notice.title, text) or ("~h~%s~h~"):format(notice.title)
    end

    BeginTextCommandThefeedPost("STRING")
    addText(text)
    EndTextCommandThefeedPostTicker(false, true)
end

-- Help text has to be drawn every frame, so a thread runs while it shows and only then.
local helpText = nil

local function showHelp(text)
    local drawing = helpText ~= nil
    helpText = text
    if drawing then return end

    CreateThread(function()
        while helpText do
            BeginTextCommandDisplayHelp("STRING")
            addText(helpText)
            EndTextCommandDisplayHelp(0, false, false, -1)
            Wait(0)
        end
    end)
end

local function hideHelp()
    if not helpText then return end

    helpText = nil
    ClearAllHelpMessages()
end

-- MARK: Notify

local TYPES = {
    info = "info", inform = "info", primary = "info", success = "success",
    error = "error", warning = "warning", warn = "warning",
}

-- Both shapes into one, without touching the caller's table:
-- gg's { title, msg, status, timeout } and ox's { title, description, type, duration, ... }.
-- A plain string works too: notify("Saved", "success", 4000).
local function noticeOf(data, kind, duration)
    if type(data) ~= "table" then
        if data == nil then return nil end

        data = { description = data, type = kind, duration = duration }
    end

    local title = data.title
    local description = data.description

    if description == nil then description = data.msg or data.message or data.text end

    title = title ~= nil and tostring(title) or nil
    description = description ~= nil and tostring(description) or nil

    if title == "" then title = nil end
    if description == "" then description = nil end
    if not title and not description then return nil end

    return {
        id          = data.id,
        title       = title,
        description = description,
        type        = TYPES[data.type or data.status] or "info",
        duration    = tonumber(data.duration or data.timeout or data.length) or 3000,
        icon        = data.icon,
        iconColor   = data.iconColor,
        position    = data.position,
        sound       = data.sound,
        style       = data.style,
        showDuration = data.showDuration,
    }
end

local function ggNotice(notice)
    local called, shown = ours("ggNotify", notice)

    if not (called and shown) then feedNotice(notice) end
end

-- What each provider calls the plain "info" type.
local INFO_AS = { ox = "inform", qb = "primary", mythic = "inform", old_mythic = "inform" }

local NOTIFY = {
    gg = ggNotice,

    ox = function(notice)
        local sent = ox("notify", {
            id = notice.id, title = notice.title, description = notice.description,
            type = notice.type == "info" and "inform" or notice.type, duration = notice.duration,
            icon = notice.icon, iconColor = notice.iconColor, position = notice.position,
            sound = notice.sound, style = notice.style, showDuration = notice.showDuration,
        })

        if not sent then ggNotice(notice) end
    end,

    mythic = function(notice, status) exports["mythic_notify"]:SendAlert(status, notice.description or notice.title) end,
    old_mythic = function(notice, status) exports["mythic_notify"]:DoHudText(status, notice.description or notice.title) end,
    pNotify = function(notice, status) exports.pNotify:SendNotification({ text = notice.description or notice.title, type = status, timeout = notice.duration }) end,
    brutal = function(notice, status) exports["brutal_notify"]:SendAlert(notice.title, notice.description, notice.duration, status) end,
    okok = function(notice, status) exports["okokNotify"]:Alert(notice.title, notice.description, notice.duration, status, false) end,
    stNotify = function(notice, status) exports["stNotify"]:Notify(status, notice.description, notice.title) end,
    sd = function(notice, status) exports["sd-notify"]:Notify(notice.title, notice.description, notice.duration, status, notice.position, false, false) end,
    wasabi = function(notice, status) exports.wasabi_notify:notify(notice.title or status, notice.description, notice.duration, status) end,
    qb = function(notice, status) TriggerEvent("QBCore:Notify", notice.description or notice.title, status, notice.duration) end,
    esx = function(notice) TriggerEvent("esx:showNotification", notice.description or notice.title) end,
    custom = function() end,
}

-- Released gg_busjob, gg_gopostal and gg_garbagejob still answer "<script>:client:notify" themselves
-- beside init.lua, so one server notice arrives twice in the same event dispatch. A notice equal to the
-- last one shown (id, title, text, type; not the duration, which the script's copy often sets longer)
-- within REPEAT_MS is dropped. One remembered notice, so nothing grows.
local REPEAT_MS = 300
local lastKey, lastAt = nil, 0

local function repeated(notice)
    local key = tostring(notice.id or "") .. "\0" .. (notice.title or "") .. "\0" .. (notice.description or "") .. "\0" .. notice.type
    local now = GetGameTimer()

    if key == lastKey and now - lastAt < REPEAT_MS then return true end

    lastKey, lastAt = key, now

    return false
end

function gg.display.notify(data, kind, duration)
    local notice = noticeOf(data, kind, duration)

    if not notice or repeated(notice) then return end

    local chosen = choose("interface.notifications", NOTIFY_RESOURCE)
    local send = NOTIFY[chosen] or ggNotice
    local ok, err = xpcall(send, failed, notice, INFO_AS[chosen] and notice.type == "info" and INFO_AS[chosen] or notice.type)

    if not ok then
        warn("notify through '%s' failed, shown by gg_lib instead\n%s", chosen, err)
        ggNotice(notice)
    end
end

-- "<script>:client:notify" is registered by init.lua as the script starts, so a server notice shows
-- even before the script has touched gg.display. Registering it here as well showed it twice.

-- MARK: Text UI

-- ox_lib's and qb's edge names, as gg_lib popup anchors.
local ANCHOR = {
    ["right-center"] = "right-middle", ["left-center"] = "left-middle",
    ["top-center"] = "top-middle", ["bottom-center"] = "bottom-middle",
    right = "right-middle", left = "left-middle", top = "top-middle", bottom = "bottom-middle",
    ["right-middle"] = "right-middle", ["left-middle"] = "left-middle",
    ["top-middle"] = "top-middle", ["bottom-middle"] = "bottom-middle",
    ["top-left"] = "top-left", ["top-right"] = "top-right",
    ["bottom-left"] = "bottom-left", ["bottom-right"] = "bottom-right",
}

-- "[E] - Open the stash" shows E as a key cap beside "Open the stash".
local function keyOf(text)
    local key, rest = text:match("^%s*%[%s*([%w%s]-)%s*%]%s*[-:]?%s*(.-)%s*$")

    if key and key ~= "" and #key <= 8 and rest ~= "" then return key:upper(), rest end

    return nil, text
end

local prompt = { text = nil, position = nil, icon = nil, provider = nil }

local SHOW = {
    gg = function(text, position, icon)
        local key, rest = keyOf(text)
        local called = ours("ggTextUI", rest, { position = ANCHOR[position], keybind = key, icon = icon })

        if not called then showHelp(text) end
    end,

    ox = function(text, position, icon)
        if not ox("showTextUI", text, { position = position or setting("interface.ox_textui_position") or "right-center", icon = icon }) then
            showHelp(text)
        end
    end,

    jg = function(text) exports["jg-textui"]:DrawText(text) end,
    qb = function(text, position) exports["qb-core"]:DrawText(text, position) end,
    esx = function(text) exports.esx_textui:TextUI(text, "info") end,
    cd = function(text) TriggerEvent("cd_drawtextui:ShowUI", "show", text) end,
    lab = function(text) exports["lab-HintUI"]:Show(text) end,
    custom = function() end,
}

local HIDE = {
    gg = function()
        ours("ggHideTextUI")
        hideHelp()
    end,

    ox = function()
        ox("hideTextUI")
        hideHelp()
    end,

    jg = function() exports["jg-textui"]:HideText() end,
    qb = function() exports["qb-core"]:HideText() end,
    esx = function() exports.esx_textui:HideUI() end,
    cd = function() TriggerEvent("cd_drawtextui:HideUI") end,
    lab = function() exports["lab-HintUI"]:Hide() end,
    custom = function() end,
}

local function call(fn, ...)
    local ok, err = xpcall(fn, failed, ...)

    if not ok then warn("text UI failed\n%s", err) end

    return ok
end

function gg.display.hideTextUI()
    local shown = prompt.provider

    if not shown then return end

    prompt.text, prompt.position, prompt.icon, prompt.provider = nil, nil, nil, nil

    call(HIDE[shown] or HIDE.gg)
end

-- opts: { position, icon }. Calling it every frame with the same
-- text costs a string compare; nothing is sent again.
function gg.display.textUI(text, opts)
    if type(text) == "table" then
        opts = { position = text.position, icon = text.icon }
        text = text.msg or text.text or text.message or text.description
    end

    if text == nil or text == "" then return gg.display.hideTextUI() end

    text = tostring(text)

    local position = type(opts) == "table" and opts.position or (type(opts) == "string" and opts) or nil
    local icon = type(opts) == "table" and opts.icon or nil
    local chosen = choose("interface.textui", TEXTUI_RESOURCE)

    if prompt.text == text and prompt.position == position and prompt.icon == icon and prompt.provider == chosen then
        return
    end

    if prompt.provider and prompt.provider ~= chosen then gg.display.hideTextUI() end

    prompt.text, prompt.position, prompt.icon, prompt.provider = text, position, icon, chosen

    if not call(SHOW[chosen] or SHOW.gg, text, position, icon) and chosen ~= DEFAULT then
        prompt.provider = DEFAULT
        call(SHOW.gg, text, position, icon)
    end
end

function gg.display.isTextUIOpen()
    return prompt.text ~= nil, prompt.text
end

-- MARK: Progress

local run = nil   -- this script's bar, while one runs

local function loaded(request, check, name)
    request(name)

    local waited = 0

    while not check(name) do
        if waited >= LOAD_TIMEOUT_MS then return false end

        Wait(10)
        waited = waited + 10
    end

    return true
end

local function playAnim(ped, body)
    local anim = body.anim

    TaskPlayAnim(ped, anim.dict, anim.clip, anim.blendIn or 3.0, anim.blendOut or 1.0, anim.duration or -1,
        anim.flag or 49, anim.playbackRate or 0, anim.lockX == true, anim.lockY == true, anim.lockZ == true)
end

-- One prop table or a list of them: { model, bone = 60309, pos = vec3, rot = vec3, rotOrder }.
local function propsOf(prop)
    if type(prop) ~= "table" then return {} end
    if prop.model ~= nil then return { prop } end

    return prop
end

local function xyz(value)
    if type(value) ~= "table" and type(value) ~= "vector3" then return 0.0, 0.0, 0.0 end

    return (value.x or value[1] or 0.0) + 0.0, (value.y or value[2] or 0.0) + 0.0, (value.z or value[3] or 0.0) + 0.0
end

local function stopBody(body)
    if not body or body.stopped then return end

    body.stopped = true
    body.live = false

    local ped = PlayerPedId()
    local anim = body.anim

    if body.playing then
        if anim.scenario then
            ClearPedTasks(ped)
        else
            StopAnimTask(ped, anim.dict, anim.clip, anim.blendOut or 1.0)
        end
    end

    if body.dictLoaded then RemoveAnimDict(anim.dict) end

    for index = 1, #body.objects do
        local object = body.objects[index]

        if DoesEntityExist(object) then
            DetachEntity(object, true, false)
            DeleteEntity(object)
        end

        body.objects[index] = nil
    end

    for model in pairs(body.models) do
        SetModelAsNoLongerNeeded(model)
        body.models[model] = nil
    end
end

local function startBody(body)
    local ped = PlayerPedId()
    local anim = body.anim

    if anim and anim.scenario then
        TaskStartScenarioInPlace(ped, anim.scenario, 0, anim.playEnter ~= false)
        body.playing = true
    elseif anim and anim.dict and anim.clip then
        if loaded(RequestAnimDict, HasAnimDictLoaded, anim.dict) then
            body.dictLoaded = true

            if body.cancelled or body.stopped then return end

            playAnim(ped, body)
            body.playing = true
        else
            warn("progress anim dict %s did not load", tostring(anim.dict))
        end
    end

    local props = propsOf(body.prop)

    for index = 1, #props do
        local prop = props[index]
        local model = type(prop.model) == "string" and GetHashKey(prop.model) or prop.model

        -- Cancelled while the models loaded: start() cleans up what is already out.
        if body.cancelled or body.stopped then return end

        if type(model) == "number" and IsModelValid(model) and loaded(RequestModel, HasModelLoaded, model) then
            body.models[model] = true

            if body.cancelled or body.stopped then return end

            local at = GetEntityCoords(ped)
            local object = CreateObject(model, at.x, at.y, at.z, true, true, false)

            if object and object ~= 0 then
                local px, py, pz = xyz(prop.pos)
                local rx, ry, rz = xyz(prop.rot)

                SetEntityCollision(object, false, false)
                AttachEntityToEntity(object, ped, GetPedBoneIndex(ped, prop.bone or 60309), px, py, pz, rx, ry, rz,
                    false, false, false, true, prop.rotOrder or 0, true)

                body.objects[#body.objects + 1] = object
            end
        else
            warn("progress prop %s did not load", tostring(prop.model))
        end
    end

    if body.cancelled or body.stopped then return end

    -- Something knocked the clip off (a bump, a ragdoll the caller allowed): play it again.
    if body.dictLoaded then
        CreateThread(function()
            while body.live do
                Wait(WATCH_MS)

                if not body.live then break end

                local now = PlayerPedId()

                if not IsEntityPlayingAnim(now, anim.dict, anim.clip, 3) and not IsPedRagdoll(now) then
                    playAnim(now, body)
                end
            end
        end)
    end
end

-- The old ProgressBar without a disable table: driving held ({ car = true }) as released scripts expect,
-- and attacks held as gg_lib's own bar always did.
local LEGACY_DISABLE = { car = true, combat = true }

local function ggBar(body)
    local data = body.data

    local called, done = ours("ggProgress", {
        duration      = data.duration,
        label         = data.label,
        accent        = data.accent,
        canCancel     = body.canCancel,
        disable       = body.disable or (body.legacy and LEGACY_DISABLE) or nil,
        useWhileDead  = body.allow.useWhileDead,
        allowRagdoll  = body.allow.allowRagdoll,
        allowFalling  = body.allow.allowFalling,
        allowSwimming = body.allow.allowSwimming,
        allowCuffed   = body.allow.allowCuffed,
    })

    return called and done == true
end

local function oxBar(body)
    local data = body.data
    local copy = {}

    for key, value in pairs(data) do copy[key] = value end

    copy.canCancel = body.canCancel
    if copy.disable == nil and body.legacy then copy.disable = { car = true } end

    local style = body.style or setting("interface.ox_progress_style") or "circle"
    local ran, done

    if style == "bar" then
        ran, done = ox("progressBar", copy)
    else
        copy.position = copy.position or setting("interface.ox_progress_position") or "bottom"
        ran, done = ox("progressCircle", copy)
    end

    if ran then return done == true end

    -- ox_lib went away between the check and the call.
    body.provider = DEFAULT
    startBody(body)

    if body.cancelled or body.stopped then return false end

    return ggBar(body)
end

local framework = nil

local function qbBar(body)
    local data, answer = body.data, promise.new()
    local disable = body.disable

    -- No disable table: the old call's movement, driving and combat held, mouse free.
    local controls = disable and {
        disableMovement = disable.move == true,
        disableCarMovement = disable.car == true,
        disableMouse = disable.mouse == true,
        disableCombat = disable.combat == true,
    } or { disableMovement = true, disableCarMovement = true, disableMouse = false, disableCombat = true }

    framework = framework or exports["qb-core"]:GetCoreObject()
    framework.Functions.Progressbar("gg_lib_progressbar", data.label, data.duration,
        body.allow.useWhileDead, body.canCancel, controls,
        {}, {}, {}, function() answer:resolve(true) end, function() answer:resolve(false) end)

    return Citizen.Await(answer) == true
end

local function esxBar(body)
    local data, answer = body.data, promise.new()
    local core = exports.es_extended:getSharedObject()

    core.Progressbar(data.label, data.duration, {
        FreezePlayer = false,
        onFinish = function() answer:resolve(true) end,
        onCancel = function() answer:resolve(false) end,
    })

    return Citizen.Await(answer) == true
end

local BARS = { gg = ggBar, qb = qbBar, esx = esxBar, custom = ggBar }

-- Scripts released before 1.0.33 ran the old ProgressBar on ox_lib's bar and stop it through ox_lib
-- itself: gg_casino 1.0.6's crate work calls lib.progressActive() and lib.cancelProgress(). The bar
-- is gg_lib's own now, so in a script that loads ox_lib those two names answer for gg_lib's bars as
-- well, and still for ox_lib's (progressActive and cancelProgress ask ox_lib last).
local oxNames = false

local function answerOxNames()
    if oxNames then return end

    local oxLib = lib

    if type(oxLib) ~= "table" or rawget(oxLib, "name") ~= "ox_lib" then return end

    oxNames = true

    rawset(oxLib, "progressActive", function() return gg.display.progressActive() end)
    rawset(oxLib, "cancelProgress", function() return gg.display.cancelProgress() end)
end

-- Death, ragdoll, falling, swimming or cuffs end the bar unless the call
-- allows them, and a bar won't start on a dead player. legacy is gg_lib's old ProgressBar, which
-- released scripts still call with only { label, duration } and which ran on a third-party bar
-- until 1.0.32: cancel is on unless canCancel = false (X or Esc), and driving is held.
-- The new calls cancel only with canCancel = true. Whatever a call passes wins.
local function start(data, legacy, style)
    if type(data) ~= "table" then return false end

    local duration = tonumber(data.duration)

    if not duration or duration <= 0 then
        warn("progress needs a duration")
        return false
    end

    if run then return false end

    answerOxNames()

    local allow = {
        useWhileDead  = data.useWhileDead == true,
        allowRagdoll  = data.allowRagdoll == true,
        allowFalling  = data.allowFalling == true,
        allowSwimming = data.allowSwimming == true,
        allowCuffed   = data.allowCuffed == true,
    }

    if not allow.useWhileDead and IsEntityDead(PlayerPedId()) then return false end

    local chosen = choose("interface.progressbar", BAR_RESOURCE)

    local body = {
        data      = data,
        legacy    = legacy,
        style     = style,
        provider  = chosen,
        canCancel = legacy and data.canCancel ~= false or data.canCancel == true,
        disable   = type(data.disable) == "table" and data.disable or nil,
        allow     = allow,
        anim      = type(data.anim) == "table" and data.anim or nil,
        prop      = data.prop,
        objects   = {},
        models    = {},
        live      = true,
    }

    run = body

    local ok, result = xpcall(function()
        if chosen == "ox" then
            body.barStarted = true
            return oxBar(body)
        end

        startBody(body)

        if body.cancelled or body.stopped then return false end

        body.barStarted = true

        return (BARS[chosen] or ggBar)(body)
    end, failed)

    stopBody(body)

    if run == body then run = nil end

    if not ok then
        warn("progress failed\n%s", result)
        return false
    end

    return result == true
end

function gg.display.progress(data) return start(data, false, nil) end
function gg.display.progressBar(data) return start(data, false, "bar") end
function gg.display.progressCircle(data) return start(data, false, "circle") end
function gg.display.ProgressBar(data) return start(data, true, nil) end

-- Any bar on this client: this script's, gg_lib's own, or the ox provider's.
function gg.display.progressActive()
    if run then return true end

    local called, active = ours("ggProgressActive")

    if called and active then return true end

    local ran, oxActive = ox("progressActive")

    return ran and oxActive == true or false
end

local CANCEL = {
    gg     = function() ours("ggProgressCancel") end,
    custom = function() ours("ggProgressCancel") end,
    ox     = function() ox("cancelProgress") end,
    qb     = function() TriggerEvent("progressbar:client:cancel") end,
    esx    = function() exports.esx_progressbar:CancelProgressbar() end,
}

-- Cancels whatever bar is up. From Lua it always works; canCancel is only the player's key.
function gg.display.cancelProgress()
    local body = run

    if body then
        body.cancelled = true

        -- Still loading its anim or props: start() sees the flag and never opens the bar,
        -- so a bar another script has up is left alone.
        if body.barStarted then
            local ok, err = xpcall(CANCEL[body.provider] or CANCEL.gg, failed)

            if not ok then warn("cancelProgress failed\n%s", err) end
        end

        return true
    end

    local called, cancelled = ours("ggProgressCancel")

    if called and cancelled then return true end

    local ran, active = ox("progressActive")

    if ran and active then
        ox("cancelProgress")
        return true
    end

    return false
end

-- MARK: Skill check

-- areaSize is degrees of the circle; the speed is gg_lib's base times speedMultiplier.
local DIFFICULTY = {
    easy   = { areaSize = 50, speedMultiplier = 1 },
    medium = { areaSize = 40, speedMultiplier = 1.5 },
    hard   = { areaSize = 25, speedMultiplier = 1.75 },
}

local BASE_SPEED = 200

local function roundOf(value)
    if type(value) == "string" then return DIFFICULTY[value:lower()] end

    if type(value) == "table" and (value.areaSize or value.speedMultiplier) then
        return {
            areaSize = tonumber(value.areaSize) or DIFFICULTY.easy.areaSize,
            speedMultiplier = tonumber(value.speedMultiplier) or 1,
        }
    end

    return nil
end

-- How many rounds: random between the owner's fewest and most (GG settings, Interface).
local function skillRounds()
    local least = math.max(1, math.floor(tonumber(setting("interface.skillcheck_least")) or 2))
    local most  = math.max(1, math.floor(tonumber(setting("interface.skillcheck_most")) or 5))

    return math.random(math.min(least, most), math.max(least, most))
end

-- One gg skill check. The difficulties given set how wide the mark is and how fast it runs (their mean); how many rounds
-- it takes is the owner's setting. gg's game narrows the zone and speeds up each round itself.
function gg.display.skillCheck(difficulty, inputs)
    local rounds = {}

    if type(difficulty) == "table" and difficulty[1] ~= nil then
        for index = 1, #difficulty do
            local round = roundOf(difficulty[index])

            if round then rounds[#rounds + 1] = round end
        end
    else
        rounds[1] = roundOf(difficulty or "easy")
    end

    if #rounds == 0 then
        warn("skillCheck: '%s' is not a difficulty", tostring(difficulty))
        return false
    end

    local area, speed = 0, 0

    for index = 1, #rounds do
        area = area + rounds[index].areaSize
        speed = speed + rounds[index].speedMultiplier
    end

    local pool = {}

    if type(inputs) == "string" then
        pool[1] = inputs:upper()
    elseif type(inputs) == "table" then
        for index = 1, #inputs do pool[#pool + 1] = tostring(inputs[index]):upper() end
    end

    if #pool == 0 then pool[1] = "E" end

    -- ox_lib picks a key from the inputs for every round; gg's game takes them in order.
    local count = skillRounds()
    local keys = {}

    for index = 1, count do keys[index] = pool[math.random(#pool)] end

    local called, won = ours("ggMinigame", "skillcheck", {
        rounds = count,
        zone   = math.max(8, math.min(90, math.floor(area / #rounds + 0.5))),
        speed  = math.floor(BASE_SPEED * speed / #rounds + 0.5),
        keys   = keys,
    })

    return called and won == true
end

function gg.display.skillCheckActive()
    local called, active = ours("ggMinigameActive")

    return called and active == true
end

function gg.display.cancelSkillCheck()
    local called, cancelled = ours("ggMinigameCancel")

    return called and cancelled == true
end

-- MARK: Old names

gg.display.DoTextui = gg.display.textUI
gg.display.RemoveTextui = gg.display.hideTextUI

-- MARK: Cleanup

AddEventHandler("onClientResourceStop", function(resource)
    if resource ~= RESOURCE then return end

    if run then
        local body = run

        gg.display.cancelProgress()
        stopBody(body)
        run = nil
    end

    gg.display.hideTextUI()
    hideHelp()
end)
