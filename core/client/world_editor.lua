gg = gg or {}
gg.print = gg.print or { error = print, warn = print, log = print }

GG_PAUSE_GUARD = GG_PAUSE_GUARD or { holders = 0 }
GG_PAUSE_GUARD.acquire = GG_PAUSE_GUARD.acquire or function() end
GG_PAUSE_GUARD.release = GG_PAUSE_GUARD.release or function() end

GG_EDITOR_BUCKET = GG_EDITOR_BUCKET or { active = false }
GG_EDITOR_BUCKET.enter = GG_EDITOR_BUCKET.enter or function() return false end
GG_EDITOR_BUCKET.leave = GG_EDITOR_BUCKET.leave or function() end

--------------------------------------------------
-- MARK: The World Editor
--------------------------------------------------

-- Sag, 2026-12-11: an in-game editor for a job's points, for the developers who place them. One job at a time ("we
-- want them to be able to edit the certain job they're on, and then it's like really clean formatting"), opened from
-- the job's own location setup in /ggsettings (its World Editor line, or a list's Open in Editor) or a script's own
-- button. Never a command (Sag 12-12: "we'll never have like GG editor ... it's always going to be just something that's
-- packed into the locations ... a specific one just to enter the editor and view at all job locations").
-- "the goal is really optimal commands ... almost feeling like you are inside the engine editing ... as optimal as
-- possible for adding new locations, editing existing, deleting, backups".
--
-- The page is an engine's: the job's tree down the left like Roblox Studio's Explorer (its lists; a list of rows grouped
-- by its enum, Boosting: mission > place > spot and points; a long list grouped by GTA's own regions and areas, Go
-- Postal's doors: Vinewood > Mirror Park > #12), the picked point's properties down the right, the tools along the top.
-- A click on a branch lights its points up in game in its colour and frames them; a click on a point picks it; Tab and
-- Shift+Tab step through the branch's points with the camera gliding to each.
--
-- The camera and tools are Roblox Studio's ("like they're in Roblox Studio, like the exact controls that Roblox Studio
-- uses"): right mouse held looks (orbits what F framed), middle mouse pans, the wheel zooms to the cursor (right mouse
-- + wheel, or the page's - and + keys: camera speed), WASD fly, Q down, E up, Shift slower, F frames the selection. 1
-- Select (click a pin, drag it over the ground), 2 Move (axis arrows), 3 Add (click to place, drag to face), 4 Rotate
-- (the ring) (Sag 12-12: "I think it should be 1, 2, and 3. We'll swap between them, and 4"; Ctrl with them works too),
-- Ctrl+D duplicate, Ctrl+R turn 90°, Delete, Ctrl+Z / Ctrl+Y. The arrows and ring are gg_lib's three.js gizmo
-- (TransformControls, as TOOL_GIZMO), drawn by the page over the game. Every session's first change keeps a backup of
-- the lists it changes (server), restorable from the page.
--
-- Points are the GG pin drawn on the screen (S467, S535: a solid pin with its face, the same size at any distance; never
-- DrawMarker, S396), in their group's colour (S603: GTA's areas). The thing a list's point stands for is shown as itself
-- (S419, S611): the list's scene (`preview`: Go Postal's drop box on the floor; a prop, a vehicle, or a ped with an
-- animation and a held prop beside it), else its model, else a stand-in ped. It sits on the cursor while adding and on
-- the picked point, outlined green where it may go and red where another point is too close (never an outline on a
-- ped: it crashes FiveM). Nothing here makes a sound
-- (S248, S432).

local CONTROL = {
    forward = 32, back = 33, left = 34, right = 35, down = 44, up = 38, upAlt = 51, slow = 21, ctrl = 36,
    click = 24, clickCursor = 237, look = 25, lookCursor = 238, pan = 348,
    wheelUp = 241, wheelDown = 242, wheelUpAlt = 15, wheelDownAlt = 14,
    lookX = 1, lookY = 2, cursorX = 239, cursorY = 240, leave = 200,
}

local SPEEDS      = { 2.0, 5.0, 10.0, 20.0, 40.0, 80.0 }   -- metres a second (right mouse + wheel)
local SPEED_START = 3
local SLOW        = 0.25    -- Shift
local EASE        = 10.0    -- how fast flying comes up to speed and stops
local LOOK        = 10.0
local PAN         = 0.9     -- of the distance to what is under the cursor, per unit of mouse
local ZOOM        = 0.2     -- of the distance to what is under the cursor, a notch
local FOV         = 60.0
local PITCH_LIMIT = 88.0
local RAY_LENGTH  = 800.0
local RAY_FLAGS   = 1 + 16                                 -- the map and objects
local NEAR_RANGE  = 450.0   -- metres round the camera pins show
local LABEL_RANGE = 160.0   -- and their numbers
local LABEL_MAX   = 90
local PIN_SIZE    = 0.032   -- of the screen's height
local PICK        = 0.7     -- of a pin's height, from the cursor to its middle, picks it
local DRAG_START  = 0.15    -- metres the cursor moves on the ground before a held click is a drag
local FACE_START  = 0.6     -- metres a held Add click is dragged before it sets the heading
local PED_ROOT    = 1.0     -- a stand spot is a ped's root, a metre over the ground (every job's convention)
local GAP         = 0.75    -- metres two points of lists with no min_gap may come to each other
local KEEP_MS     = 60000
local HISTORY_MAX = 100
local GHOST_ALPHA = 205
local NOTICE_MS   = 4500
local TWEEN_MS    = 380
local PROP_RANGE  = 70.0    -- metres round the camera a clicked list's own props stand
local PROP_MAX    = 48
local PROP_MS     = 200     -- between looks at which of them should stand
local MANY        = 12      -- a list with this many points or more is grouped by region and area

local TXD   = "gg_world_editor"
local FACES = { "fill", "dot", "house", "store", "car", "person", "box" }
local GHOST_PED = "a_m_m_business_01"

local RED   = { 229, 72, 77 }
local GREEN = { 64, 192, 87 }
local SLATE = { 92, 99, 112 }

-- One colour per group, so a job's missions, places and lists tell apart in game; GTA's regions keep the place
-- library map's colours.
local PALETTE = {
    "#4fc3ff", "#ffb547", "#b78cff", "#ff5d73", "#a3e635", "#3dd6c6",
    "#f97f51", "#ffd84d", "#f472b6", "#60a5fa", "#34d399", "#c4b5fd",
}

local REGION_COLOURS = {
    downtown = "#ff5d73", vinewood = "#ffb547", west = "#4fc3ff", south = "#b78cff", port = "#8f9bad",
    hills = "#a3e635", east = "#f97f51", senora = "#ffd84d", north = "#3dd6c6",
}

local S = nil   -- the open editor
local texturesMade = false
local asking = nil   -- the confirm card the editor is waiting on: { token, promise }
local loadBackups    -- (below)

local function now() return GetGameTimer() end

local function finite(value, fallback)
    value = tonumber(value)

    if not value or value ~= value or value == math.huge or value == -math.huge then return fallback end

    return value
end

local function clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end

    return value
end

local function copyPoint(point)
    return { x = point.x, y = point.y, z = point.z, heading = point.heading or 0.0, area = point.area, region = point.region, model = point.model, note = point.note, radius = point.radius }
end

local function copyPoints(list)
    local out = {}

    for index, point in ipairs(list or {}) do out[index] = copyPoint(point) end

    return out
end

local function rgbOf(hex)
    if type(hex) ~= "string" then return nil end

    -- theme.primary_color is "rgb(198, 148, 255)"; a script's own may be "#c694ff" or "198 148 255".
    local r, g, b = hex:match("(%d+)%s*[, ]%s*(%d+)%s*[, ]%s*(%d+)")

    if r then return { math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b)) } end

    r, g, b = hex:match("^%s*#?(%x%x)(%x%x)(%x%x)")

    if not r then return nil end

    return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) }
end

local REGION_RGB = {}

for id, hex in pairs(REGION_COLOURS) do REGION_RGB[id] = rgbOf(hex) end

local function lockKeyOf(group)
    return group.resource .. "|" .. group.path
end

--------------------------------------------------
-- MARK: The page
--------------------------------------------------

local function dirty()
    if S then S.dirty = true end
end

local function treeDirty()
    if S then
        S.treeDirty = true
        S.dirty = true
    end
end

local function notice(code, words)
    if not S then return end

    S.noticeId = (S.noticeId or 0) + 1
    S.notice = { code = code, words = words, id = S.noticeId, at = now() }

    dirty()
end

local function groupOf(key)
    return S and key and S.byKey[key] or nil
end

local function selectedPoint()
    local group = S.sel and groupOf(S.sel.key)

    return group and group.points[S.sel.index] or nil, group
end

local function editable(group)
    return group ~= nil and S.canEdit and S.held == group.path
end

local function nameOf(group)
    return group.row_label and (group.row_label .. " · " .. group.label) or group.label
end

-- The page's tree: every group with its points' areas (the page builds the branches from these).
local function treeState()
    local out = {}

    for _, group in ipairs(S.groups) do
        local points = {}

        for index, point in ipairs(group.points) do
            points[index] = { a = point.area, r = point.region, n = point.note, b = S.conflicts[group.key] and S.conflicts[group.key][index] or nil }
        end

        local lock = S.locks[lockKeyOf(group)]

        out[#out + 1] = {
            key          = group.key,
            path         = group.path,
            section      = group.section,
            list         = group.list,
            label        = group.label,
            row          = group.row,
            row_label    = group.row_label,
            branch       = group.branch,
            branch_label = group.branch_label,
            column       = group.column,
            single       = group.single == true,
            face         = group.face,
            tone         = group.toneHex,
            by_region    = group.byRegion == true,
            hidden       = S.hidden[group.key] == true,
            locked       = (lock and lock.src ~= S.me) and lock.name or nil,
            held         = S.held == group.path,
            conflicts    = S.conflictCount[group.key] or 0,
            nest         = group.nest,
            point_label  = group.point_label,
            of           = group.of,
            short        = group.short,
            points       = points,
        }
    end

    return out
end

local findState   -- (MARK: Areas)

