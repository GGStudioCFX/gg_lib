CityHall = CityHall or {}

--------------------------------------------------
-- MARK: Clerks
--------------------------------------------------

-- They stand as every GG job's people do: back turned, they notice who walks in, turn and say hello
-- (gg.npc.work, which follows the owner's NPC Intro switch). Talking to one opens the side menu.

local RENDER_RANGE = 60.0
local REACH        = 2.5
local FALLBACK_PED = "a_f_y_business_02"
local GREET_RANGE  = 4.5

local blips, points = {}, {}
local builtIn = nil

local function say(key, ...) return lang:get(key, ...) end

--------------------------------------------------
-- MARK: The side menu
--------------------------------------------------

local MENU = "gg_cityhall_clerk"
local openMenu

local function iconOf(row) return row.icon:match("^lib:(.+)$") or "briefcase" end

local function done(result)
    CityHall.Notify(result.ok and result.message or result.error, result.ok and "success" or "error")
end

-- A second look before a real job is given up; someone unemployed is simply hired.
local function sure(boot, title)
    local job = boot.me.job

    if not job or not boot.can_quit then return true end

    return gg.menu.confirm({ title = title, text = say("menu_leave_job", job.label), accent = schema.accent() })
end

local function showRow(boot, row)
    local routed = CityHall.route == row.id
    local items = {
        { title = row.company ~= "" and row.company or row.label, description = row.description ~= "" and row.description or say("ui_place_no_description"), icon = iconOf(row), iconColor = row.color, readOnly = true },
    }

    if row.current then
        items[#items + 1] = { title = say("ui_place_current"), icon = "circle-check", readOnly = true }
    elseif row.can_apply then
        items[#items + 1] = {
            title = say("ui_job_take"), icon = "briefcase",
            description = row.grade_label ~= "" and say("menu_starts_as", row.grade_label) or nil,
            onSelect = function()
                if sure(boot, row.label) then done(CityHall.Run("take_job", { id = row.id }, "clerk")) end
            end,
        }
    end

    items[#items + 1] = {
        title = say(routed and "ui_gps_clear" or "ui_gps_set"), icon = routed and "xmark" or "location-arrow",
        onSelect = function() CityHall.Run("gps", { id = not routed and row.id or nil }) end,
    }

    gg.menu.show({ id = MENU .. "_row", title = row.label, accent = schema.accent(), items = items, parent = MENU })
end

function openMenu(clerk)
    if IsPedInAnyVehicle(PlayerPedId(), false) then return end

    local boot = CityHall.Run("boot", {}, "clerk")

    if not boot.ok then return CityHall.Notify(boot.error) end

    local job = boot.me.job
    local items = {
        { title = job and job.label or say("ui_overview_no_job"), description = job and job.gradeLabel ~= "" and job.gradeLabel or say("ui_overview_current"), icon = "id-badge", readOnly = true },
    }
    local places = {}

    for _, row in ipairs(boot.listings) do
        local item = { title = row.label, description = row.current and say("ui_place_current") or row.company ~= "" and row.company or nil, icon = iconOf(row), iconColor = row.color, arrow = true, onSelect = function() showRow(boot, row) end }

        if row.kind == "job" then items[#items + 1] = item else places[#places + 1] = item end
    end

    if #places > 0 then
        gg.menu.register({ id = MENU .. "_places", title = say("ui_filter_places"), accent = schema.accent(), items = places, parent = MENU })
        items[#items + 1] = { title = say("ui_filter_places"), description = say("menu_places"), icon = "map-location-dot", menu = MENU .. "_places" }
    end

    if boot.can_quit then
        items[#items + 1] = {
            title = say("ui_job_quit"), icon = "right-from-bracket",
            onSelect = function()
                if sure(boot, say("ui_job_quit")) then done(CityHall.Run("quit_job", {}, "clerk")) end
            end,
        }
    end

    gg.menu.show({ id = MENU, title = clerk.label, accent = schema.accent(), items = items })
end

--------------------------------------------------
-- MARK: In the world
--------------------------------------------------

local function createPed(clerk)
    local model = clerk.model

    if not gg.util.loadModel(model) then
        model = FALLBACK_PED

        if not gg.util.loadModel(model) then return nil end
    end

    local at = clerk.coords
    local ped = CreatePed(4, model, at.x, at.y, at.z - 1.0, at.w, false, true)

    SetModelAsNoLongerNeeded(model)

    if not ped or ped == 0 or not DoesEntityExist(ped) then return nil end

    SetBlockingOfNonTemporaryEvents(ped, true)
    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    SetPedCanRagdoll(ped, false)
    SetPedConfigFlag(ped, 32, false)
    SetPedConfigFlag(ped, 33, false)
    SetPedConfigFlag(ped, 104, true)
    SetPedCanBeTargetted(ped, false)
    SetPedSuffersCriticalHits(ped, false)

    return ped
end

local function leave(point)
    point.visit = (point.visit or 0) + 1

    local ped = point.clerk

    point.clerk = nil

    if ped and DoesEntityExist(ped) then
        gg.target.removeEntity(ped)
        DeleteEntity(ped)
    end
end

local function enter(point, clerk, index)
    point.visit = (point.visit or 0) + 1

    local visit = point.visit
    local ped = createPed(clerk)

    -- They walked off again while the model loaded.
    if point.visit ~= visit then
        if ped then DeleteEntity(ped) end

        return
    end

    if not ped then return end

    point.clerk = ped

    gg.target.addEntity(ped, {
        distance = REACH,
        options  = {
            {
                num = 1, name = ("gg_cityhall_clerk_%d"):format(index), icon = "fas fa-landmark", label = clerk.label, distance = REACH,
                action = function() CreateThread(function() openMenu(clerk) end) end,
            },
        },
    })

    gg.npc.work(ped, {
        scene = clerk.scene, home = clerk.coords, greet = GREET_RANGE,
        speech = { enabled = clerk.speech, onEnter = schema.CLERK_GREET, onExit = schema.CLERK_BYE },
    })
end

local function addBlip(coords, blip, label)
    if blip.show then blips[#blips + 1] = gg.blip.createBlip({ coords = coords, sprite = blip.sprite, color = blip.color, scale = blip.scale, name = label }) end
end

local function clear()
    for _, id in ipairs(blips) do gg.blip.deleteBlip(id) end

    for _, point in ipairs(points) do
        leave(point)
        point:remove()
    end

    blips, points = {}, {}
end

local function build()
    clear()

    builtIn = lang.code()

    if not cfg.general.enabled then return end

    for index, clerk in ipairs(cfg.clerks) do
        addBlip(clerk.coords.xyz, clerk.blip, clerk.label)

        points[#points + 1] = gg.points.new({
            coords   = clerk.coords.xyz,
            distance = RENDER_RANGE,
            onEnter  = function(self) enter(self, clerk, index) end,
            onExit   = leave,
        })
    end

    -- A GG job makes its own blip; the owner's other jobs and places get theirs here.
    for _, row in ipairs(cfg.rows) do
        if row.enabled and row.resource == "" then addBlip(row.coords.xyz, row.blip, row.label) end
    end
end

gg.ready(function()
    build()

    settings.onChange(function(changed)
        for _, path in ipairs(changed or {}) do
            if path:find("^settings%.general%.") or path:find("^settings%.clerks%.") or path:find("^settings%.listings%.") then return build() end
        end
    end)

    settings.generic.onChange(function()
        if lang.code() ~= builtIn then build() end
    end)
end)

AddEventHandler("onResourceStop", function(resource)
    if resource == GetCurrentResourceName() then clear() end
end)
