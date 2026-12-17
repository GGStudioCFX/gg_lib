gg = gg or {}
gg.print = gg.print or { error = print, warn = print, log = print }

--------------------------------------------------
-- MARK: The World Editor (server)
--------------------------------------------------

-- Sag, 2026-12-11: one in-game editor for every job's positions, hosted in gg_lib. "having like an in-game editor
-- for positions and allowing all their admins to edit it, and obviously having like if someone's editing one of them,
-- it won't allow other people to alter that".
--
-- One job at a time (Sag, later that day: "I'm not saying I want them to be able to edit every job. The idea is we want
-- them to be able to edit the certain job they're on ... they shouldn't be able to edit hunting if they're using the
-- editor on Go Postal"). It opens from the job's own location setup in /ggsettings, never a command (Sag 12-12: "we'll
-- never have like GG editor ... it's always going to be just something that's packed into the locations").
--
-- Only the lists a job marks, all of them at once (Sag 12-13, after the per-tab Open Editor: "What it really should be
-- is more of just like a button on the thing. So it'll be like edit routes ... I think we should mainly focus on just
-- routes because that's more of like the use case for it ... having all of the positions just automatically like pop
-- up when you open it is kind of nice ... it's got to be the same logic for every job"): a setting is in the editor
-- when it says so, `editor = "Edit Routes"` (the words on its button in /ggsettings, where its entries button was) or
-- `editor = true`. Every marked list of the job shows when the editor opens, on the one whose button was pressed. A
-- column of a marked list with `editor = false` stays out. Peds and vehicles keep their own tools (the position
-- gizmo, the Studio's lists): an unmarked list is never here. A script's own button (ggOpenWorldEditor) opens the same.
--
-- A point is shown as what really stands there (Sag 12-12: "for this one we just want to pass like a box ... Sometimes
-- it might be like a whole scene, like it might pass like a ped holding, or like a ped interacting, doing an animation
-- while looking at a box"): a setting's or column's `preview` (core/client/world_editor.lua, sceneOf), else its model,
-- else a stand-in ped.
--
-- What it edits: every list of positions the job declares (settings.shape.positions, a list of `coords`), every
-- positions column in a list of rows (settings.column.positions: Boosting's mission places), and every single spot
-- (a `coords` setting, or a `coords` column of a row: a place's car spot). Zones (edit_mode = "polygon") keep the
-- Studio's own zone tools. Rows are grouped by their enum column (Boosting: by mission), and every point carries the
-- GTA area it is in (gg.places.area: "Mirror Park", region "vinewood"), the editor's name for a location (Sag: "areas
-- are already set up in the game natively ... a very strong starting point into the editors as like, one of the
-- identifiers for a location").
--
-- One editor per list: the admin who picks a list in the editor holds it until he picks another, leaves, or goes
-- quiet for IDLE_MS. Nobody else can change it meanwhile, in the editor or in /ggsettings (settings_host's save asks
-- GGWorldEditor.holder). Every change is saved at once through the script's own settings store (ggSettingsApply),
-- so the script sees it live, exactly as a Studio save.

GGWorldEditor = GGWorldEditor or {}

local IDLE_MS    = 15 * 60 * 1000   -- a held list with no change and no sign of life for this long is let go
local MAX_POINTS = 2000             -- one list's most points
local BACKUP_MAX = 15               -- backups kept per job, newest first

local viewers = {}   -- src -> the job (resource) his editor is open on
local locks   = {}   -- "resource|path" -> { src, name, at }
local holding = {}   -- src -> the "resource|path" he holds
local traffic = true -- the editor bucket's traffic and peds, for everyone in it
local sessions = {}  -- src -> { resource, id, paths }: his editor session's backup

local function lockKey(resource, path)
    return resource .. "|" .. path
end

local function nameOf(src)
    local name = GetPlayerName(src)

    return (type(name) == "string" and name ~= "") and name or ("#" .. tostring(src))
end

local function finite(value)
    value = tonumber(value)

    if not value or value ~= value or value == math.huge or value == -math.huge then return nil end

    return value
end

-- gg.places (modules/places), loaded into gg_lib's own server the first time the editor needs an area.
local placesApi = nil

local function placesLib()
    if placesApi ~= nil then return placesApi or nil end

    placesApi = false

    if not (gg.places and gg.places.area) then
        for _, file in ipairs({ "modules/places/shared.lua", "modules/places/server.lua" }) do
            local source = LoadResourceFile(GetCurrentResourceName(), file)
            local chunk = source and load(source, "@@gg_lib/" .. file, "t")

            if not chunk then return nil end

            local ok, err = pcall(chunk)

            if not ok then
                gg.print.error(("World Editor: %s failed to load: %s"):format(file, tostring(err)))
                return nil
            end
        end
    end

    if gg.places and gg.places.area then placesApi = gg.places end

    return placesApi or nil
end

-- The GTA area a point is in: its name and its region's id; nil out at sea.
local function areaAt(point)
    local lib = placesLib()

    if not lib then return nil end

    local ok, area = pcall(lib.area, { x = point.x, y = point.y })

    if ok and type(area) == "table" then return area end

    return nil
end

local function tagAreas(points)
    for _, point in ipairs(points) do
        local area = areaAt(point)

        point.area = area and area.name or nil
        point.region = area and area.region or nil
    end

    return points
end

local function regionList()
    local lib = placesLib()
    local ok, list = false, nil

    if lib and lib.regions then ok, list = pcall(lib.regions) end

    local out = {}

    for _, region in ipairs(ok and type(list) == "table" and list or {}) do
        out[#out + 1] = { id = region.id, name = region.name }
    end

    return out
end

-- A position as a script may keep it: a table, or FiveM's vector3/vector4 (type() names those, not "table").
local POSITION = { table = true, vector3 = true, vector4 = true, userdata = true }

local function field(value, key)
    local ok, out = pcall(function() return value[key] end)

    return ok and out or nil
end

local function pointsOf(list)
    local out = {}

    if type(list) ~= "table" then return out end

    for _, point in ipairs(list) do
        if POSITION[type(point)] then
            point = type(point) == "table" and point or { x = field(point, "x"), y = field(point, "y"), z = field(point, "z"), w = field(point, "w") }

            local x, y, z = finite(point.x), finite(point.y), finite(point.z)

            if x and y and z then
                out[#out + 1] = { x = x, y = y, z = z, heading = (finite(point.heading) or finite(point.w) or 0.0) % 360 }
            end
        end
    end

    return out
end

-- A single spot (a `coords` value) as a list of none or one point.
local function pointOf(value)
    if not POSITION[type(value)] then return {} end

    return pointsOf({ value })
end

-- The pin's face (web/public/editor/<face>.png): the script's own (editor_icon), else read from the list's words.
local FACES = { dot = true, house = true, store = true, car = true, person = true, box = true }

local function faceFor(def, words)
    if type(def.editor_icon) == "string" and FACES[def.editor_icon] then return def.editor_icon end

    words = " " .. (words or ""):lower():gsub("[^%a]+", " ") .. " "

    -- Whole words only ("van" is not in "advance"), with their plurals ("houses", "businesses", "boxes").
    local function any(list)
        for _, word in ipairs(list) do
            if words:find(" " .. word .. "s? ") or words:find(" " .. word .. "es ") then return true end
        end

        return false
    end

    if any({ "house", "home", "door", "doorstep", "porch" }) then return "house" end
    if any({ "business", "shop", "store", "counter", "till" }) then return "store" end
    if any({ "vehicle", "car", "van", "truck", "bus", "garage", "parking", "bay", "spawn", "trailer" }) then return "car" end
    if any({ "ped", "npc", "clerk", "customer", "worker", "guard" }) then return "person" end
    if any({ "box", "boxe", "parcel", "package", "drop", "crate", "pallet" }) then return "box" end

    return "dot"
end

local function describeOf(resource)
    local ok, described = pcall(function()
        return exports[resource]:ggSettingsDescribe()
    end)

    if ok and type(described) == "table" and type(described.entries) == "table" then return described end

    return nil
end

local function sectionOf(described, id)
    for _, group in ipairs(described.groups or {}) do
        if group.id == id then return group.label end
    end

    return nil
end

local function rowName(row, index)
    if type(row) == "table" then
        for _, key in ipairs({ "label", "name", "title", "id" }) do
            local value = row[key]

            if (type(value) == "string" and value ~= "") or type(value) == "number" then return tostring(value) end
        end
    end

    return ("#%d"):format(index)
end

-- What a row is called, so a save can tell the row it was opened on from one that has moved into its place.
local function rowId(row)
    if type(row) ~= "table" then return nil end

    local value = row.id or row.key or row.name or row.label

    if type(value) == "string" or type(value) == "number" then return tostring(value) end

    return nil
end

local function isPoints(def)
    return type(def) == "table" and def.type == "list" and def.item_type == "coords"
        and def.edit_mode ~= "polygon" and def.view ~= "map"
end

local function isSpot(def)
    return type(def) == "table" and def.type == "coords" and def.edit_mode ~= "polygon" and def.view ~= "map"
end

-- The scene a point stands for (a setting's or column's `preview`), plain data for the game: the thing at the point
-- (model, offset from the point in its facing, heading, ground) and a ped beside it (model, offset, heading, anim
-- { dict, clip, flag }, scenario, hold { model, bone, offset, rotation }). nil without one.
local function plainVector(value)
    if type(value) ~= "table" and type(value) ~= "vector3" then return nil end

    local x, y, z = tonumber(value.x), tonumber(value.y), tonumber(value.z)

    if not (x and y and z) then return nil end

    return { x = x + 0.0, y = y + 0.0, z = z + 0.0 }
end

local function sceneOf(def)
    local raw = type(def.preview) == "table" and def.preview or nil

    if not raw then return nil end

    local text = function(value) return type(value) == "string" and value ~= "" and value or nil end
    local scene = {
        model   = text(raw.model),
        -- A stock model to show when `model` is not streamed on this server (a job's own prop pack left out).
        fallback = text(raw.fallback),
        offset  = plainVector(raw.offset),
        heading = tonumber(raw.heading),
        ground  = raw.ground ~= false,
    }

    if type(raw.ped) == "table" and text(raw.ped.model) then
        local ped, anim, hold = raw.ped, type(raw.ped.anim) == "table" and raw.ped.anim or nil, type(raw.ped.hold) == "table" and raw.ped.hold or nil

        scene.ped = {
            model    = ped.model,
            offset   = plainVector(ped.offset),
            heading  = tonumber(ped.heading),
            scenario = text(ped.scenario),
            anim     = anim and text(anim.dict) and text(anim.clip) and { dict = anim.dict, clip = anim.clip, flag = tonumber(anim.flag) } or nil,
            hold     = hold and text(hold.model) and {
                model = hold.model, bone = tonumber(hold.bone), offset = plainVector(hold.offset), rotation = plainVector(hold.rotation),
            } or nil,
        }
    end

    if not scene.model and not scene.ped then return nil end

    return scene
end

local function previewOf(def)
    if type(def.preview_model) == "string" and def.preview_model ~= "" then return def.preview_model end

    if type(def.preview_object) == "table" and type(def.preview_object.model) == "string" then return def.preview_object.model end

    return nil
end

-- The column a list's rows are grouped by: its first enum in row_fields, else its first enum column (Boosting's places:
-- by mission). Answers the key and a value -> label table.
local function branchOf(entry)
    local byKey = {}

    for _, field in ipairs(entry.item or {}) do
        if type(field.key) == "string" then byKey[field.key] = field end
    end

    local pick = nil

    for _, key in ipairs(type(entry.row_fields) == "table" and entry.row_fields or {}) do
        if byKey[key] and byKey[key].type == "enum" then pick = byKey[key] break end
    end

    if not pick then
        for _, field in ipairs(entry.item or {}) do
            if field.type == "enum" and type(field.key) == "string" then pick = field break end
        end
    end

    if not pick then return nil end

    local labels = {}

    for _, option in ipairs(type(pick.options) == "table" and pick.options or {}) do
        if type(option) == "table" and option.value ~= nil then
            labels[tostring(option.value)] = tostring(option.label or option.value)
        elseif type(option) == "string" then
            labels[option] = option
        end
    end

    return pick.key, labels
end

-- What a row is called when it has no name of its own: its number among its branch and the area of its first point.
local function rowTitle(row, number, columns)
    local named = nil

    if type(row) == "table" then
        for _, key in ipairs({ "label", "name", "title" }) do
            if type(row[key]) == "string" and row[key] ~= "" then named = row[key] break end
        end
    end

    if named then return named end

    for _, field in ipairs(columns) do
        local value = type(row) == "table" and row[field.key] or nil
        local first = isSpot(field) and pointOf(value)[1] or pointsOf(value)[1]
        local area = first and areaAt(first)

        if area then return ("%d · %s"):format(number, area.name) end
    end

    return ("%d"):format(number)
end

-- A setting the job put in the editor: `editor = "Edit Routes"` (its button's words) or `editor = true`.
local function marked(entry)
    return entry.editor == true or (type(entry.editor) == "string" and entry.editor ~= "")
end

-- Every list of positions a script marked, as the editor's groups (one per list of points, row column or single spot).
-- `only` keeps one setting's.
local function groupsOf(resource, described, only)
    local out = {}
    local script = described.label or resource

    for _, entry in ipairs(described.entries) do
        if not entry.server_only and marked(entry) and (only == nil or entry.path == only) then
            local section = sectionOf(described, entry.group)

            if entry.type == "list" and isPoints(entry) then
                out[#out + 1] = {
                    key      = lockKey(resource, entry.path),
                    resource = resource,
                    script   = script,
                    section  = section,
                    path     = entry.path,
                    label    = entry.label or entry.path,
                    heading  = entry.heading ~= false,
                    model    = previewOf(entry),
                    preview  = sceneOf(entry),
                    gap      = finite(entry.min_gap),
                    face     = faceFor(entry, ("%s %s"):format(entry.label or "", entry.path)),
                    points   = tagAreas(pointsOf(entry.value)),
                }
            elseif isSpot(entry) then
                out[#out + 1] = {
                    key      = lockKey(resource, entry.path),
                    resource = resource,
                    script   = script,
                    section  = section,
                    path     = entry.path,
                    label    = entry.label or entry.path,
                    single   = true,
                    nullable = entry.nullable == true,
                    heading  = entry.heading ~= false,
                    model    = previewOf(entry),
                    preview  = sceneOf(entry),
                    gap      = finite(entry.min_gap),
                    face     = faceFor(entry, ("%s %s"):format(entry.label or "", entry.path)),
                    points   = tagAreas(pointOf(entry.value)),
                }
            elseif entry.type == "list" and type(entry.item) == "table" and type(entry.value) == "table" then
                local columns = {}

                for _, field in ipairs(entry.item) do
                    if (isPoints(field) or isSpot(field)) and type(field.key) == "string" and field.editor ~= false then
                        columns[#columns + 1] = field
                    end
                end

                if #columns > 0 then
                    local branchKey, branchLabels = branchOf(entry)
                    local numbers = {}

                    for index, row in ipairs(entry.value) do
                        local branch = branchKey and type(row) == "table" and row[branchKey] ~= nil and tostring(row[branchKey]) or nil

                        numbers[branch or ""] = (numbers[branch or ""] or 0) + 1

                        local title = rowTitle(row, numbers[branch or ""], columns)

                        for _, field in ipairs(columns) do
                            local value = type(row) == "table" and row[field.key] or nil
                            local single = isSpot(field)

                            out[#out + 1] = {
                                key          = ("%s|%s|%d|%s"):format(resource, entry.path, index, field.key),
                                resource     = resource,
                                script       = script,
                                section      = section,
                                path         = entry.path,
                                list         = entry.label or entry.path,
                                row          = index,
                                row_id       = rowId(row),
                                row_label    = title,
                                branch       = branch,
                                branch_label = branch and (branchLabels[branch] or branch) or nil,
                                column       = field.key,
                                label        = field.label or field.key,
                                single       = single or nil,
                                nullable     = single and field.nullable == true or nil,
                                heading      = field.heading ~= false,
                                model        = previewOf(field),
                                preview      = sceneOf(field),
                                gap          = finite(field.min_gap),
                                face         = faceFor(field, ("%s %s %s"):format(field.label or "", field.key, entry.label or "")),
                                points       = tagAreas(single and pointOf(value) or pointsOf(value)),
                            }
                        end
                    end
                end
            end
        end
    end

    return out
end

-- The job this admin opens: a running GG script he may see, with at least one list it marked for the editor; nil
-- otherwise.
local function jobFor(src, resource)
    if type(resource) ~= "string" then return nil end

    local running = false

    for _, peer in ipairs(SettingsPeers and SettingsPeers.list() or {}) do
        if peer == resource then running = true break end
    end

    if not running or Admins.canView(src, resource) ~= true then return nil end

    local described = describeOf(resource)

    if not described then return nil end

    local groups = groupsOf(resource, described, nil)

    if #groups == 0 then return nil end

    return {
        resource = resource,
        label    = described.label or resource,
        editable = Admins.canEdit(src, resource) == true,
        groups   = groups,
    }
end

local function lockList()
    local out = {}

    for key, lock in pairs(locks) do
        out[key] = { src = lock.src, name = lock.name }
    end

    return out
end

local function broadcastLocks()
    local list = lockList()

    for src in pairs(viewers) do
        TriggerClientEvent("gg_lib:worldeditor:locks", src, list)
    end
end

local function release(src)
    local key = holding[src]

    if not key then return false end

    holding[src] = nil

    if locks[key] and locks[key].src == src then locks[key] = nil end

    return true
end

local function alive(src)
    return viewers[src] ~= nil and GetPlayerName(src) ~= nil
end

--- Who holds a list in the editor: src, name; nil when nobody does. /ggsettings refuses a save to a held list.
function GGWorldEditor.holder(resource, path)
    if type(resource) ~= "string" or type(path) ~= "string" then return nil end

    local lock = locks[lockKey(resource, path)]

    if lock and alive(lock.src) then return lock.src, lock.name end

    return nil
end

--- A job's settings changed (any save: /ggsettings, this editor, a restore, a reset; core/server/settings_live.lua):
--- every editor open on the job redraws those lists, but the admin who made the change (his own page has it already).
function GGWorldEditor.changed(resource, paths, actor)
    local others = {}

    for viewer, job in pairs(viewers) do
        if job == resource and GetPlayerName(viewer) ~= nil and (actor == nil or Admins.actor(viewer) ~= actor) then
            others[#others + 1] = viewer
        end
    end

    if #others == 0 or type(paths) ~= "table" then return end

    local fresh = describeOf(resource)

    if not fresh then return end

    local shown = {}

    for _, entry in ipairs(fresh.entries) do shown[entry.path] = entry end

    for _, path in ipairs(paths) do
        local entry = shown[path]
        local rows = false

        if entry and entry.type == "list" and type(entry.item) == "table" then
            for _, field in ipairs(entry.item) do
                if isPoints(field) or isSpot(field) then rows = true break end
            end
        end

        if entry and not entry.server_only and marked(entry) and (isPoints(entry) or isSpot(entry) or rows) then
            local groups = groupsOf(resource, fresh, path)

            for _, viewer in ipairs(others) do
                TriggerClientEvent("gg_lib:worldeditor:groups", viewer, resource, path, groups)
            end
        end
    end
end

--- The groups the editor shows (the lists of positions a script marked with `editor`), for the tests and the docs.
function GGWorldEditor.groupsOf(resource, described, only)
    return groupsOf(resource, described, only)
end

local function errorText(result)
    if type(result) ~= "table" then return tostring(result or "") end

    local parts = {}

    for path, message in pairs(result) do
        parts[#parts + 1] = path == "_" and tostring(message) or ("%s: %s"):format(path, tostring(message))
    end

    return table.concat(parts, "; ")
end

--------------------------------------------------
-- MARK: Backups
--------------------------------------------------

-- Sag: "backups potentially ctrl + z on sessions". The first change an editor session makes to a list keeps that list as
-- it was, in the session's backup (gg_lib's resource KVP, the last BACKUP_MAX per job); restoring one puts those lists
-- back after keeping what is there now as a backup of its own, so a restore can be undone too.

local function indexKey(resource) return ("gg_editor_backups:%s"):format(resource) end
local function backupKey(resource, id) return ("gg_editor_backup:%s:%s"):format(resource, id) end

local function readJsonKvp(key)
    local raw = GetResourceKvpString(key)

    if type(raw) ~= "string" or raw == "" then return nil end

    local ok, value = pcall(json.decode, raw)

    return ok and type(value) == "table" and value or nil
end

-- A setting's value as plain tables (a vector as { x, y, z, heading }), so it can be kept as JSON and applied back.
local function plainOf(value, depth)
    depth = depth or 0

    local kind = type(value)

    if kind == "vector3" or kind == "vector4" or kind == "userdata" then
        local x, y, z = field(value, "x"), field(value, "y"), field(value, "z")

        if x == nil then return nil end

        return { x = x, y = y, z = z, heading = kind == "vector4" and field(value, "w") or nil }
    end

    if kind ~= "table" then return value end

    if depth > 10 then return {} end

    local out = {}

    for key, item in pairs(value) do out[key] = plainOf(item, depth + 1) end

    return out
end

local function readIndex(resource)
    return readJsonKvp(indexKey(resource)) or {}
end

local function countPoints(value)
    if type(value) ~= "table" then return 0 end

    if value.x ~= nil then return 1 end

    local count = 0

    for _, item in ipairs(value) do
        if type(item) == "table" then
            if item.x ~= nil then
                count = count + 1
            else
                for _, field in pairs(item) do
                    if type(field) == "table" then
                        if field.x ~= nil then
                            count = count + 1
                        else
                            for _, inner in ipairs(field) do
                                if type(inner) == "table" and inner.x ~= nil then count = count + 1 end
                            end
                        end
                    end
                end
            end
        end
    end

    return count
end

-- Writes a backup and its line in the job's index (newest first), dropping the oldest past BACKUP_MAX.
local function writeBackup(resource, backup)
    SetResourceKvp(backupKey(resource, backup.id), json.encode(backup))

    local lists, points = {}, 0

    for path, value in pairs(backup.values) do
        lists[#lists + 1] = backup.labels and backup.labels[path] or path
        points = points + countPoints(value)
    end

    table.sort(lists)

    local line = { id = backup.id, at = backup.at, by = backup.by, kind = backup.kind, lists = lists, points = points }
    local index, out = readIndex(resource), { line }

    for _, other in ipairs(index) do
        if type(other) == "table" and other.id ~= backup.id then
            if #out < BACKUP_MAX then
                out[#out + 1] = other
            elseif type(other.id) == "string" then
                DeleteResourceKvp(backupKey(resource, other.id))
            end
        end
    end

    SetResourceKvp(indexKey(resource), json.encode(out))
end

local function newId(src)
    return ("%d_%d_%d"):format(os.time(), src, math.random(1000, 9999))
end

-- Before his session's first change to a list: that list as it is now goes into his session's backup.
local function keepBefore(src, resource, path, value, label)
    if value == nil then return end

    local session = sessions[src]

    if not session or session.resource ~= resource then
        session = { resource = resource, id = newId(src), paths = {} }
        sessions[src] = session
    end

    if session.paths[path] then return end

    session.paths[path] = true

    local backup = readJsonKvp(backupKey(resource, session.id))
        or { id = session.id, at = os.time(), by = nameOf(src), kind = "session", values = {}, labels = {} }

    backup.values[path] = plainOf(value)
    backup.labels[path] = label or path

    writeBackup(resource, backup)
end

--------------------------------------------------
-- MARK: Callbacks
--------------------------------------------------

-- Opens the editor on one job: data.resource (a marked setting's button in /ggsettings, a script's own button). Its
-- marked lists all show; the page opens on data.path (and row, column) by itself.
GGCallback.register("gg_lib:worldeditor:open", function(src, data)
    if not Admins.canView(src) then
        pcall(function()
            exports.gg_lib:ggShowNoAccess(src, { label = "World Editor", icon = "fa-map-location-dot" })
        end)

        return false, "no_access"
    end

    data = type(data) == "table" and data or {}

    local job = jobFor(src, data.resource)

    if not job then return false, "no_job" end

    local accent = nil

    if GenericSettings and GenericSettings.get then
        local ok, value = pcall(GenericSettings.get, "theme.primary_color")

        if ok and type(value) == "string" then accent = value end
    end

    local lang = Locales and Locales.strings and Locales.strings() or nil

    viewers[src] = job.resource
    sessions[src] = nil

    return true, {
        resource = job.resource,
        script   = job.label,
        groups   = job.groups,
        can_edit = job.editable,
        locks    = lockList(),
        regions  = regionList(),
        accent   = accent,
        traffic  = traffic,
        ui_lang  = lang,
    }
end)

-- Picks a list to edit: he holds it (and lets go of the one he held), or hears who holds it.
GGCallback.register("gg_lib:worldeditor:lock", function(src, data)
    if not viewers[src] then return false, "closed" end

    if type(data) ~= "table" or type(data.resource) ~= "string" or type(data.path) ~= "string" then
        return false, "bad"
    end

    if viewers[src] ~= data.resource then return false, "closed" end

    if not Admins.canEdit(src, data.resource) then return false, "no_access" end

    local key = lockKey(data.resource, data.path)
    local held = locks[key]

    if held and held.src ~= src and alive(held.src) then return false, "locked", held.name end

    if holding[src] ~= key then release(src) end

    locks[key] = { src = src, name = nameOf(src), at = GetGameTimer() }
    holding[src] = key

    broadcastLocks()

    return true
end)

GGCallback.register("gg_lib:worldeditor:unlock", function(src)
    if release(src) then broadcastLocks() end

    return true
end)

-- Still there: keeps his list held and his place in the editor bucket.
GGCallback.register("gg_lib:worldeditor:keep", function(src)
    if not viewers[src] then return false end

    local key = holding[src]

    if key and locks[key] and locks[key].src == src then locks[key].at = GetGameTimer() end

    if GGEditorBucket and GGEditorBucket.keep then GGEditorBucket.keep(src) end

    return true
end)

-- One change to a held list: its whole new list of points (or one row's column of them), saved through the
-- script's own settings store. Answers with the list's groups as they are now.
GGCallback.register("gg_lib:worldeditor:save", function(src, data)
    if type(data) ~= "table" or type(data.resource) ~= "string" or type(data.path) ~= "string" or type(data.points) ~= "table" then
        return false, "bad"
    end

    local resource, path = data.resource, data.path
    local lock = locks[lockKey(resource, path)]

    if not lock or lock.src ~= src then return false, "not_held" end

    if not Admins.canEdit(src, resource) then return false, "no_access" end

    lock.at = GetGameTimer()

    local points = pointsOf(data.points)

    if #points > MAX_POINTS then return false, "too_many" end

    if data.single and #points > 1 then return false, "bad" end

    local described = describeOf(resource)
    local entry = nil

    for _, candidate in ipairs(described and described.entries or {}) do
        if candidate.path == path then entry = candidate break end
    end

    if not entry or entry.server_only then return false, "gone" end

    -- The list as it is now, for his session's backup once the change goes through.
    local before = plainOf(entry.value)
    local value = points
    local row = tonumber(data.row)

    if row then
        local rows = entry.value
        local column = data.column

        if type(rows) ~= "table" or type(rows[row]) ~= "table" or type(column) ~= "string" then return false, "rows_moved" end

        if data.row_id ~= nil and rowId(rows[row]) ~= tostring(data.row_id) then return false, "rows_moved" end

        value = {}

        for index, item in ipairs(rows) do value[index] = item end

        local copy = {}

        for key, item in pairs(rows[row]) do copy[key] = item end

        local field = nil

        for _, candidate in ipairs(entry.item or {}) do
            if candidate.key == column then field = candidate break end
        end

        if not field then return false, "gone" end

        if isSpot(field) then
            if #points == 0 and field.nullable ~= true then return false, "required" end

            copy[column] = points[1]
        elseif isPoints(field) then
            copy[column] = points
        else
            return false, "gone"
        end

        value[row] = copy
    elseif isSpot(entry) then
        if #points == 0 and entry.nullable ~= true then return false, "required" end

        value = points[1]
    elseif not isPoints(entry) then
        return false, "gone"
    end

    local ok, response = pcall(function()
        return exports[resource]:ggSettingsApply({ [path] = value }, Admins.actor(src), nil)
    end)

    if not ok or type(response) ~= "table" then
        gg.print.error(("World Editor: saving %s in %s failed: %s"):format(path, resource, tostring(response)))

        return false, "save_failed"
    end

    if not response.ok then return false, "rejected", errorText(response.result) end

    keepBefore(src, resource, path, before, entry.label)

    -- The other editors on this job hear it from the save itself (GGWorldEditor.changed).
    local fresh = describeOf(resource)
    local groups = fresh and groupsOf(resource, fresh, path) or {}

    return true, groups
end)

-- The job's backups, newest first; his own session's is marked.
GGCallback.register("gg_lib:worldeditor:backups", function(src, data)
    local resource = viewers[src]

    if not resource or type(data) ~= "table" or data.resource ~= resource then return false, "closed" end

    local mine = sessions[src] and sessions[src].resource == resource and sessions[src].id or nil
    local out = {}

    for _, line in ipairs(readIndex(resource)) do
        if type(line) == "table" then
            out[#out + 1] = { id = line.id, at = line.at, by = line.by, kind = line.kind, lists = line.lists, points = line.points, current = line.id == mine }
        end
    end

    return true, out
end)

-- Puts back the lists a backup kept. What is there now is kept first as a backup of its own. Answers each list's
-- groups as they are now ({ [path] = groups }).
GGCallback.register("gg_lib:worldeditor:restore", function(src, data)
    if type(data) ~= "table" or type(data.resource) ~= "string" or type(data.id) ~= "string" then return false, "bad" end

    local resource = data.resource

    if viewers[src] ~= resource then return false, "closed" end

    if not Admins.canEdit(src, resource) then return false, "no_access" end

    local backup = readJsonKvp(backupKey(resource, data.id))

    if not backup or type(backup.values) ~= "table" or next(backup.values) == nil then return false, "gone" end

    for path in pairs(backup.values) do
        local lock = locks[lockKey(resource, path)]

        if lock and lock.src ~= src and alive(lock.src) then return false, "locked", lock.name end
    end

    local described = describeOf(resource)

    if not described then return false, "gone" end

    local current = {}

    for _, entry in ipairs(described.entries) do current[entry.path] = entry end

    local before = { id = newId(src), at = os.time(), by = nameOf(src), kind = "restore", values = {}, labels = {} }
    local changes = {}

    for path, value in pairs(backup.values) do
        local entry = current[path]

        if entry and not entry.server_only then
            before.values[path] = plainOf(entry.value)
            before.labels[path] = entry.label or path
            changes[path] = value
        end
    end

    if next(changes) == nil then return false, "gone" end

    writeBackup(resource, before)

    local ok, response = pcall(function()
        return exports[resource]:ggSettingsApply(changes, Admins.actor(src), nil)
    end)

    if not ok or type(response) ~= "table" then
        gg.print.error(("World Editor: restoring %s in %s failed: %s"):format(data.id, resource, tostring(response)))

        return false, "save_failed"
    end

    if not response.ok then return false, "rejected", errorText(response.result) end

    -- What he changes next starts a new session backup.
    sessions[src] = nil

    local fresh = describeOf(resource)
    local out = {}

    for path in pairs(changes) do out[path] = fresh and groupsOf(resource, fresh, path) or {} end

    return true, out
end)

-- Traffic and peds in the editor bucket, for everyone editing.
GGCallback.register("gg_lib:worldeditor:traffic", function(src, on)
    if not viewers[src] then return false end

    traffic = on == true

    if GGEditorBucket and GGEditorBucket.population then GGEditorBucket.population(traffic) end

    for viewer in pairs(viewers) do
        TriggerClientEvent("gg_lib:worldeditor:traffic", viewer, traffic)
    end

    return true, traffic
end)

-- He left the editor: his list is let go, and he goes back to /ggsettings on the script he came from.
GGCallback.register("gg_lib:worldeditor:close", function(src, data)
    viewers[src] = nil
    sessions[src] = nil

    if release(src) then broadcastLocks() end

    local studio = type(data) == "table" and data.studio or nil

    if type(studio) == "string" and studio ~= "" then
        pcall(function()
            exports.gg_lib:ggOpenSettings(src, studio)
        end)
    end

    return true
end)

-- exports.gg_lib:ggOpenWorldEditor(source, { resource = "gg_gopostal", path = "settings.routes.areas" }): a script's
-- own button into its editor: every list it marked, opened on one of them (row, column for a row's positions).
exports("ggOpenWorldEditor", function(src, focus)
    TriggerClientEvent("gg_lib:worldeditor:open", src, type(focus) == "table" and focus or nil)
end)

AddEventHandler("playerDropped", function()
    local src = source

    viewers[src] = nil
    sessions[src] = nil

    if release(src) then broadcastLocks() end
end)

CreateThread(function()
    while true do
        Wait(60000)

        local now, changed = GetGameTimer(), false

        for key, lock in pairs(locks) do
            if not alive(lock.src) or now - lock.at > IDLE_MS then
                locks[key] = nil

                if holding[lock.src] == key then holding[lock.src] = nil end

                changed = true
            end
        end

        if changed then broadcastLocks() end
    end
end)