local function panelState()
    local point, group = selectedPoint()
    local leaf = groupOf(S.leaf)
    local data = {
        OPEN     = true,
        JOB      = S.script,
        EDITABLE = S.canEdit,
        TAB      = S.tab,
        FOCUS    = S.focus and S.focus.node or nil,
        TOOL     = S.tool,
        LEAF     = leaf and { key = leaf.key, label = nameOf(leaf), held = editable(leaf), single = leaf.single == true, count = #leaf.points } or nil,
        SELECTED = point and {
            key = group.key, index = S.sel.index, x = point.x, y = point.y, z = point.z, heading = point.heading,
            area = point.area, region = point.region, single = group.single == true, heading_on = group.heading,
            held = editable(group), label = nameOf(group), count = #group.points, face = group.face,
            model = group.model, tone = group.byRegion and REGION_COLOURS[point.region or ""] or group.toneHex,
            models = type(group.models) == "table" and #group.models > 0 and group.models or nil,
            point_model = type(group.models) == "table" and (point.model or group.model_default) or nil,
            model_label = group.model_label,
            conflict = S.conflicts[group.key] and S.conflicts[group.key][S.sel.index] == true or false,
            conflict_with = S.conflictWith and S.conflictWith[group.key] and S.conflictWith[group.key][S.sel.index] or nil,
            finds = findState(group, point),
            removable = not group.single or group.nullable == true,
        } or nil,
        SNAP     = S.snap,
        TRAFFIC  = S.traffic,
        SPEED    = S.speed,
        SPEEDS   = #SPEEDS,
        SAVING   = S.saving or #S.queue > 0,
        CHANGES  = S.changes,
        CAN_UNDO = #S.history > 0,
        CAN_REDO = #S.future > 0,
        BACKUPS  = S.backups,
        NOTICE   = (S.notice and now() - S.notice.at < NOTICE_MS) and S.notice or nil,
        ACCENT   = S.accentHex,
    }

    if S.treeDirty then
        S.treeDirty = false
        data.TREE = treeState()
        data.REGIONS = S.regionsOut
    end

    return data
end

local function push(force)
    if not S then return end

    if not force and (not S.dirty or now() - (S.pushedAt or 0) < 90) then return end

    S.dirty = false
    S.pushedAt = now()

    local data = panelState()

    -- The words go once: the editor can open before the Studio ever has.
    if S.lang then
        data.UI_LANG = S.lang
        S.lang = nil
    end

    SendNUIMessage({ action = "world_editor", data = data })
end

local function setFocus(on)
    if S.nuiFocus == on then return end

    S.nuiFocus = on

    SetNuiFocus(on, on)
    SetNuiFocusKeepInput(on)

    if not on then
        S.over = false
        S.overGizmo = false
    end
end

--------------------------------------------------
-- MARK: Groups and colours
--------------------------------------------------

local function rebuildIndex()
    S.byKey = {}

    for _, group in ipairs(S.groups) do S.byKey[group.key] = group end
end

-- Each group's colour: a list's rows by their branch (a mission) or by row, a plain list by itself; a long list of
-- points by GTA's regions. Kept per branch, so it stays put between saves.
local function decorate()
    local tones, count = S.tones or {}, S.toneCount or 0

    for _, group in ipairs(S.groups) do
        local toneKey

        if group.row then
            toneKey = group.branch and ("b|" .. group.path .. "|" .. group.branch) or ("r|" .. group.path .. "|" .. tostring(group.row_id or group.row))
        else
            toneKey = "l|" .. group.path
        end

        if not tones[toneKey] then
            count = count + 1
            tones[toneKey] = PALETTE[(count - 1) % #PALETTE + 1]
        end

        group.toneHex = tones[toneKey]
        group.tone = rgbOf(group.toneHex)

        local areas, distinct = {}, 0

        for _, point in ipairs(group.points) do
            if point.area and not areas[point.area] then
                areas[point.area] = true
                distinct = distinct + 1
            end
        end

        group.byRegion = not group.single and #group.points >= MANY and distinct >= 2
    end

    S.tones, S.toneCount = tones, count
end

local function toneOf(group, point)
    if group.byRegion and point.region and REGION_RGB[point.region] then return REGION_RGB[point.region] end

    return group.tone or S.accent
end

local function inFocus(group, point)
    local focus = S.focus

    if not focus then return true end

    if not focus.keys[group.key] then return false end
    if focus.region and point.region ~= focus.region then return false end
    if focus.area and point.area ~= focus.area then return false end
    -- One branch of a nested list (Bus: one stop): only its own point of the list they share.
    if focus.only and focus.only.key == group.key and group.points[focus.only.index] ~= point then return false end

    return true
end

-- Points of the shown lists closer than their lists allow (min_gap, else GAP) are drawn red: "see which spots already
-- have a thing, which spots are kind of colliding" (Sag, 2026-12-11).
local CELL = 4.0

local function cellOf(x, y)
    return math.floor(x / CELL) .. ":" .. math.floor(y / CELL)
end

local function recomputeConflicts()
    local grid = {}
    local before = S.conflictCount or {}

    S.conflicts, S.conflictCount, S.conflictWith = {}, {}, {}

    for _, group in ipairs(S.groups) do
        if not S.hidden[group.key] then
            local gap = group.gap or GAP

            for index, point in ipairs(group.points) do
                local cell = cellOf(point.x, point.y)

                grid[cell] = grid[cell] or {}
                grid[cell][#grid[cell] + 1] = { group = group, index = index, point = point, gap = gap }
            end
        end
    end

    -- Sag 12-13: "there was like a warning symbol on a few of them, and I'm not sure why": each marked point keeps the
    -- nearest point it is too close to, so the page can say which and by how much.
    local function mark(item, other, metres, gap)
        local set = S.conflicts[item.group.key]

        if not set then
            set = {}
            S.conflicts[item.group.key] = set
            S.conflictWith[item.group.key] = {}
        end

        if not set[item.index] then
            set[item.index] = true
            S.conflictCount[item.group.key] = (S.conflictCount[item.group.key] or 0) + 1
        end

        local near = S.conflictWith[item.group.key][item.index]

        if not near or metres < near.m then
            S.conflictWith[item.group.key][item.index] = { label = ("%s %d"):format(nameOf(other.group), other.index), m = metres, gap = gap }
        end
    end

    for cell, items in pairs(grid) do
        local cx, cy = cell:match("^(%-?%d+):(%-?%d+)$")

        cx, cy = tonumber(cx), tonumber(cy)

        for _, a in ipairs(items) do
            for dx = -1, 1 do
                for dy = -1, 1 do
                    for _, b in ipairs(grid[(cx + dx) .. ":" .. (cy + dy)] or {}) do
                        if a ~= b then
                            local gap = math.max(a.gap, b.gap)
                            local ex, ey = a.point.x - b.point.x, a.point.y - b.point.y

                            if ex * ex + ey * ey < gap * gap and math.abs(a.point.z - b.point.z) < 2.5 then
                                local metres = math.sqrt(ex * ex + ey * ey)

                                mark(a, b, metres, gap)
                                mark(b, a, metres, gap)
                            end
                        end
                    end
                end
            end
        end
    end

    for key, value in pairs(S.conflictCount) do
        if before[key] ~= value then S.treeDirty = true end
    end

    for key in pairs(before) do
        if not S.conflictCount[key] then S.treeDirty = true end
    end
end

-- Whether a point at `point` would come too close to another shown point (not `ignore` of `group`).
local function tooClose(group, point, ignore)
    for _, other in ipairs(S.groups) do
        if not S.hidden[other.key] or other == group then
            local gap = math.max(group.gap or GAP, other.gap or GAP)

            for index, p in ipairs(other.points) do
                if not (other == group and index == ignore) then
                    local ex, ey = p.x - point.x, p.y - point.y

                    if ex * ex + ey * ey < gap * gap and math.abs(p.z - point.z) < 2.5 then return true end
                end
            end
        end
    end

    return false
end

-- A list's groups as the server has them now (after a save here or by another admin), in place of the old ones.
local function replaceGroups(resource, path, fresh)
    if not S or resource ~= S.resource then return end

    local out, at = {}, nil

    for _, group in ipairs(S.groups) do
        if group.path == path then
            at = at or (#out + 1)
        else
            out[#out + 1] = group
        end
    end

    at = at or (#out + 1)

    for offset, group in ipairs(fresh or {}) do
        table.insert(out, at + offset - 1, group)
    end

    S.groups = out
    rebuildIndex()
    decorate()

    if S.sel then
        local group = groupOf(S.sel.key)

        if not group or not group.points[S.sel.index] then S.sel, S.drag = nil, nil end
    end

    if S.leaf and not groupOf(S.leaf) then S.leaf = nil end

    if S.focus then
        for key in pairs(S.focus.keys) do
            if not groupOf(key) then S.focus.keys[key] = nil end
        end
    end

    recomputeConflicts()
    treeDirty()
end

--------------------------------------------------
-- MARK: Holding a list
--------------------------------------------------

-- Picks the list a group is in to edit: the server holds it for him (nobody else can change it meanwhile) and lets go of
-- the one he held. `after` runs once it is his.
local function hold(group, after)
    if not group then return end

    if not S.canEdit then
        notice("view_only")
        return
    end

    if S.held == group.path then
        if after then after() end
        return
    end

    local lock = S.locks[lockKeyOf(group)]

    if lock and lock.src ~= S.me then
        notice("locked", lock.name)
        return
    end

    if S.holding == group.path then return end

    S.holding = group.path

    CreateThread(function()
        local ok, code, name = GGCallback.await("gg_lib:worldeditor:lock", { resource = S and S.resource, path = group.path })

        if not S then return end

        S.holding = nil

        if not ok then
            notice(code or "locked", name)
            return
        end

        S.held = group.path

        treeDirty()

        if after then after() end
    end)
end

--------------------------------------------------
-- MARK: Saving, undo and redo
--------------------------------------------------

local function pumpSaves()
    if not S or S.saving or #S.queue == 0 then return end

    S.saving = true
    dirty()

    CreateThread(function()
        while S and #S.queue > 0 do
            local job = table.remove(S.queue, 1)
            local group = job.group

            local ok, answer, words = GGCallback.await("gg_lib:worldeditor:save", {
                resource = group.resource,
                path     = group.path,
                row      = group.row,
                row_id   = group.row_id,
                column   = group.column,
                single   = group.single,
                points   = job.points,
            })

            if not S then return end

            if ok and type(answer) == "table" then
                S.changes = (S.changes or 0) + 1

                -- The session's first change made its backup: the page lists it.
                if S.changes == 1 then loadBackups() end

                -- A newer change to the same list is still on its way: what is shown here already has it.
                local newer = false

                for _, later in ipairs(S.queue) do
                    if later.group.path == group.path then newer = true break end
                end

                if not newer then replaceGroups(group.resource, group.path, answer) end
            else
                -- Nothing after a refused change can stand on it: the list goes back to before it.
                local keep = {}

                for _, later in ipairs(S.queue) do
                    if later.group.key ~= group.key then keep[#keep + 1] = later end
                end

                S.queue = keep

                local live = groupOf(group.key)

                if live then live.points = job.before end

                local history = {}

                for _, entry in ipairs(S.history) do
                    if entry.key ~= group.key then history[#history + 1] = entry end
                end

                S.history, S.future = history, {}
                S.sel, S.drag = nil, nil

                recomputeConflicts()
                treeDirty()
                notice(answer or "save_failed", words)
            end
        end

        if S then
            S.saving = false
            dirty()
        end
    end)
end

local function send(group, points, before)
    group.points = points

    S.queue[#S.queue + 1] = { group = group, points = copyPoints(points), before = copyPoints(before) }

    recomputeConflicts()
    treeDirty()
    pumpSaves()
end

-- One change to a held list: its whole new list, kept here at once and saved in order. Ctrl+Z takes it back.
local function save(group, points, before)
    S.history[#S.history + 1] = { key = group.key, before = copyPoints(before), after = copyPoints(points) }

    if #S.history > HISTORY_MAX then table.remove(S.history, 1) end

    S.future = {}

    send(group, points, before)
end

local function step(from, to, field)
    local entry = from[#from]

    if not entry then return end

    local group = groupOf(entry.key)

    if not group then
        table.remove(from)
        return
    end

    if not editable(group) then
        hold(group)
        return
    end

    table.remove(from)
    to[#to + 1] = entry

    S.drag = nil

    send(group, copyPoints(entry[field]), copyPoints(group.points))

    if S.sel and (S.sel.key ~= group.key or not group.points[S.sel.index]) then S.sel = nil end
end

local function undo() step(S.history, S.future, "before") end
local function redo() step(S.future, S.history, "after") end

--------------------------------------------------
-- MARK: The camera (Roblox Studio's)
--------------------------------------------------

local function basis(pitch, yaw)
    pitch, yaw = math.rad(pitch or S.pitch), math.rad(yaw or S.yaw)

    local cp, sp, cy, sy = math.cos(pitch), math.sin(pitch), math.cos(yaw), math.sin(yaw)

    return -sy * cp, cy * cp, sp, cy, sy, 0.0, sy * sp, -cy * sp, cp
end

local function cursorRay()
    local fx, fy, fz, rx, ry, rz, ux, uy, uz = basis()
    local half = math.tan(math.rad(FOV / 2))
    local nx = (S.cursor.x * 2.0 - 1.0) * half * GetAspectRatio(false)
    local ny = (1.0 - S.cursor.y * 2.0) * half
    local dx, dy, dz = fx + rx * nx + ux * ny, fy + ry * nx + uy * ny, fz + rz * nx + uz * ny
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)

    return dx / length, dy / length, dz / length
end

local function distanceTo(point)
    if not point then return nil end

    local dx, dy, dz = point.x - S.pos.x, point.y - S.pos.y, point.z - S.pos.z

    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Glides the camera to a place and a look (F, a click in the tree, Tab).
local function tweenTo(pos, pitch, yaw)
    S.tween = { from = { x = S.pos.x, y = S.pos.y, z = S.pos.z, pitch = S.pitch, yaw = S.yaw },
        to = { x = pos.x, y = pos.y, z = pos.z, pitch = pitch, yaw = yaw }, at = now() }
    S.vel = { x = 0.0, y = 0.0, z = 0.0 }
end

-- F: the camera frames these points (the selection, a branch of the tree) and orbits round them after.
local function frameOn(points)
    if not points or #points == 0 then return end

    local minX, minY, minZ, maxX, maxY, maxZ = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

    for _, point in ipairs(points) do
        minX, maxX = math.min(minX, point.x), math.max(maxX, point.x)
        minY, maxY = math.min(minY, point.y), math.max(maxY, point.y)
        minZ, maxZ = math.min(minZ, point.z), math.max(maxZ, point.z)
    end

    local centre = { x = (minX + maxX) / 2, y = (minY + maxY) / 2, z = (minZ + maxZ) / 2 }
    local radius = math.max(3.5, math.sqrt((maxX - minX) ^ 2 + (maxY - minY) ^ 2 + (maxZ - minZ) ^ 2) / 2)
    local distance = clamp(radius / math.sin(math.rad(FOV / 2)) * 1.1, 7.0, 1400.0)
    local pitch = clamp(S.pitch, -70.0, -28.0)

    if radius > 150.0 then pitch = clamp(S.pitch, -88.0, -55.0) end

    local fx, fy, fz = basis(pitch, S.yaw)

    S.pivot = centre
    tweenTo({ x = centre.x - fx * distance, y = centre.y - fy * distance, z = centre.z - fz * distance }, pitch, S.yaw)
end

-- One ray a frame through the cursor, read the frame after; it passes through the ghost.
local function aimFrame()
    if S.nuiFocus then
        S.cursor = { x = GetDisabledControlNormal(0, CONTROL.cursorX), y = GetDisabledControlNormal(0, CONTROL.cursorY) }
    end

    if S.ray then
        local status, hit, position = GetShapeTestResult(S.ray)

        if status ~= 1 then
            S.ray = nil
            S.aim = (hit == 1 and position) and { x = position.x, y = position.y, z = position.z } or nil
        end
    end

    if not S.ray then
        local dx, dy, dz = cursorRay()
        local ignore = (S.ghost and S.ghost.entity) or PlayerPedId()

        S.ray = StartShapeTestRay(
            S.pos.x, S.pos.y, S.pos.z,
            S.pos.x + dx * RAY_LENGTH, S.pos.y + dy * RAY_LENGTH, S.pos.z + dz * RAY_LENGTH,
            RAY_FLAGS, ignore, 4
        )
    end
end

local function groundUnder(point)
    local ignore = (S.ghost and S.ghost.entity) or PlayerPedId()
    local ray = StartExpensiveSynchronousShapeTestLosProbe(point.x, point.y, point.z + 1.5, point.x, point.y, point.z - 6.0, 1, ignore, 4)
    local _, hit, position = GetShapeTestResult(ray)

    return hit == 1 and position and position.z or nil
end

local function pressed(control) return IsDisabledControlJustPressed(0, control) end
local function held(control) return IsDisabledControlPressed(0, control) end

local function clicked() return pressed(CONTROL.click) or pressed(CONTROL.clickCursor) end
local function clickHeld() return held(CONTROL.click) or held(CONTROL.clickCursor) end

local function wheel()
    if pressed(CONTROL.wheelUp) or pressed(CONTROL.wheelUpAlt) then return 1 end
    if pressed(CONTROL.wheelDown) or pressed(CONTROL.wheelDownAlt) then return -1 end

    return 0
end

local function cameraFrame(dt)
    local dragging = S.drag or S.gizmoDrag or S.adding
    local looking = (held(CONTROL.look) or held(CONTROL.lookCursor)) and not dragging
    local panning = held(CONTROL.pan) and not dragging and not looking

    S.looking, S.panning = looking, panning

    -- The cursor goes while the mouse turns or pans the camera, and comes back where it was.
    setFocus(not (looking or panning))

    local notch = (S.over and not looking) and 0 or wheel()
    local mx, my = GetDisabledControlNormal(0, CONTROL.lookX), GetDisabledControlNormal(0, CONTROL.lookY)

    if S.tween then
        local t = clamp((now() - S.tween.at) / TWEEN_MS, 0.0, 1.0)
        local e = 1.0 - (1.0 - t) ^ 3
        local from, to = S.tween.from, S.tween.to
        local turn = ((to.yaw - from.yaw + 540.0) % 360.0) - 180.0

        S.pos = { x = from.x + (to.x - from.x) * e, y = from.y + (to.y - from.y) * e, z = from.z + (to.z - from.z) * e }
        S.pitch = from.pitch + (to.pitch - from.pitch) * e
        S.yaw = (from.yaw + turn * e) % 360.0

        if t >= 1.0 or looking or panning or notch ~= 0 then S.tween = nil end
    end

    if looking then
        -- Right mouse held: looks round in place, or orbits what F framed (Roblox Studio's classic camera).
        if not S.lookStarted then
            S.lookStarted = true
            S.orbit = S.pivot and distanceTo(S.pivot) or nil
        end

        S.yaw = (S.yaw - mx * LOOK) % 360
        S.pitch = clamp(S.pitch - my * LOOK, -PITCH_LIMIT, PITCH_LIMIT)

        if S.pivot and S.orbit then
            local fx, fy, fz = basis()

            S.pos = { x = S.pivot.x - fx * S.orbit, y = S.pivot.y - fy * S.orbit, z = S.pivot.z - fz * S.orbit }
        end

        -- Right mouse + wheel: the camera's speed.
        if notch ~= 0 then
            S.speed = clamp(S.speed + notch, 1, #SPEEDS)
            dirty()
        end
    else
        S.lookStarted = false
    end

    if panning then
        -- Middle mouse held: the view slides with the mouse, by the distance to what was under the cursor.
        if not S.panStarted then
            S.panStarted = true
            S.panDistance = clamp(distanceTo(S.pivot) or distanceTo(S.aim) or 30.0, 2.0, 1500.0)
        end

        local _, _, _, rx, ry, rz, ux, uy, uz = basis()
        local amount = S.panDistance * PAN * (held(CONTROL.slow) and SLOW or 1.0)
        local dx, dy, dz = (-rx * mx + ux * my) * amount, (-ry * mx + uy * my) * amount, (-rz * mx + uz * my) * amount

        S.pos = { x = S.pos.x + dx, y = S.pos.y + dy, z = S.pos.z + dz }

        if S.pivot then S.pivot = { x = S.pivot.x + dx, y = S.pivot.y + dy, z = S.pivot.z + dz } end
    else
        S.panStarted = false
    end

    if not looking and notch ~= 0 then
        -- The wheel: zooms toward what is under the cursor, never through it; with something framed, toward it.
        local slow = held(CONTROL.slow) and SLOW or 1.0

        if S.pivot then
            local distance = distanceTo(S.pivot) or 20.0
            local fx, fy, fz = basis()
            local move = clamp(distance * ZOOM, 0.3, 120.0) * slow * notch

            if notch > 0 then move = math.min(move, distance - 1.5) end

            if move > 0 or notch < 0 then
                S.pos = { x = S.pos.x + fx * move, y = S.pos.y + fy * move, z = S.pos.z + fz * move }
            end
        else
            local dx, dy, dz = cursorRay()
            local distance = distanceTo(S.aim) or 60.0
            local move = clamp(distance * ZOOM, 0.3, 120.0) * slow * notch

            if notch > 0 then move = math.min(move, math.max(0.0, distance - 1.5)) end

            S.pos = { x = S.pos.x + dx * move, y = S.pos.y + dy * move, z = S.pos.z + dz * move }
        end
    end

    -- WASD fly the way the camera looks, Q down, E up, Shift slower; Ctrl is for the tools' keys.
    local vx, vy, vz = 0.0, 0.0, 0.0

    if not S.typing and not held(CONTROL.ctrl) then
        local fx, fy, fz, rx, ry = basis()
        local ahead = (held(CONTROL.forward) and 1 or 0) - (held(CONTROL.back) and 1 or 0)
        local side = (held(CONTROL.right) and 1 or 0) - (held(CONTROL.left) and 1 or 0)
        local lift = ((held(CONTROL.up) or held(CONTROL.upAlt)) and 1 or 0) - (held(CONTROL.down) and 1 or 0)

        if ahead ~= 0 or side ~= 0 or lift ~= 0 then
            local speed = SPEEDS[S.speed] * (held(CONTROL.slow) and SLOW or 1.0)

            vx, vy, vz = (fx * ahead + rx * side) * speed, (fy * ahead + ry * side) * speed, (fz * ahead + lift) * speed

            -- Flying lets go of what F framed: the right mouse looks round in place again.
            S.pivot, S.tween = nil, nil
        end
    end

    local ease = 1.0 - math.exp(-dt * EASE)

    S.vel = {
        x = S.vel.x + (vx - S.vel.x) * ease,
        y = S.vel.y + (vy - S.vel.y) * ease,
        z = S.vel.z + (vz - S.vel.z) * ease,
    }

    if math.abs(S.vel.x) + math.abs(S.vel.y) + math.abs(S.vel.z) > 0.01 then
        S.pos = { x = S.pos.x + S.vel.x * dt, y = S.pos.y + S.vel.y * dt, z = S.pos.z + S.vel.z * dt }
    end

    S.pos.z = clamp(S.pos.z, -200.0, 2700.0)

    SetCamCoord(S.cam, S.pos.x, S.pos.y, S.pos.z)
    SetCamRot(S.cam, S.pitch, 0.0, S.yaw, 2)
    SetFocusPosAndVel(S.pos.x, S.pos.y, S.pos.z, 0.0, 0.0, 0.0)
end

--------------------------------------------------
-- MARK: The ghost (the thing itself)
--------------------------------------------------

local kinds = {}

-- What a model stands for: a ped's stand spot (no model, or a ped), a vehicle, or a prop.
local function kindOfModel(model)
    if not model then return "ped" end

    if kinds[model] then return kinds[model] end

    local hash = GetHashKey(model)
    local kind = "ped"

    if IsModelAVehicle(hash) then
        kind = "vehicle"
    elseif not IsModelAPed(hash) and IsModelValid(hash) then
        kind = "object"
    end

    kinds[model] = kind

    return kind
end

-- What a list's points stand for.
local function kindOf(group)
    return kindOfModel(type(group.looks) == "table" and group.looks.models[1] or group.model)
end

-- Whether a list keeps its points a metre over the ground (a ped's root): peds' stand spots, and any list that says so
-- (looks.root: Gruppe 6's trolleys and crates, kept that way by the job).
local function rootedOf(group)
    local looks = group.looks

    if type(looks) == "table" and looks.root ~= nil then return looks.root end

    -- A thing kept at its own height (the taxi's keys on the counter) is where the point is, not a metre under it.
    if type(group.preview) == "table" and group.preview.model and group.preview.ground == false then return false end

    return kindOf(group) == "ped"
end

-- How far over the ground a list keeps a point put on it.
local function liftOf(group)
    if group.ground then return 0.0 end
    if rootedOf(group) then return PED_ROOT end

    return type(group.looks) == "table" and group.looks.lift or 0.0
end

-- The scene at a list's point: its `preview`, else what its `shows` says (core/server/world_editor.lua, MARK: What stands
-- at a point), else its vehicle or ped. Several models (a contract's cars, the people who ride) take turns along the
-- list, the same one at the same point every time. nil: nothing of its own (a plain prop list has its own way below).
local function sceneAt(group, index)
    if type(group.preview) == "table" then return group.preview end

    local looks = type(group.looks) == "table" and group.looks or nil
    local models = looks and looks.models or (group.model and type(group.models) ~= "table" and { group.model }) or {}

    if #models == 0 then return nil end

    local turn = (group.row or 0) + (group.seed or 0) * 3 + index - 1
    local model = models[turn % #models + 1]

    if not looks and kindOfModel(model) == "object" then return nil end

    group.scenes = group.scenes or {}

    local scenarios = looks and looks.scenarios or {}
    local scenario = scenarios[turn % math.max(1, #scenarios) + 1]
    local key = model .. "|" .. (scenario or "")

    if not group.scenes[key] then
        local scene = { ground = true, with = looks and looks.with or nil }

        if IsModelAPed(GetHashKey(model)) then
            scene.ped = { model = model, scenario = scenario }
        else
            scene.model = model
            scene.fallback = looks and looks.fallback or nil
            scene.heading = looks and looks.heading or nil
        end

        group.scenes[key] = scene
    end

    return group.scenes[key]
end

-- A point_model list (core/server/world_editor.lua, MARK: Lists inside rows; Sag 12-19 on Garbage's stops: "prop
-- type"): each point is its own model, a bag, a bin or a dumpster. A new point takes the picked point's model in that
-- list, else the one last picked there, else the list's own default.
local function pointModel(group, point)
    if not group or type(group.models) ~= "table" then return nil end

    if point and point.model then return point.model end

    local picked = S and S.sel and S.sel.key == group.key and group.points[S.sel.index]

    if picked and picked.model then return picked.model end

    return (S and S.lastModel and S.lastModel[group.key]) or group.model_default
end

local function allowedModel(group, model)
    for _, option in ipairs(type(group.models) == "table" and group.models or {}) do
        if option.value == model then return true end
    end

    return false
end

local function loadModel(hash)
    if not IsModelValid(hash) then return false end

    RequestModel(hash)

    local timeout = now() + 5000

    while not HasModelLoaded(hash) do
        if now() > timeout then return false end

        Wait(50)
    end

    return true
end

local function removeEntity(entity, outlined)
    if not entity or not DoesEntityExist(entity) then return end

    if outlined then SetEntityDrawOutline(entity, false) end

    SetEntityAsMissionEntity(entity, true, true)
    DeleteEntity(entity)
end

local function destroyGhost()
    local ghost = S and S.ghost

    if ghost then
        for _, part in ipairs(ghost.parts or {}) do removeEntity(part, false) end

        removeEntity(ghost.held, false)
        removeEntity(ghost.ped, false)
        removeEntity(ghost.entity, ghost.kind ~= "ped" and ghost.thingKind ~= "ped")
    end

    if S then S.ghost = nil end
end

local function makeGhostly(entity)
    SetEntityAlpha(entity, GHOST_ALPHA, false)
    SetEntityCollision(entity, false, false)
    FreezeEntityPosition(entity, true)
    SetEntityInvincible(entity, true)
    SetEntityVisible(entity, false, false)
end

-- A list's scene (its `preview`, core/server/world_editor.lua sceneOf): the thing at the point and a ped beside it.
local function sceneKey(scene)
    local ped = scene.ped

    return table.concat({
        "scene", scene.model or "", ped and ped.model or "", ped and ped.anim and (ped.anim.dict .. "/" .. ped.anim.clip) or "",
        ped and ped.scenario or "", ped and ped.hold and ped.hold.model or "", scene.with and #scene.with or 0,
    }, "|")
end

-- What lies on a scene's thing (looks.with: the bags on a trolley), each fixed where the job fixes it.
local function attachParts(entity, scene, alpha)
    local out = {}
    local at = GetEntityCoords(entity)

    for _, part in ipairs(scene.with or {}) do
        local hash = GetHashKey(part.model)

        if HasModelLoaded(hash) then
            local prop = CreateObject(hash, at.x, at.y, at.z, false, false, false)

            if prop and prop ~= 0 and DoesEntityExist(prop) then
                local offset = part.offset or {}

                if alpha then SetEntityAlpha(prop, alpha, false) end

                SetEntityCollision(prop, false, false)
                AttachEntityToEntity(prop, entity, GetEntityBoneIndexByName(entity, "chassis"),
                    offset.x or 0.0, offset.y or 0.0, offset.z or 0.0, 0.0, 0.0, part.heading or 0.0, false, false, false, false, 2, true)
                out[#out + 1] = prop
            end
        end
    end

    return out
end

-- The thing a ped of a scene holds, in its hand.
local function attachHeld(entity, hold, alpha)
    local prop = CreateObject(GetHashKey(hold.model), GetEntityCoords(entity), false, false, false)

    if not prop or prop == 0 or not DoesEntityExist(prop) then return nil end

    local offset, rotation = hold.offset or {}, hold.rotation or {}

    if alpha then SetEntityAlpha(prop, alpha, false) end

    SetEntityCollision(prop, false, false)
    AttachEntityToEntity(prop, entity, GetPedBoneIndex(entity, hold.bone or 28422),
        offset.x or 0.0, offset.y or 0.0, offset.z or 0.0, rotation.x or 0.0, rotation.y or 0.0, rotation.z or 0.0,
        true, true, false, false, 2, true)

    return prop
end

-- Scenes whose models could not load: not tried again every frame (the points are drawn without them).
local failedScenes = {}

local function sceneGhostFor(scene)
    local key = sceneKey(scene)

    if S.ghost and S.ghost.model == key then return S.ghost end

    if S.ghostLoading == key or failedScenes[key] then return nil end

    destroyGhost()

    S.ghostLoading = key

    CreateThread(function()
        local ped = scene.ped
        local models = {}

        -- The thing at the point, else its stock fallback when this server does not stream it.
        local main = scene.model

        if main and not loadModel(GetHashKey(main)) then
            main = scene.fallback and loadModel(GetHashKey(scene.fallback)) and scene.fallback or false
        end

        if main then models[#models + 1] = main end
        if ped then models[#models + 1] = ped.model end
        if ped and ped.hold then models[#models + 1] = ped.hold.model end
        for _, part in ipairs(scene.with or {}) do
            -- What lies on it is an extra: without its model the thing itself still shows.
            if IsModelValid(GetHashKey(part.model)) then models[#models + 1] = part.model end
        end

        local loaded = main ~= false

        for _, model in ipairs(models) do
            if loaded and not loadModel(GetHashKey(model)) then loaded = false end
        end

        if not loaded then
            failedScenes[key] = true
            if S and S.ghostLoading == key then S.ghostLoading = nil end
            return
        end

        if ped and ped.anim then
            RequestAnimDict(ped.anim.dict)

            local timeout = now() + 5000

            while not HasAnimDictLoaded(ped.anim.dict) and now() < timeout do Wait(50) end
        end

        local function letGo()
            for _, model in ipairs(models) do SetModelAsNoLongerNeeded(GetHashKey(model)) end
        end

        if not S or S.ghostLoading ~= key then
            letGo()
            return
        end

        local at = S.pos
        local ghost = { model = key, kind = "scene", scene = scene, lift = 0.0 }

        if main then
            local hash = GetHashKey(main)
            local entity

            if IsModelAVehicle(hash) then
                ghost.thingKind = "vehicle"
                entity = CreateVehicle(hash, at.x, at.y, at.z - 50.0, 0.0, false, false)
            elseif IsModelAPed(hash) then
                ghost.thingKind = "ped"
                entity = CreatePed(4, hash, at.x, at.y, at.z - 50.0, 0.0, false, false)
            else
                ghost.thingKind = "object"
                entity = CreateObject(hash, at.x, at.y, at.z - 50.0, false, false, false)
            end

            if entity and entity ~= 0 and DoesEntityExist(entity) then
                makeGhostly(entity)

                local minimum = GetModelDimensions(hash)

                ghost.entity = entity
                ghost.lift = (ghost.thingKind ~= "ped" and minimum) and math.abs(minimum.z) or 0.0
                ghost.parts = attachParts(entity, scene, GHOST_ALPHA)
            end
        end

        if ped then
            local entity = CreatePed(4, GetHashKey(ped.model), at.x, at.y, at.z - 50.0, 0.0, false, false)

            if entity and entity ~= 0 and DoesEntityExist(entity) then
                makeGhostly(entity)
                SetBlockingOfNonTemporaryEvents(entity, true)
                SetPedCanRagdoll(entity, false)
                ghost.ped = entity

                if ped.hold then ghost.held = attachHeld(entity, ped.hold, GHOST_ALPHA) end
            end
        end

        letGo()

        if not ghost.entity and not ghost.ped then
            failedScenes[key] = true
            S.ghostLoading = nil
            return
        end

        S.ghost = ghost
        S.ghostLoading = nil
    end)

    return nil
end

local function ghostFor(group, point)
    -- The picked or dragged point's own look, else the one a new point here would have.
    local picked = S.tool ~= "add" and ((S.drag and S.drag.key == group.key and S.drag.index) or (S.sel and S.sel.key == group.key and S.sel.index)) or nil
    local scene = sceneAt(group, picked or #group.points + 1)

    if scene then return sceneGhostFor(scene) end

    -- An area alone (an ATM's reach): its ring is what shows, no stand-in.
    if type(group.looks) == "table" then
        destroyGhost()

        return nil
    end

    local own = pointModel(group, point)
    local kind = own and kindOfModel(own) or kindOf(group)
    local model = own or group.model or GHOST_PED

    if kind == "ped" and not IsModelAPed(GetHashKey(model)) then model = GHOST_PED end

    if S.ghost and S.ghost.model == model then return S.ghost end

    if S.ghostLoading == model then return nil end

    destroyGhost()

    S.ghostLoading = model

    CreateThread(function()
        local hash = GetHashKey(model)

        if not loadModel(hash) then
            if S then S.ghostLoading = nil end
            return
        end

        if not S or S.ghostLoading ~= model then
            SetModelAsNoLongerNeeded(hash)
            return
        end

        local at = S.pos
        local entity

        if kind == "vehicle" then
            entity = CreateVehicle(hash, at.x, at.y, at.z - 50.0, 0.0, false, false)
        elseif kind == "object" then
            entity = CreateObject(hash, at.x, at.y, at.z - 50.0, false, false, false)
        else
            entity = CreatePed(4, hash, at.x, at.y, at.z - 50.0, 0.0, false, false)
        end

        SetModelAsNoLongerNeeded(hash)

        if not entity or entity == 0 or not DoesEntityExist(entity) then
            S.ghostLoading = nil
            return
        end

        SetEntityAlpha(entity, GHOST_ALPHA, false)
        SetEntityCollision(entity, false, false)
        FreezeEntityPosition(entity, true)
        SetEntityInvincible(entity, true)
        SetEntityVisible(entity, false, false)

        if kind == "ped" then
            SetBlockingOfNonTemporaryEvents(entity, true)
            SetPedCanRagdoll(entity, false)
        elseif kind == "vehicle" then
            SetVehicleDoorsLocked(entity, 4)
        end

        local minimum = GetModelDimensions(hash)

        S.ghost = { entity = entity, model = model, kind = kind, lift = (kind ~= "ped" and minimum) and math.abs(minimum.z) or 0.0 }
        S.ghostLoading = nil
    end)

    return nil
end

--------------------------------------------------
-- MARK: The props themselves
--------------------------------------------------

-- Sag 12-23 on Garbage's stops: "there's no props spawned in ... you should see the props spawned in ... all of them are
-- floating ... by default, they'll just sit on ground properly". The clicked (or picked) list's points near the camera
-- stand there as their own models, on the ground where the list keeps its points there (group.ground, the list's
-- on_ground), else at the height saved. Local, without collision, gone with the editor.

local function placeKey(point)
    return ("%.2f|%.2f|%.2f"):format(point.x, point.y, point.z)
end

-- Where a point stands: the ground under it once that is known, else its own height. Kept per place, so a save (the
-- points come back as new tables) does not lose it.
local function footOf(group, point)
    if not group.ground then return point.z end

    if point.foot == nil then point.foot = S.feet[placeKey(point)] or false end

    return point.foot or point.z
end

local function groundFoot(group, point)
    if not group.ground or point.foot then return end

    local key = placeKey(point)

    if S.feet[key] then
        point.foot = S.feet[key]
        return
    end

    RequestCollisionAtCoord(point.x + 0.0, point.y + 0.0, point.z + 0.0)

    local found, z = GetGroundZFor_3dCoord(point.x + 0.0, point.y + 0.0, point.z + 1.0, false)

    if found and math.abs(z - point.z) < 6.0 then
        S.feet[key] = z
        point.foot = z
    end
end

local function dropProp(key)
    local prop = S.props[key]

    if not prop then return end

    for _, other in ipairs(prop.others or {}) do removeEntity(other, false) end

    removeEntity(prop.entity, false)
    S.props[key] = nil
end

local function dropProps()
    if not S or not S.props then return end

    for key in pairs(S.props) do dropProp(key) end
end

-- A spot `offset` from a point, in the point's facing: x to its right, y ahead of it.
local function offsetFrom(point, heading, offset)
    local ox, oy = offset and offset.x or 0.0, offset and offset.y or 0.0
    local rad = math.rad(heading)
    local c, s = math.cos(rad), math.sin(rad)

    return point.x + ox * c - oy * s, point.y + ox * s + oy * c
end

-- One prop on its point. False while its model is still coming.
local function standProp(key, group, point, model, mark)
    local hash = GetHashKey(model)

    if not HasModelLoaded(hash) then
        RequestModel(hash)

        return false
    end

    local entity = CreateObjectNoOffset(hash, point.x + 0.0, point.y + 0.0, point.z + 0.5, false, false, false)

    SetModelAsNoLongerNeeded(hash)

    if not entity or entity == 0 or not DoesEntityExist(entity) then return false end

    SetEntityHeading(entity, (point.heading or 0.0) + 0.0)

    local low, high = GetModelDimensions(hash)

    if not (group.ground and PlaceObjectOnGroundProperly(entity)) then
        SetEntityCoordsNoOffset(entity, point.x + 0.0, point.y + 0.0, footOf(group, point) - low.z, false, false, false)
    end

    FreezeEntityPosition(entity, true)
    SetEntityCollision(entity, false, false)
    SetEntityInvincible(entity, true)

    S.props[key] = { entity = entity, mark = mark, low = low, high = high, height = high.z - low.z, sure = not group.ground or point.foot ~= false }

    return true
end

-- A car on its wheels at a spot, the way the job's own spawn settles. Its box says nothing of that: it can reach
-- lower than the wheels, so a car stood on its box floats (Sag 12-24: "All the vehicles are floating"). Its collision is on only for
-- the call. False, and the car where it was put, when the game finds no ground there.
local function settle(entity, x, y, z)
    SetEntityCoordsNoOffset(entity, x, y, z, false, false, false)
    FreezeEntityPosition(entity, false)
    SetEntityCollision(entity, true, true)

    local stood = SetVehicleOnGroundProperly(entity, 5.0)
    local rest = GetEntityCoords(entity).z

    SetEntityCollision(entity, false, false)
    FreezeEntityPosition(entity, true)

    -- Onto a roof or through the floor is no parking spot.
    if not stood or math.abs(rest - z) > 1.0 then
        SetEntityCoordsNoOffset(entity, x, y, z, false, false, false)

        return false
    end

    return true
end

-- The ground at a scene's spot (within a metre of the floor it is kept on), or nil while it is not known.
local function sceneGround(x, y, floor)
    local found, ground = GetGroundZFor_3dCoord(x + 0.0, y + 0.0, floor + 0.6, false)

    return found and math.abs(ground - floor) < 1.0 and ground or nil
end

-- 12-24 (Sag: "if I click on La Puerta, everything inside of it will spawn in"): one point's whole scene stands there, solid
-- to the eye and with no collision: the broken-down car, the customer beside it, the trolley with its bags. False while
-- its models are still coming.
local function standScene(key, group, point, scene, mark)
    local main, ped = scene.model, scene.ped

    if main and not IsModelValid(GetHashKey(main)) then main = scene.fallback end
    if main and not IsModelValid(GetHashKey(main)) then main = nil end
    if ped and not IsModelValid(GetHashKey(ped.model)) then ped = nil end

    if not main and not ped then return false end

    local models = { main or nil }

    if ped then models[#models + 1] = ped.model end
    if ped and ped.hold then models[#models + 1] = ped.hold.model end
    for _, part in ipairs(scene.with or {}) do models[#models + 1] = part.model end

    local ready = true

    for _, model in ipairs(models) do
        local hash = GetHashKey(model)

        if IsModelValid(hash) and not HasModelLoaded(hash) then
            RequestModel(hash)
            ready = false
        end
    end

    if ped and ped.anim and not HasAnimDictLoaded(ped.anim.dict) then
        RequestAnimDict(ped.anim.dict)
        ready = false
    end

    if not ready then return false end

    local heading = point.heading or 0.0
    local floor = point.z - liftOf(group)
    local prop = { mark = mark, others = {}, scene = true, sure = true }

    if main then
        local hash = GetHashKey(main)
        local x, y = offsetFrom(point, heading, scene.offset)
        local ground = scene.ground ~= false and sceneGround(x, y, floor) or nil
        local low, high = GetModelDimensions(hash)
        local vehicle = IsModelAVehicle(hash)
        local isPed = IsModelAPed(hash)
        local z = (ground or floor) + (isPed and PED_ROOT or -low.z) + (scene.offset and scene.offset.z or 0.0)
        local entity

        if vehicle then
            entity = CreateVehicle(hash, x, y, z, heading + 0.0, false, false)
        elseif isPed then
            entity = CreatePed(4, hash, x, y, z, heading + 0.0, false, false)
        else
            entity = CreateObjectNoOffset(hash, x, y, z, false, false, false)
        end

        if not entity or entity == 0 or not DoesEntityExist(entity) then return false end

        SetEntityCoordsNoOffset(entity, x, y, z, false, false, false)
        SetEntityHeading(entity, (heading + (scene.heading or 0.0)) % 360.0)

        if vehicle then
            SetVehicleDoorsLocked(entity, 4)
            if ground then settle(entity, x, y, z) end
        elseif isPed then
            SetBlockingOfNonTemporaryEvents(entity, true)
        elseif ground and not (scene.offset and (scene.offset.z or 0.0) ~= 0.0) then
            PlaceObjectOnGroundProperly(entity)
        end

        FreezeEntityPosition(entity, true)
        SetEntityCollision(entity, false, false)
        SetEntityInvincible(entity, true)

        prop.entity, prop.low, prop.high, prop.sure = entity, low, high, scene.ground == false or ground ~= nil
        prop.top = GetEntityCoords(entity).z + high.z
        prop.others = attachParts(entity, scene)

        for _, part in ipairs(scene.with or {}) do
            local _, tall = GetModelDimensions(GetHashKey(part.model))

            if tall then prop.top = math.max(prop.top, GetEntityCoords(entity).z + (part.offset and part.offset.z or 0.0) + tall.z) end
        end
    end

    if ped then
        local hash = GetHashKey(ped.model)
        local x, y = offsetFrom(point, heading, ped.offset)
        local ground = sceneGround(x, y, floor)
        local z = (ground or floor) + PED_ROOT + (ped.offset and ped.offset.z or 0.0)
        local entity = CreatePed(4, hash, x, y, z, 0.0, false, false)

        if entity and entity ~= 0 and DoesEntityExist(entity) then
            SetEntityCoordsNoOffset(entity, x, y, z, false, false, false)
            SetEntityHeading(entity, (heading + (ped.heading or 0.0)) % 360.0)
            SetBlockingOfNonTemporaryEvents(entity, true)
            SetPedCanRagdoll(entity, false)
            FreezeEntityPosition(entity, true)
            SetEntityCollision(entity, false, false)
            SetEntityInvincible(entity, true)

            if ped.hold then prop.others[#prop.others + 1] = attachHeld(entity, ped.hold) end

            if ped.anim then
                TaskPlayAnim(entity, ped.anim.dict, ped.anim.clip, 8.0, -8.0, -1, ped.anim.flag or 1, 0.0, false, false, false)
            elseif ped.scenario then
                TaskStartScenarioInPlace(entity, ped.scenario, 0, false)
            end

            if prop.entity then
                prop.others[#prop.others + 1] = entity
            else
                local low, high = GetModelDimensions(hash)

                prop.entity, prop.low, prop.high, prop.sure = entity, low, high, ground ~= nil
                prop.top = z + 0.95
            end
        end
    end

    for _, model in ipairs(models) do SetModelAsNoLongerNeeded(GetHashKey(model)) end

    if not prop.entity then return false end

    S.props[key] = prop

    return true
end

local function propKey(group, index) return group.key .. "#" .. index end

local function propsFrame()
    if now() - (S.propsAt or 0) < PROP_MS then return end

    S.propsAt = now()

    local near = {}
    local range2 = PROP_RANGE * PROP_RANGE
    local mate = S.sel and groupOf(S.sel.key)

    for _, group in ipairs(S.groups) do
        -- What belongs with the picked point (the customer beside a picked car) stands there too.
        local beside = mate and mate.row and group.row == mate.row and group.path == mate.path
        local shown = not S.hidden[group.key] and (beside or (S.focus and S.focus.keys[group.key]) or (S.sel and S.sel.key == group.key) or S.leaf == group.key)

        if shown then
            for index, point in ipairs(group.points) do
                local dx, dy, dz = point.x - S.pos.x, point.y - S.pos.y, point.z - S.pos.z
                local d2 = dx * dx + dy * dy + dz * dz

                if d2 <= range2 and (beside or inFocus(group, point)) then
                    groundFoot(group, point)

                    local own = S.sel and S.sel.key == group.key and S.sel.index == index
                    local scene = not own and sceneAt(group, index) or nil

                    if scene then near[#near + 1] = { d2 = d2, group = group, point = point, index = index, scene = scene } end

                    local model = type(group.models) == "table" and (point.model or group.model_default) or group.model

                    -- The picked one is the ghost's (it moves with the cursor).
                    if not scene and not own and type(group.looks) ~= "table" and type(group.preview) ~= "table" and model and kindOfModel(model) == "object" then
                        near[#near + 1] = { d2 = d2, group = group, point = point, index = index, model = model }
                    end
                end
            end
        end
    end

    table.sort(near, function(a, b) return a.d2 < b.d2 end)

    local keep, made = {}, 0

    for at = 1, math.min(#near, PROP_MAX) do
        local item = near[at]
        local key = propKey(item.group, item.index)
        local mark = (item.model or sceneKey(item.scene)) .. "|" .. placeKey(item.point) .. "|" .. math.floor(item.point.heading or 0)
        local prop = S.props[key]

        keep[key] = true

        if prop and (prop.mark ~= mark or not DoesEntityExist(prop.entity) or (not prop.sure and not prop.scene and item.point.foot)
            or (prop.scene and not prop.sure and sceneGround(item.point.x, item.point.y, item.point.z - liftOf(item.group)))) then
            dropProp(key)
            prop = nil
        end

        if not prop and made < 6 then
            local stood

            if item.scene then
                RequestCollisionAtCoord(item.point.x + 0.0, item.point.y + 0.0, item.point.z + 0.0)
                stood = standScene(key, item.group, item.point, item.scene, mark)
            else
                stood = standProp(key, item.group, item.point, item.model, mark)
            end

            if stood then made = made + 1 end
        end
    end

    for key in pairs(S.props) do
        if not keep[key] then dropProp(key) end
    end
end

local function hideGhost(ghost)
    if not ghost then return end

    if ghost.entity and DoesEntityExist(ghost.entity) then
        if ghost.kind ~= "ped" and ghost.thingKind ~= "ped" then SetEntityDrawOutline(ghost.entity, false) end

        SetEntityVisible(ghost.entity, false, false)
    end

    if ghost.ped and DoesEntityExist(ghost.ped) then SetEntityVisible(ghost.ped, false, false) end
    if ghost.held and DoesEntityExist(ghost.held) then SetEntityVisible(ghost.held, false, false) end
    for _, part in ipairs(ghost.parts or {}) do if DoesEntityExist(part) then SetEntityVisible(part, false, false) end end
end

-- The scene at a point: the thing on the floor under the point (a stand spot is a ped's root, PED_ROOT up), the ped
-- beside it playing its animation.
local function placeScene(ghost, group, point, bad)
    local scene = ghost.scene
    local heading = point.heading or 0.0
    local floor = point.z - liftOf(group)

    if ghost.entity and DoesEntityExist(ghost.entity) then
        local x, y = offsetFrom(point, heading, scene.offset)
        local base = floor

        if scene.ground ~= false then
            local found, ground = GetGroundZFor_3dCoord(x, y, floor + 0.6, false)

            if found and math.abs(ground - floor) < 1.0 then base = ground end
        end

        local z = base + (ghost.thingKind == "ped" and PED_ROOT or ghost.lift) + (scene.offset and scene.offset.z or 0.0)

        local turn = (heading + (scene.heading or 0.0)) % 360.0

        if ghost.thingKind == "vehicle" and scene.ground ~= false then
            -- Settled once where it stands, and again when it is moved, turned or the ground under it comes in.
            local spot = ("%.3f|%.3f|%.3f|%.1f"):format(x, y, z, turn)

            if ghost.spot ~= spot or now() >= (ghost.settleAt or math.huge) then
                ghost.spot = spot
                SetEntityRotation(ghost.entity, 0.0, 0.0, turn, 2, true)
                ghost.settleAt = not settle(ghost.entity, x, y, z) and now() + 500 or nil
            end
        else
            SetEntityCoordsNoOffset(ghost.entity, x, y, z, false, false, false)
            SetEntityHeading(ghost.entity, turn)
        end

        SetEntityVisible(ghost.entity, true, false)
        for _, part in ipairs(ghost.parts or {}) do SetEntityVisible(part, true, false) end

        if ghost.thingKind ~= "ped" then
            local tone = bad and RED or GREEN

            SetEntityDrawOutline(ghost.entity, true)
            SetEntityDrawOutlineColor(tone[1], tone[2], tone[3], 255)
        end
    end

    local ped = scene.ped

    if ped and ghost.ped and DoesEntityExist(ghost.ped) then
        local x, y = offsetFrom(point, heading, ped.offset)

        SetEntityCoordsNoOffset(ghost.ped, x, y, floor + PED_ROOT + (ped.offset and ped.offset.z or 0.0), false, false, false)
        SetEntityHeading(ghost.ped, (heading + (ped.heading or 0.0)) % 360.0)
        SetEntityVisible(ghost.ped, true, false)

        if ghost.held and DoesEntityExist(ghost.held) then SetEntityVisible(ghost.held, true, false) end

        -- Its animation or scenario, started again whenever it stops (a frozen ghost can drop it).
        if now() - (ghost.taskAt or 0) > 500 then
            ghost.taskAt = now()

            if ped.anim and not IsEntityPlayingAnim(ghost.ped, ped.anim.dict, ped.anim.clip, 3) then
                TaskPlayAnim(ghost.ped, ped.anim.dict, ped.anim.clip, 8.0, -8.0, -1, ped.anim.flag or 1, 0.0, false, false, false)
            elseif ped.scenario and not ped.anim and not IsPedUsingScenario(ghost.ped, ped.scenario) then
                TaskStartScenarioInPlace(ghost.ped, ped.scenario, 0, false)
            end
        end
    end
end

-- Shows the ghost at a point (nil: hides it), green or red where it may or may not go. Its pin is drawn too, red
-- where it may not go: a ped carries no outline, so for a stand spot the pin is what says it.
local function showGhost(group, point, bad)
    S.candidate = (group and point) and { group = group, point = point, bad = bad } or nil

    local ghost = group and ghostFor(group, point)

    if not ghost then
        hideGhost(S.ghost)

        return
    end

    if ghost.kind == "scene" then
        if point then placeScene(ghost, group, point, bad) else hideGhost(ghost) end

        return
    end

    local entity = ghost.entity

    if not point or not DoesEntityExist(entity) then
        if DoesEntityExist(entity) then SetEntityVisible(entity, false, false) end

        return
    end

    local z = ghost.kind == "ped" and point.z or footOf(group, point) + ghost.lift

    SetEntityCoordsNoOffset(entity, point.x, point.y, z, false, false, false)
    SetEntityHeading(entity, point.heading or 0.0)
    SetEntityVisible(entity, true, false)

    -- An outline never goes on a ped (it crashes FiveM); a ped's pin says red or not.
    if ghost.kind ~= "ped" then
        local tone = bad and RED or GREEN

        SetEntityDrawOutline(entity, true)
        SetEntityDrawOutlineColor(tone[1], tone[2], tone[3], 255)
    end
end

--------------------------------------------------
-- MARK: Pins
--------------------------------------------------

local function makeTextures()
    if texturesMade then return end

    texturesMade = true

    local txd = CreateRuntimeTxd(TXD)

    for _, face in ipairs(FACES) do
        CreateRuntimeTextureFromImage(txd, face, ("web/dist/editor/%s.png"):format(face))
    end
end

-- Where a point's pin points: the ground under a stand spot, the point itself for a vehicle or prop.
local function tipOf(group, point)
    if rootedOf(group) and type(group.models) ~= "table" then return point.x, point.y, point.z - PED_ROOT end

    return point.x, point.y, footOf(group, point)
end

-- Its pin stands on top of the prop, once the prop stands there, so it never covers it.
local function pinAt(group, point, index)
    local x, y, z = tipOf(group, point)
    local prop = S.props[propKey(group, index)]

    return x, y, prop and (prop.top or z + prop.height) + 0.1 or z, prop ~= nil
end

local function faceOf(group)
    local face = group.face or "dot"

    if face == "dot" and kindOf(group) == "vehicle" then face = "car" end

    return face
end

local function drawPin(x, y, z, face, tone, scale, alpha, ring)
    local height = PIN_SIZE * scale
    local width = height / math.max(0.5, GetAspectRatio(false) or 1.78)

    SetDrawOrigin(x, y, z, 0)

    -- The picked point carries a white rim round its pin.
    if ring then DrawSprite(TXD, "fill", 0.0, -height * 0.56, width * 1.24, height * 1.18, 0.0, 255, 255, 255, alpha) end

    DrawSprite(TXD, "fill", 0.0, -height / 2, width, height, 0.0, tone[1], tone[2], tone[3], alpha)
    DrawSprite(TXD, face, 0.0, -height / 2, width, height, 0.0, 255, 255, 255, alpha)
    ClearDrawOrigin()
end

-- A point's number, inside its own pin (over the pin the numbers of a close group ran into each other: Sag 12-23, "the
-- numbers are all fucked").
local function drawNumber(sx, sy, number, scale)
    SetTextFont(4)
    SetTextScale(0.0, 0.27 * scale)
    SetTextColour(255, 255, 255, 235)
    SetTextOutline()
    SetTextCentre(true)
    BeginTextCommandDisplayText("STRING")
    AddTextComponentSubstringPlayerName(tostring(number))
    EndTextCommandDisplayText(sx, sy - PIN_SIZE * scale * 0.6 - 0.0095 * scale)
end

local function isAt(mark, key, index)
    return mark ~= nil and mark.key == key and mark.index == index
end

local function drawPins()
    local sel, lit = S.sel, S.treeHover
    local range2 = NEAR_RANGE * NEAR_RANGE
    local label2 = LABEL_RANGE * LABEL_RANGE
    local lifted, numbered = {}, {}

    -- Two passes: what is not in the clicked branch first and dim, then the branch over it.
    for pass = 1, 2 do
        for _, group in ipairs(S.groups) do
            if not S.hidden[group.key] then
                local bad = S.conflicts[group.key]
                local face = faceOf(group)
                local labelled = S.focus and S.focus.keys[group.key] or (not S.focus and sel and sel.key == group.key)

                for index, point in ipairs(group.points) do
                    local focused = inFocus(group, point)
                    local isSel, isLit = isAt(sel, group.key, index), isAt(lit, group.key, index)

                    if (pass == 2) == (focused or isSel or isLit) then
                        local dx, dy, dz = point.x - S.pos.x, point.y - S.pos.y, point.z - S.pos.z
                        local d2 = dx * dx + dy * dy + dz * dz
                        local moving = isSel and ((S.drag and S.drag.moving) or S.gizmoDrag)

                        if (d2 <= range2 or isSel or isLit) and not moving then
                            local tone = toneOf(group, point)
                            local scale, alpha = 1.0, 255

                            if not focused and not isSel and not isLit then tone, scale, alpha = SLATE, 0.78, 170 end
                            if bad and bad[index] then tone = RED end

                            if isSel then
                                scale = 1.35
                            elseif isLit or isAt(S.hover, group.key, index) then
                                scale = 1.2
                            end

                            local x, y, z = pinAt(group, point, index)

                            if pass == 2 and labelled and focused and d2 <= label2 then
                                numbered[#numbered + 1] = { x, y, z, face, tone, scale, index, d2, isSel or isLit }
                            elseif isSel or isLit then
                                lifted[#lifted + 1] = { x, y, z, face, tone, scale }
                            else
                                drawPin(x, y, z, face, tone, scale, alpha, false)
                            end
                        end
                    end
                end
            end
        end
    end

    -- Nearest first for the numbers (the picked one before all): where two pins would sit on each other the further one
    -- keeps its plain face. Drawn furthest first, so the near one is on top.
    table.sort(numbered, function(a, b)
        if a[9] ~= b[9] then return a[9] == true end

        return a[8] < b[8]
    end)

    local aspect = GetAspectRatio(false) or 1.78
    local placed = {}

    for order, pin in ipairs(numbered) do
        local onScreen, sx, sy = GetScreenCoordFromWorldCoord(pin[1], pin[2], pin[3])
        local clear = onScreen and order <= LABEL_MAX

        for at = 1, clear and #placed or 0 do
            local ex, ey = (placed[at][1] - sx) * aspect, placed[at][2] - sy

            if ex * ex + ey * ey < (PIN_SIZE * 0.7) ^ 2 then clear = false break end
        end

        if clear then
            placed[#placed + 1] = { sx, sy }
            pin.at = placed[#placed]
        end
    end

    for order = #numbered, 1, -1 do
        local pin = numbered[order]

        drawPin(pin[1], pin[2], pin[3], pin.at and "fill" or pin[4], pin[5], pin[6], 255, pin[9])

        if pin.at then drawNumber(pin.at[1], pin.at[2], pin[7], pin[6]) end
    end

    for _, pin in ipairs(lifted) do drawPin(pin[1], pin[2], pin[3], pin[4], pin[5], pin[6], 255, true) end

    local candidate = S.candidate

    if candidate and not (S.sel and S.tool ~= "add" and not (S.drag and S.drag.moving)) then
        local group = candidate.group
        local x, y, z = tipOf(group, candidate.point)

        drawPin(x, y, z, faceOf(group), candidate.bad and RED or toneOf(group, candidate.point), 1.35, 255, true)
    end
end

-- How far along the cursor's ray it enters an entity's own box, or nil: the shown props have no collision to hit.
local function rayToBox(entity, low, high)
    local dx, dy, dz = cursorRay()
    local from = GetOffsetFromEntityGivenWorldCoords(entity, S.pos.x, S.pos.y, S.pos.z)
    local to = GetOffsetFromEntityGivenWorldCoords(entity, S.pos.x + dx, S.pos.y + dy, S.pos.z + dz)
    local enter, leave = 0.0, RAY_LENGTH + 0.0

    for _, axis in ipairs({ "x", "y", "z" }) do
        local start, slope = from[axis], to[axis] - from[axis]
        -- A flat thing (a sheet of cardboard) still has something to hit.
        local least, most = low[axis] - 0.05, high[axis] + 0.05

        if math.abs(slope) < 0.000001 then
            if start < least or start > most then return nil end
        else
            local a, b = (least - start) / slope, (most - start) / slope

            if a > b then a, b = b, a end

            enter, leave = math.max(enter, a), math.min(leave, b)

            if enter > leave then return nil end
        end
    end

    return enter
end

-- The shown prop under the cursor, as its pin (Sag 12-23: "they can click the number 28 or they can click the actual bin
-- itself ... and it'll both count"). The picked one is the ghost's. A wall in front of it covers it.
local function propUnderCursor()
    local wall = S.aim and #(vector3(S.aim.x, S.aim.y, S.aim.z) - vector3(S.pos.x, S.pos.y, S.pos.z)) + 0.75 or nil
    local best, bestAt = nil, nil

    local function try(key, index, entity, low, high)
        if not entity or not DoesEntityExist(entity) then return end

        local at = rayToBox(entity, low, high)

        if at and (not wall or at <= wall) and (not bestAt or at < bestAt) then best, bestAt = { key = key, index = index }, at end
    end

    for _, group in ipairs(S.groups) do
        if not S.hidden[group.key] then
            for index in ipairs(group.points) do
                local prop = S.props[propKey(group, index)]

                if prop then try(group.key, index, prop.entity, prop.low, prop.high) end
            end
        end
    end

    local ghost = S.ghost

    local shown = ghost and (ghost.entity or ghost.ped)

    if S.sel and shown and DoesEntityExist(shown) then
        local low, high = GetModelDimensions(GetEntityModel(shown))

        try(S.sel.key, S.sel.index, shown, low, high)
    end

    return best
end

-- What is under the cursor: { key, index } or nil. A shown pin first (the clicked branch's win over the dim ones), else
-- the prop itself.
local function pinUnderCursor()
    local aspect = GetAspectRatio(false) or 1.78
    local reach = (PIN_SIZE * PICK) ^ 2
    local best, bestD, bestFocused = nil, reach, false
    local range2 = NEAR_RANGE * NEAR_RANGE

    for _, group in ipairs(S.groups) do
        if not S.hidden[group.key] then
            for index, point in ipairs(group.points) do
                local dx, dy, dz = point.x - S.pos.x, point.y - S.pos.y, point.z - S.pos.z

                if dx * dx + dy * dy + dz * dz <= range2 then
                    local x, y, z = pinAt(group, point, index)
                    local onScreen, sx, sy = GetScreenCoordFromWorldCoord(x, y, z)

                    if onScreen then
                        local ex = (sx - S.cursor.x) * aspect
                        local ey = (sy - PIN_SIZE / 2) - S.cursor.y
                        local d = ex * ex + ey * ey
                        local focused = inFocus(group, point)

                        if d < reach and ((focused and not bestFocused) or (focused == bestFocused and d < bestD)) then
                            best, bestD, bestFocused = { key = group.key, index = index }, d, focused
                        end
                    end
                end
            end
        end
    end

    return best or propUnderCursor()
end

--------------------------------------------------
-- MARK: Areas
--------------------------------------------------

-- 12-24 (Sag: "restock ATM is weird because ... it just pulls a nearby ATM. So it'd be more of just an area"): a list whose
-- points are areas (looks.area) shows each as a ring on the ground as wide as the job reads it. One that takes something
-- of the map's (find: the ATMs) has a line to the one it reaches, and turns red where there is none.
local FIND_MS = 1000
local FIND_LOAD_MS = 4000   -- the map's props are given this long to stream in before "none" is believed

local function areaRadius(group, point)
    local area = type(group.looks) == "table" and group.looks.area

    if not area then return nil end

    return point.radius or area.radius
end

local function findNear(group, point)
    local find = group.looks.area.find
    local radius = areaRadius(group, point)

    if not find or not radius then return nil end

    S.found = S.found or {}

    local key = group.key .. "|" .. placeKey(point)
    local held = S.found[key]

    if held and now() - held.at < FIND_MS then return held end

    -- Looked at again after a while away: the props may have been let go of.
    if not held or now() - held.at > 5000 then held = { since = now() } end

    held.at, held.entity, held.spot = now(), nil, nil

    for _, model in ipairs(find.models) do
        local entity = GetClosestObjectOfType(point.x + 0.0, point.y + 0.0, point.z + 0.0, radius + 0.0, GetHashKey(model), false, false, false)

        if entity and entity ~= 0 then
            local at = GetEntityCoords(entity)
            local d = #(at - vector3(point.x, point.y, point.z))

            if not held.d or not held.entity or d < held.d then held.entity, held.spot, held.d = entity, at, d end
        end
    end

    S.found[key] = held

    -- The panel is told when the answer changes, not only when something is clicked.
    local state = held.entity and "found" or (now() - held.since > FIND_LOAD_MS and "missing") or "looking"

    if held.state ~= state then
        held.state = state
        dirty()
    end

    return held
end

local function nearCamera(point, range)
    local dx, dy, dz = point.x - S.pos.x, point.y - S.pos.y, point.z - S.pos.z

    return dx * dx + dy * dy + dz * dz <= range * range
end

local function missing(held)
    return held ~= nil and not held.entity and now() - held.since > FIND_LOAD_MS
end

-- What the picked point's area finds, for its panel; nil for any other list.
findState = function(group, point)
    local area = type(group.looks) == "table" and group.looks.area

    if not area or not area.find then return nil end

    local held = nearCamera(point, PROP_RANGE) and findNear(group, point) or nil

    return {
        label  = area.find.label,
        radius = areaRadius(group, point),
        state  = held and ((held.entity and "found") or (missing(held) and "missing")) or nil,
    }
end

local function drawArea(group, point, bad)
    local radius = areaRadius(group, point)

    if not radius then return end

    local x, y, z = tipOf(group, point)
    local tone = bad and RED or toneOf(group, point)
    local held = nearCamera(point, PROP_RANGE) and findNear(group, point) or nil
    local tall = clamp(radius * 0.05, 0.35, 5.0)

    if missing(held) then tone = RED end

    DrawMarker(1, x, y, z - (radius > 20.0 and tall * 0.5 or 0.05), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, radius * 2.0, radius * 2.0, tall,
        tone[1], tone[2], tone[3], 95, false, false, 2, false, nil, nil, false)

    if held and held.spot then
        DrawLine(x, y, z + 1.0, held.spot.x, held.spot.y, held.spot.z + 1.0, tone[1], tone[2], tone[3], 255)
    end
end

local function drawAreas()
    for _, group in ipairs(S.groups) do
        if not S.hidden[group.key] and type(group.looks) == "table" and group.looks.area then
            for index, point in ipairs(group.points) do
                local isSel = S.sel and S.sel.key == group.key and S.sel.index == index

                -- Round a ped that stands there itself (a depot's Return Radius) only while it is the picked one.
                if (isSel or (S.focus and inFocus(group, point) and not sceneAt(group, index))) and not (isSel and S.drag and S.drag.moving)
                    and nearCamera(point, NEAR_RANGE + (areaRadius(group, point) or 0.0)) then
                    drawArea(group, point, S.conflicts[group.key] and S.conflicts[group.key][index])
                end
            end
        end
    end

    local candidate = S.candidate

    if candidate and (S.tool == "add" or (S.drag and S.drag.moving)) then drawArea(candidate.group, candidate.point, candidate.bad) end
end

--------------------------------------------------
-- MARK: Picking
--------------------------------------------------

-- Picks one point (a pin clicked in game, a row clicked in the tree): its list is held for him, and with `frame` the
-- camera goes to it.
local function selectPoint(key, index, frame)
    local group = groupOf(key)
    local point = group and group.points[index]

    if not point then return end

    S.sel = { key = key, index = index }
    S.leaf = key
    S.drag = nil

    if frame then frameOn({ point }) end

    hold(group)
    dirty()
end

local function deselect()
    S.sel, S.drag, S.hover = nil, nil, nil
    dirty()
end

-- A branch clicked in the tree: its points light up in its colour and the camera frames them. `keys` are its groups,
-- `region` / `area` narrow a long list to a part of the map, `leaf` is where Add puts new points.
local function focusNode(data, noFrame)
    local keys, list, points = {}, {}, {}

    for _, key in ipairs(type(data.keys) == "table" and data.keys or {}) do
        local group = groupOf(key)

        if group then
            keys[key] = true
            list[#list + 1] = group
        end
    end

    if #list == 0 then
        S.focus = nil
        treeDirty()
        return
    end

    S.focus = {
        node = type(data.node) == "string" and data.node or nil,
        keys = keys,
        region = type(data.region) == "string" and data.region or nil,
        area = type(data.area) == "string" and data.area or nil,
        only = type(data.only) == "table" and type(data.only.key) == "string" and tonumber(data.only.index)
            and { key = data.only.key, index = math.floor(tonumber(data.only.index)) } or nil,
    }

    for _, group in ipairs(list) do
        S.hidden[group.key] = nil

        for _, point in ipairs(group.points) do
            if inFocus(group, point) then points[#points + 1] = point end
        end
    end

    local leaf = groupOf(data.leaf)

    -- Add puts new points in the clicked list; a branch of several keeps the last one only when it is inside it
    -- (else Add asks for a list).
    S.leaf = (leaf and leaf.key) or (#list == 1 and list[1].key) or (S.leaf and keys[S.leaf] and S.leaf) or nil

    if S.sel and not keys[S.sel.key] then S.sel, S.drag = nil, nil end

    if #points > 0 and not noFrame then frameOn(points) end

    hold(groupOf(S.leaf) or list[1])
    recomputeConflicts()
    treeDirty()
end

-- Tab / Shift+Tab: the next or last point of the clicked branch (else of the picked point's list, else of every shown
-- list), picked, with the camera gliding to it.
local function stepPoint(delta)
    local order = {}
    local sel = S.sel

    for _, group in ipairs(S.groups) do
        local take

        if S.focus then
            take = S.focus.keys[group.key]
        elseif sel then
            take = group.key == sel.key
        else
            take = not S.hidden[group.key]
        end

        if take then
            for index, point in ipairs(group.points) do
                if inFocus(group, point) then order[#order + 1] = { key = group.key, index = index } end
            end
        end
    end

    if #order == 0 then return end

    local at = 0

    if sel then
        for position, item in ipairs(order) do
            if item.key == sel.key and item.index == sel.index then at = position break end
        end
    end

    local nextAt = at == 0 and (delta > 0 and 1 or #order) or ((at - 1 + delta) % #order + 1)
    local item = order[nextAt]

    selectPoint(item.key, item.index, true)
end

--------------------------------------------------
-- MARK: Tools
--------------------------------------------------

-- A point on the ground under the cursor, as the list keeps it (a stand spot a metre up).
local function pointAt(group, aim, heading, offset, model)
    local lift = group.ground and 0.0 or offset or liftOf(group)

    return {
        x = aim.x, y = aim.y, z = aim.z + lift, heading = group.heading and (heading or 0.0) % 360 or 0.0,
        model = model or pointModel(group, nil),
    }
end

-- Select, Move and Rotate: a click picks a pin (or lets go on empty ground); a held click on the picked pin drags it
-- over the ground.
local function pickAndDrag(free)
    local point, group

    S.hover = (free and not S.drag) and pinUnderCursor() or nil

    local drag = S.drag

    if drag then
        group = groupOf(drag.key)

        if not group or not editable(group) then
            S.drag = nil
        elseif clickHeld() then
            if S.aim then
                if not drag.moving then
                    local ex, ey = S.aim.x - drag.from.x, S.aim.y - drag.from.y

                    drag.moving = ex * ex + ey * ey > DRAG_START * DRAG_START
                end

                if drag.moving then
                    local moved = pointAt(group, S.aim, group.points[drag.index].heading, drag.offset, group.points[drag.index].model)

                    drag.point = moved
                    drag.bad = tooClose(group, moved, drag.index)
                end
            end
        else
            S.drag = nil

            if drag.moving and drag.point then
                if drag.bad then
                    notice("too_close")
                else
                    local before = copyPoints(group.points)
                    local points = copyPoints(group.points)

                    points[drag.index] = drag.point
                    save(group, points, before)
                end
            elseif not drag.moving then
                -- A click, not a drag: the camera goes to it, as from the list (Sag 12-23).
                frameOn({ group.points[drag.index] })
            end
        end
    elseif free and clicked() then
        if S.hover then
            local hit = S.hover
            local target = groupOf(hit.key)

            selectPoint(hit.key, hit.index, false)

            if target and editable(target) then
                local at = target.points[hit.index]
                local ground = groundUnder(at)
                local offset = ground and clamp(at.z - ground, -0.5, 3.0) or nil

                S.drag = { key = hit.key, index = hit.index, from = S.aim or at, offset = offset }
            elseif target then
                frameOn({ target.points[hit.index] })
            end
        else
            deselect()
        end
    end

    point, group = selectedPoint()

    if S.drag and S.drag.moving and S.drag.point then
        showGhost(groupOf(S.drag.key), S.drag.point, S.drag.bad)
    elseif point then
        showGhost(group, point, S.conflicts[group.key] and S.conflicts[group.key][S.sel.index])
    else
        showGhost(nil)
    end
end

-- Add: the ghost on the cursor; a click puts a point there, a held click dragged away turns it to face the drag. A
-- single spot that has one is moved there instead.
local function addTool(free)
    local group = groupOf(S.leaf)

    S.hover = nil

    if not group then
        showGhost(nil)

        if free and clicked() then notice("pick_list") end

        return
    end

    local adding = S.adding

    if adding then
        if clickHeld() then
            if S.aim and group.heading then
                local ex, ey = S.aim.x - adding.point.x, S.aim.y - adding.point.y

                if ex * ex + ey * ey > FACE_START * FACE_START then
                    adding.point.heading = math.deg(math.atan(-ex, ey)) % 360
                    S.ghostHeading = adding.point.heading
                end
            end

            showGhost(group, adding.point, adding.bad)

            return
        end

        S.adding = nil

        if adding.bad then
            notice("too_close")
            return
        end

        if not editable(group) then
            hold(group)
            return
        end

        local before = copyPoints(group.points)
        local points = copyPoints(group.points)

        if group.single then
            points = { adding.point }
            S.sel = { key = group.key, index = 1 }
        else
            points[#points + 1] = adding.point
            S.sel = { key = group.key, index = #points }
        end

        save(group, points, before)

        return
    end

    if not free or not S.aim then
        showGhost(nil)
        return
    end

    local point = pointAt(group, S.aim, S.ghostHeading)
    local bad = tooClose(group, point, group.single and 1 or nil)

    showGhost(group, point, bad)

    if clicked() then
        if not editable(group) then
            hold(group)
            return
        end

        S.adding = { point = point, bad = bad }
    end
end

local function deleteSelected()
    local point, group = selectedPoint()

    if not point then return end

    if group.single and not group.nullable then
        notice("required")
        return
    end

    if not editable(group) then
        hold(group)
        return
    end

    local before = copyPoints(group.points)
    local points = copyPoints(group.points)
    local index = S.sel.index

    table.remove(points, index)

    -- The next point along stays picked, so Delete can be pressed down a row of bad spots.
    S.sel = points[index] and { key = group.key, index = index } or (points[index - 1] and { key = group.key, index = index - 1 } or nil)
    S.drag = nil

    save(group, points, before)
end

-- Ctrl+D: a copy of the picked point beside it (to the camera's right, on the ground), picked.
local function duplicateSelected()
    local point, group = selectedPoint()

    if not point then return end

    if group.single then
        notice("single")
        return
    end

    if not editable(group) then
        hold(group)
        return
    end

    local _, _, _, rx, ry = basis()
    local spacing = math.max(1.5, (group.gap or GAP) * 2.0)
    local copy = copyPoint(point)

    copy.x, copy.y = copy.x + rx * spacing, copy.y + ry * spacing

    local ground, under = groundUnder(copy), groundUnder(point)

    if ground then copy.z = group.ground and ground or ground + (point.z - (under or point.z)) end

    local before = copyPoints(group.points)
    local points = copyPoints(group.points)

    points[#points + 1] = copy

    S.sel = { key = group.key, index = #points }
    save(group, points, before)
end

-- Ctrl+R: the picked point (or the ghost being added) turns 90°.
local function turnSelected(degrees)
    if S.tool == "add" then
        S.ghostHeading = (S.ghostHeading + degrees) % 360
        return
    end

    local point, group = selectedPoint()

    if not point or not group.heading then return end

    if not editable(group) then
        hold(group)
        return
    end

    local before = copyPoints(group.points)
    local points = copyPoints(group.points)

    points[S.sel.index].heading = (point.heading + degrees) % 360
    save(group, points, before)
end

-- A typed X, Y, Z or heading in the properties.
local function setField(field, value)
    local point, group = selectedPoint()

    -- A point_model list's model, picked on the page: that point becomes it, and the next one added there too.
    if field == "model" then
        if not point or type(value) ~= "string" or not allowedModel(group, value) or point.model == value then return end

        if not editable(group) then
            hold(group)
            return
        end

        local before = copyPoints(group.points)
        local points = copyPoints(group.points)

        points[S.sel.index].model = value
        S.lastModel = S.lastModel or {}
        S.lastModel[group.key] = value

        save(group, points, before)

        return
    end

    value = tonumber(value)

    if not point or not value or value ~= value then return end

    if not editable(group) then
        hold(group)
        return
    end

    local before = copyPoints(group.points)
    local points = copyPoints(group.points)
    local target = points[S.sel.index]

    if field == "heading" then
        if not group.heading then return end

        target.heading = value % 360
    elseif field == "x" or field == "y" or field == "z" then
        target[field] = value
    else
        return
    end

    save(group, points, before)
end

-- Puts the picked point on the ground under it (a stand spot a metre up), after it was typed or dragged off it.
local function dropSelected()
    local point, group = selectedPoint()

    if not point then return end

    if not editable(group) then
        hold(group)
        return
    end

    local ground = groundUnder({ x = point.x, y = point.y, z = point.z + 3.0 })

    if not ground then return end

    local before = copyPoints(group.points)
    local points = copyPoints(group.points)

    points[S.sel.index].z = ground + liftOf(group)
    save(group, points, before)
end

local TOOLS = { select = true, move = true, add = true, rotate = true }

local function setTool(tool)
    if not TOOLS[tool] or S.tool == tool then return end

    S.tool = tool
    S.drag, S.hover, S.adding = nil, nil, nil

    dirty()
end

--------------------------------------------------
-- MARK: The gizmo (arrows and ring, drawn by the page)
--------------------------------------------------

local function gizmoFrame()
    local point, group = selectedPoint()
    local on = point and (S.tool == "move" or (S.tool == "rotate" and group.heading)) and editable(group)
        and not S.looking and not S.panning and not (S.drag and S.drag.moving) and not S.modal

    if not on then
        if S.gizmoShown then
            S.gizmoShown = false
            S.overGizmo = false
            SendNUIMessage({ action = "world_gizmo", data = { ACTIVE = false } })
        end

        return
    end

    S.gizmoShown = true

    local x, y, z = tipOf(group, point)

    SendNUIMessage({
        action = "world_gizmo",
        data = {
            ACTIVE   = true,
            MODE     = S.tool == "rotate" and "rotate" or "translate",
            POSITION = { x = x, y = y, z = z },
            HEADING  = point.heading or 0.0,
            SNAP     = S.snap,
            CAMERA   = { position = S.pos, rotation = { x = S.pitch, y = 0.0, z = S.yaw }, fov = FOV },
        },
    })
end

local function gizmoInput(data)
    local point, group = selectedPoint()

    if not point or not editable(group) then return end

    if data.phase == "start" then
        S.gizmoDrag = { key = group.key, index = S.sel.index, before = copyPoints(group.points) }
        return
    end

    local drag = S.gizmoDrag

    if not drag or drag.key ~= group.key or drag.index ~= S.sel.index then return end

    local position = type(data.position) == "table" and data.position or nil
    local x, y, z = finite(position and position.x), finite(position and position.y), finite(position and position.z)

    if x and y and z then
        point.x, point.y, point.foot = x, y, nil
        point.z = rootedOf(group) and z + PED_ROOT or z

        -- Kept on the ground as it slides, where the list keeps its points there.
        if group.ground then point.z = groundUnder({ x = x, y = y, z = z + 1.0 }) or z end
    end

    local heading = finite(data.heading)

    if heading and group.heading then point.heading = heading % 360 end

    if data.phase == "end" then
        S.gizmoDrag = nil

        if tooClose(group, point, S.sel.index) then
            group.points = drag.before
            notice("too_close")
            recomputeConflicts()
            treeDirty()
            return
        end

        save(group, copyPoints(group.points), drag.before)
    else
        dirty()
    end
end

--------------------------------------------------
-- MARK: Backups
--------------------------------------------------

-- The confirm card (GGConfirm) over the editor; the editor waits under it. True when he confirms.
local function confirm(payload)
    local ok, token = pcall(function() return exports.gg_lib:ggMenuShow("confirm", payload) end)

    if not ok or not token then return false end

    local answer = promise.new()

    asking = { token = token, answer = answer }
    S.modal = true

    local yes = Citizen.Await(answer)

    pcall(function() exports.gg_lib:ggMenuClose(token) end)

    asking = nil

    if S then
        S.modal = false
        S.nuiFocus = nil   -- the card let the cursor go: the editor takes it back
    end

    return yes == true
end

AddEventHandler(("gg_lib:menu:%s"):format(GetCurrentResourceName()), function(token, event, data)
    if not asking or asking.token ~= token then return end

    if event == "answer" then
        asking.answer:resolve(type(data) == "table" and data.yes == true)
    elseif event == "closed" then
        asking.answer:resolve(false)
    end
end)

function loadBackups()
    CreateThread(function()
        local ok, list = GGCallback.await("gg_lib:worldeditor:backups", { resource = S and S.resource })

        if S and ok and type(list) == "table" then
            S.backups = list
            dirty()
        end
    end)
end

-- Puts the lists a backup kept back as they were (after a confirm). The session's own backup undoes the whole session.
local function restore(id, words)
    CreateThread(function()
        if not S or S.modal then return end

        local yes = confirm({
            title = words and words.title or "Restore this backup?",
            text = words and words.text or nil,
            icon = "fa-clock-rotate-left",
            confirm = words and words.confirm or nil,
            danger = true,
            canClose = true,
        })

        if not yes or not S then return end

        while S and (S.saving or #S.queue > 0) do Wait(50) end

        if not S then return end

        local ok, answer, who = GGCallback.await("gg_lib:worldeditor:restore", { resource = S.resource, id = id })

        if not S then return end

        if not ok then
            notice(answer or "save_failed", who)
            return
        end

        for path, groups in pairs(type(answer) == "table" and answer or {}) do
            replaceGroups(S.resource, path, groups)
        end

        S.history, S.future, S.sel, S.drag = {}, {}, nil, nil

        notice("restored")
        loadBackups()
        treeDirty()
    end)
end

--------------------------------------------------
-- MARK: Keys (sent by the page, which reads them exactly)
--------------------------------------------------

local function escape()
    if now() - (S.escapedAt or 0) < 200 then return end

    S.escapedAt = now()

    if S.adding then
        S.adding = nil
    elseif S.sel or S.drag then
        deselect()
    elseif S.focus then
        S.focus = nil
        treeDirty()
    else
        S.leaving = true
    end
end

local function frameSelection()
    local point = selectedPoint()

    if point then
        frameOn({ point })
        return
    end

    local points = {}

    for _, group in ipairs(S.groups) do
        if (S.focus and S.focus.keys[group.key]) or (not S.focus and not S.hidden[group.key]) then
            for _, p in ipairs(group.points) do
                if inFocus(group, p) then points[#points + 1] = p end
            end
        end
    end

    frameOn(points)
end

local KEYS = {
    tool_select = function() setTool("select") end,
    tool_move   = function() setTool("move") end,
    tool_add    = function() setTool("add") end,
    tool_rotate = function() setTool("rotate") end,
    delete      = deleteSelected,
    duplicate   = duplicateSelected,
    undo        = undo,
    redo        = redo,
    turn        = function() turnSelected(90.0) end,
    turn_back   = function() turnSelected(-90.0) end,
    drop        = dropSelected,
    escape      = escape,
    frame       = frameSelection,
    next        = function() stepPoint(1) end,
    prev        = function() stepPoint(-1) end,
    snap        = function()
        S.snap = not S.snap
        dirty()
    end,
    -- Sag 12-12: "I don't know how you slow down the speed": the page's - and + (and the speed bars) as well as right
    -- mouse + wheel.
    speed_down  = function()
        S.speed = clamp(S.speed - 1, 1, #SPEEDS)
        dirty()
    end,
    speed_up    = function()
        S.speed = clamp(S.speed + 1, 1, #SPEEDS)
        dirty()
    end,
}

--------------------------------------------------
-- MARK: Open and close
--------------------------------------------------

local function frame(dt)
    DisableAllControlActions(0)

    if S.modal then
        push(false)
        return
    end

    cameraFrame(dt)
    aimFrame()

    local free = S.nuiFocus and not S.over and not S.overGizmo and not S.typing and not S.gizmoDrag

    -- Esc with the cursor gone (the page has no keys then); with it, the page sends it.
    if not S.typing and not S.nuiFocus and pressed(CONTROL.leave) then escape() end

    if S.tool == "add" then
        addTool(free)
    else
        S.adding = nil
        pickAndDrag(free)
    end

    gizmoFrame()
    propsFrame()
    drawAreas()
    drawPins()

    if now() - S.keptAt > KEEP_MS then
        S.keptAt = now()

        CreateThread(function()
            GGCallback.await("gg_lib:worldeditor:keep")
        end)
    end

    if S.notice and now() - S.notice.at >= NOTICE_MS then
        S.notice = nil
        dirty()
    end

    push(false)
end

local function teardown()
    if not S then return end

    destroyGhost()
    dropProps()

    if S.cam then
        RenderScriptCams(false, true, 350, true, true)
        DestroyCam(S.cam, false)
    end

    ClearFocus()

    local ped = PlayerPedId()

    FreezeEntityPosition(ped, false)
    SetPlayerInvincible(PlayerId(), S.wasInvincible == true)

    SetNuiFocus(false, false)
    SetNuiFocusKeepInput(false)
    SendNUIMessage({ action = "world_gizmo", data = { ACTIVE = false } })
    SendNUIMessage({ action = "world_editor", data = { OPEN = false } })
end

local function closeEditor()
    if not S or S.closing then return end

    S.closing = true

    -- What he did last is saved before he goes.
    local deadline = now() + 4000

    while S and (S.saving or #S.queue > 0) and now() < deadline do Wait(50) end

    if not S then return end

    local studio = S.from

    teardown()

    S = nil

    GG_EDITOR_BUCKET.leave()
    GG_PAUSE_GUARD.release()

    GGCallback.await("gg_lib:worldeditor:close", { studio = studio })
end

-- Opens the tree on a list, or a row's column of it (the Studio's Open in Editor, a script's own button).
local function focusOn(focus)
    if type(focus) ~= "table" or type(focus.path) ~= "string" then return end

    local keys, row = {}, tonumber(focus.row)

    for _, group in ipairs(S.groups) do
        if group.path == focus.path and (not row or group.row == row) and (not focus.column or not row or group.column == focus.column) then
            keys[#keys + 1] = group.key
        end
    end

    if #keys == 0 then return end

    local first = groupOf(keys[1])
    local node = "L|" .. focus.path

    if row and first then node = #keys == 1 and ("G|" .. first.key) or ("R|" .. focus.path .. "|" .. row) end

    focusNode({ keys = keys, node = node, leaf = #keys == 1 and keys[1] or nil })
end

local function openEditor(focus, from)
    focus = type(focus) == "table" and focus or {}

    if S then
        if focus.resource and focus.resource ~= S.resource then
            notice("other_job", S.script)
            return
        end

        focusOn(focus)

        return
    end

    if gg.tool and gg.tool.isActive and gg.tool.isActive() then return end

    -- Always one job: the one whose locations he opened it from.
    if type(focus.resource) ~= "string" then return end

    local ok, payload = GGCallback.await("gg_lib:worldeditor:open", { resource = focus.resource, group = focus.group })

    if not ok or type(payload) ~= "table" or S then return end

    local ped = PlayerPedId()
    local here = GetEntityCoords(ped)

    S = {
        resource = payload.resource,
        script = payload.script or payload.resource,
        tab = type(payload.tab) == "string" and payload.tab or nil,
        groups = type(payload.groups) == "table" and payload.groups or {},
        canEdit = payload.can_edit == true,
        locks = type(payload.locks) == "table" and payload.locks or {},
        accent = rgbOf(payload.accent) or { 40, 180, 90 },
        accentHex = type(payload.accent) == "string" and payload.accent or nil,
        lang = type(payload.ui_lang) == "table" and payload.ui_lang or nil,
        traffic = payload.traffic ~= false,
        me = GetPlayerServerId(PlayerId()),
        from = type(from) == "string" and from or nil,
        hidden = {}, props = {}, feet = {}, conflicts = {}, conflictCount = {}, conflictWith = {}, history = {}, future = {}, queue = {}, changes = 0,
        tool = "select", speed = SPEED_START, ghostHeading = 0.0, snap = false,
        pos = { x = here.x, y = here.y, z = here.z + 8.0 }, yaw = GetEntityHeading(ped), pitch = -30.0,
        vel = { x = 0.0, y = 0.0, z = 0.0 },
        cursor = { x = 0.5, y = 0.5 }, keptAt = now(), wasInvincible = GetPlayerInvincible(PlayerId()),
    }

    S.regionsOut = {}

    for _, region in ipairs(type(payload.regions) == "table" and payload.regions or {}) do
        S.regionsOut[#S.regionsOut + 1] = { id = region.id, name = region.name, color = REGION_COLOURS[region.id] }
    end

    rebuildIndex()
    decorate()
    recomputeConflicts()

    GG_PAUSE_GUARD.acquire()
    GG_EDITOR_BUCKET.enter()

    FreezeEntityPosition(ped, true)
    SetPlayerInvincible(PlayerId(), true)

    makeTextures()

    S.cam = CreateCamWithParams("DEFAULT_SCRIPTED_CAMERA", S.pos.x, S.pos.y, S.pos.z, S.pitch, 0.0, S.yaw, FOV, false, 2)
    SetCamActive(S.cam, true)
    RenderScriptCams(true, true, 350, true, true)

    S.nuiFocus = nil
    setFocus(true)

    S.treeDirty = true
    push(true)

    focusOn(focus)
    loadBackups()

    CreateThread(function()
        while S and not S.closing do
            frame(GetFrameTime())

            if S and S.leaving then
                closeEditor()
                return
            end

            Wait(0)
        end
    end)
end

--------------------------------------------------
-- MARK: Page and server events
--------------------------------------------------

local function nui(name, handler)
    RegisterNUICallback("worldeditor_" .. name, function(data, cb)
        if S and not S.closing and not S.modal then handler(type(data) == "table" and data or {}) end

        cb({ ok = S ~= nil })
    end)
end

nui("over", function(data) S.over = data.over == true end)

nui("typing", function(data) S.typing = data.typing == true end)

nui("gizmo_over", function(data) S.overGizmo = data.over == true end)

nui("gizmo", gizmoInput)

nui("key", function(data)
    local action = KEYS[data.key]

    if action and not S.typing then action() end
end)

nui("focus", function(data) focusNode(data, data.frame == false) end)

nui("unfocus", function()
    S.focus = nil
    treeDirty()
end)

nui("select", function(data)
    local index = tonumber(data.index)

    if index then selectPoint(data.key, math.floor(index), data.frame ~= false) end
end)

-- A point row hovered in the tree: its pin grows in game, so he sees which one it is before he clicks.
nui("hover", function(data)
    local index = tonumber(data.index)

    S.treeHover = (type(data.key) == "string" and index) and { key = data.key, index = math.floor(index) } or nil
end)

nui("visible", function(data)
    local on = data.on == true

    for _, key in ipairs(type(data.keys) == "table" and data.keys or {}) do
        if groupOf(key) then S.hidden[key] = (not on) or nil end
    end

    if S.sel and S.hidden[S.sel.key] then deselect() end

    recomputeConflicts()
    treeDirty()
end)

nui("solo", function(data)
    local keep = {}

    for _, key in ipairs(type(data.keys) == "table" and data.keys or {}) do keep[key] = true end

    for _, group in ipairs(S.groups) do S.hidden[group.key] = (not keep[group.key]) or nil end

    if S.sel and S.hidden[S.sel.key] then deselect() end

    recomputeConflicts()
    treeDirty()
end)

nui("show_all", function()
    S.hidden = {}

    recomputeConflicts()
    treeDirty()
end)

nui("tool", function(data) setTool(data.tool) end)

nui("field", function(data) setField(data.field, data.value) end)

nui("restore", function(data)
    if type(data.id) == "string" then restore(data.id, type(data.words) == "table" and data.words or nil) end
end)

nui("backups", function() loadBackups() end)

nui("traffic", function()
    CreateThread(function()
        local ok, on = GGCallback.await("gg_lib:worldeditor:traffic", not S.traffic)

        if S and ok then
            S.traffic = on == true
            dirty()
        end
    end)
end)

nui("close", function() S.leaving = true end)

-- From /ggsettings (the page has closed the Studio): a tab's Open Editor (group: that tab's lists), or a list's Open in
-- Editor (its tab, on its path; row is the Studio's, from 0).
RegisterNUICallback("worldeditor_open", function(data, cb)
    cb({ ok = true })

    if type(data) ~= "table" then return end

    local row = tonumber(data.row)

    CreateThread(function()
        openEditor({
            resource = data.resource,
            group = type(data.group) == "string" and data.group or nil,
            path = data.path,
            row = row and math.floor(row) + 1 or nil,
            column = data.column,
        }, data.resource)
    end)
end)

RegisterNetEvent("gg_lib:worldeditor:open", function(focus)
    openEditor(focus, nil)
end)

RegisterNetEvent("gg_lib:worldeditor:locks", function(list)
    if not S then return end

    S.locks = type(list) == "table" and list or {}

    -- His list was let go (he went quiet too long): nothing more goes to it.
    if S.held then
        local lock = S.locks[S.resource .. "|" .. S.held]

        if not lock or lock.src ~= S.me then
            S.held, S.drag, S.adding, S.gizmoDrag = nil, nil, nil, nil
            showGhost(nil)
            notice("let_go")
        end
    end

    treeDirty()
end)

RegisterNetEvent("gg_lib:worldeditor:groups", function(resource, path, groups)
    replaceGroups(resource, path, groups)
end)

RegisterNetEvent("gg_lib:worldeditor:traffic", function(on)
    if not S then return end

    S.traffic = on == true
    dirty()
end)

-- exports.gg_lib:ggOpenWorldEditor({ resource = "gg_gopostal", group = "routes" }) from a script's client (one settings
-- tab's lists; resource alone: every location of the job), with path = "settings.routes.areas" to open on one list.
exports("ggOpenWorldEditor", function(focus)
    CreateThread(function() openEditor(focus, nil) end)
end)

AddEventHandler("onResourceStop", function(resource)
    if resource ~= GetCurrentResourceName() then return end

    if not S then return end

    teardown()

    S = nil
end)
