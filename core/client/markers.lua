-- gg.markers: the markers over a job's things (a work vehicle, a dumpster, a keycard reader), drawn by the game
-- itself: frame-locked native sprites at a world draw origin, no NUI and no DUI. A script calls them through
-- gg.markers (modules/markers/client.lua); this file draws every script's markers in one thread of gg_lib's.
--
-- From the marker lab's round 3 (Sag 12-19, S679: one tiered system built from #30 Glance Compass):
--   low   a small dot; looked at, a hairline and the words beside it. On screen only.
--   mid   a circle (Go Postal's pin head with its icon); looked at, it grows into the pin and the words show
--         under its tip. On screen only, never on the edge.
--   high  the same, and off screen or behind him it parks on the screen edge as the circle (never the pin)
--         with an arrow and the distance, coming off the edge with the point as he turns back to it.
-- Words never show at rest: only while it is looked at (its anchor near the screen centre). Standing close is
-- not looking (S679: "never will show text unless looked at").
--
-- How it draws (Sag 12-19, S672: round 1 "just feels really delayed"):
--   * a part pinned to the world is drawn at SetDrawOrigin(anchor) in the same pass that resolves its thing:
--     the game projects that origin itself with the camera of the frame it draws, like Go Postal's pin;
--   * a part parked on the screen edge is placed from this frame's projection, nothing remembered;
--   * nothing keeps a position from one frame to the next. Opacity eases (fadeTo) and the morph's shape runs
--     on a clock; every morph frame (media/markers/f*.png, l*.png) keeps the circle in the same place in the
--     same sprite box, only the pin's spike grows;
--   * words are Barlow Condensed 600 from a glyph atlas (media/markers/font.png), one DrawSpriteUv a letter.
-- Cost a frame, per marker in range: 1-2 natives to resolve, 1 projection, 1 draw origin and 1 sprite (low)
-- or 3 (mid, high); words add a sprite a letter only while looked at; parked adds the arrow and the distance.
-- One thread for every script's markers, only while one exists; while every marker is out of range (or the
-- player sits in the vehicle it marks) it sleeps until the nearest could matter, at most 500 ms.

local RES = GetCurrentResourceName()

local DEFAULT_RANGE = 25.0       -- metres (S563)
local RAY_MS        = 180        -- the line of sight probe, per marker
local RAY_FLAGS     = 1 + 2 + 16 -- world, vehicles, objects (peds never block)
local INSIDE_MS     = 200        -- in the vehicle it marks: how often to look whether he got out
local TXD           = 'gg_markers'
local MEDIA         = 'media/markers/'

local DEFAULTS = { enabled = true, walls = true, distance = true, units = 'm', accent = '#3fa3d1' }
local UNITS    = { m = true, ft = true, yd = true }
local PRIO     = { low = true, mid = true, high = true }

local owners  = {} -- resource -> its settings and id counter
local markers = {} -- 'resource:id' -> marker
local leaving = {} -- markers already gone for their script, folding into themselves (MARK: Leaving)
local running  = false
local sleeping = false -- the thread is in a long Wait (every marker out of range, or he sits in the one marked)
local gen      = 0     -- the thread that draws; a new marker while it sleeps starts a fresh one (no wait to show)

--------------------------------------------------
-- MARK: Colours and settings
--------------------------------------------------

-- '#rrggbb', 'rgb(r, g, b)', 'r g b' or { r, g, b }
local function parseAccent(value)
    if type(value) == 'table' then
        local r, g, b = tonumber(value[1] or value.r), tonumber(value[2] or value.g), tonumber(value[3] or value.b)

        if r and g and b then return { math.floor(r), math.floor(g), math.floor(b) } end

        return nil
    end

    if type(value) ~= 'string' then return nil end

    local hex = value:match('^%s*#(%x%x%x%x%x%x)%s*$')

    if hex then
        return { tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16) }
    end

    local r, g, b = value:match('(%d+)%s*[, ]%s*(%d+)%s*[, ]%s*(%d+)')

    if r then return { math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b)) } end

    return nil
end

local function ownerOf(res)
    local o = owners[res]

    if not o then
        o = { seq = 0 }

        for k, v in pairs(DEFAULTS) do o[k] = v end

        owners[res] = o
    end

    return o
end

--------------------------------------------------
-- MARK: Camera and projection
--------------------------------------------------

local cam = { x = 0.0, y = 0.0, z = 0.0, fx = 0.0, fy = 1.0, fz = 0.0, rx = 1.0, ry = 0.0, ux = 0.0, uy = 0.0, uz = 1.0, tanV = 0.466, aspect = 1.778 }

-- The fallback projection's correction, learned from the game's own projection of each anchor, so a camera
-- convention we got wrong (a FOV axis, an aspect) can't put the parked parts in the wrong place.
local corr = { x = 1.0, y = 1.0 }

local function updateCam()
    local p   = GetFinalRenderedCamCoord()
    local rot = GetFinalRenderedCamRot(2)
    local fov = GetFinalRenderedCamFov()
    local rx, rz = math.rad(rot.x), math.rad(rot.z)
    local c = math.cos(rx)

    cam.x, cam.y, cam.z = p.x, p.y, p.z
    cam.fx, cam.fy, cam.fz = -math.sin(rz) * c, math.cos(rz) * c, math.sin(rx)
    cam.rx, cam.ry = math.cos(rz), math.sin(rz)
    -- up = right x forward (right has no z)
    cam.ux = cam.ry * cam.fz
    cam.uy = -cam.rx * cam.fz
    cam.uz = cam.rx * cam.fy - cam.ry * cam.fx
    cam.tanV = math.tan(math.rad(fov > 1.0 and fov or 50.0) * 0.5)
    cam.aspect = GetAspectRatio(false) or 1.778
end

-- camera space: right, up, depth
local function camSpace(x, y, z)
    local dx, dy, dz = x - cam.x, y - cam.y, z - cam.z

    return dx * cam.rx + dy * cam.ry, dx * cam.ux + dy * cam.uy + dz * cam.uz, dx * cam.fx + dy * cam.fy + dz * cam.fz
end

-- the fallback: normalised device x, y (no correction), or nil behind the camera
local function ownNdc(x, y, z)
    local r, u, depth = camSpace(x, y, z)

    if depth < 0.05 then return nil end

    return r / (depth * cam.tanV * cam.aspect), u / (depth * cam.tanV), depth
end

-- Screen x, y (0..1, may run past the edges) or nil behind the camera; `on` when the game itself drew it.
local function project(x, y, z)
    local on, sx, sy = GetScreenCoordFromWorldCoord(x, y, z)

    if on then return sx, sy, true end

    local nx, ny = ownNdc(x, y, z)

    if not nx then return nil end

    return 0.5 + nx * 0.5 * corr.x, 0.5 - ny * 0.5 * corr.y, false
end

-- Learn the fallback's correction from an anchor the game projected itself.
local function calibrate(x, y, z, sx, sy)
    local nx, ny = ownNdc(x, y, z)

    if not nx then return end

    local gx, gy = (sx - 0.5) * 2.0, (0.5 - sy) * 2.0

    if math.abs(nx) > 0.15 then corr.x = math.max(0.6, math.min(1.6, corr.x + (gx / nx - corr.x) * 0.1)) end
    if math.abs(ny) > 0.15 then corr.y = math.max(0.6, math.min(1.6, corr.y + (gy / ny - corr.y) * 0.1)) end
end

-- The way to it on screen (radians, x right, y down), for the edge; works behind the camera too.
local function edgeAngle(x, y, z)
    local r, u = camSpace(x, y, z)

    return math.floor(math.atan(-u, r) * 10000 + 0.5) / 10000
end

--------------------------------------------------
-- MARK: Where a marker is in the world
--------------------------------------------------

local function dimsOf(m)
    if m.dims then return m.dims end

    local mn, mx = GetModelDimensions(GetEntityModel(m.entity))

    m.dims = { mn.x, mn.y, mn.z, mx.x, mx.y, mx.z }

    return m.dims
end

-- The anchor, straight from the entity this frame (a position kept from the last frame trails a moving thing):
-- the top centre of its bounds plus `lift`, a bone, or an offset in its own space. A point marks the spot itself.
local function resolve(m)
    local w = m.w

    if m.entity then
        if not DoesEntityExist(m.entity) then return false end

        local d = dimsOf(m)
        local lift = m.lift or 0.12
        local a

        if m.bone then
            local idx = GetEntityBoneIndexByName(m.entity, m.bone)

            if idx and idx ~= -1 then
                local b = GetWorldPositionOfEntityBone(m.entity, idx)

                a = true
                w.ax, w.ay, w.az = b.x, b.y, b.z + lift
            end
        end

        if not a then
            local p

            if m.offset then
                p = GetOffsetFromEntityInWorldCoords(m.entity, m.offset.x, m.offset.y, m.offset.z + lift)
            else
                p = GetOffsetFromEntityInWorldCoords(m.entity, (d[1] + d[4]) * 0.5, (d[2] + d[5]) * 0.5, d[6] + lift)
            end

            w.ax, w.ay, w.az = p.x, p.y, p.z
        end
    else
        local c = m.coords

        w.ax, w.ay, w.az = c.x, c.y, c.z + (m.lift or 0.0)
    end

    return true
end

--------------------------------------------------
-- MARK: Behind something (async line of sight)
--------------------------------------------------

-- How a marker shows behind something: its own `walls` (opt-in, 12-21) or else its script's setting.
--   'dim'  dimmed to 0.62 (the default: walls on)   'hide'  gone (walls off)
--   'through'  at full strength, never probed (Sag 12-21, the electrician: "you should see it through everything")
local function wallsOf(m)
    local w = m.walls

    if w == nil then w = m.cfg.walls end

    if w == 'through' then return 'through' end

    return w and 'dim' or 'hide'
end

local function probe(m, now, ped, mine)
    if m.ray then
        local result, hit, _, _, ent = GetShapeTestResult(m.ray)

        if result == 2 then
            m.behind = hit == 1 and ent ~= m.entity and (mine == 0 or ent ~= mine)
            m.ray = nil
        elseif result == 0 then
            m.ray = nil
        end

        return
    end

    if now < (m.rayAt or 0) then return end

    m.rayAt = now + RAY_MS

    local w = m.w
    local dx, dy, dz = w.ax - cam.x, w.ay - cam.y, w.az - cam.z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)

    if len < 0.5 then m.behind = false return end

    -- stop just short of the anchor so the ground under a spot never counts
    local t = (len - 0.25) / len

    m.ray = StartShapeTestLosProbe(cam.x, cam.y, cam.z, cam.x + dx * t, cam.y + dy * t, cam.z + dz * t, RAY_FLAGS, m.entity or ped, 7)
end

--------------------------------------------------
-- MARK: Sprites, letters and fades
--------------------------------------------------

local PIN_SIZE = 0.034             -- Go Postal's schema.DEPOT_MARK.pin.size (a fraction of the screen height)
local DOT      = 0.0125            -- the low dot's disc
local DOT_S    = DOT * 64.0 / 40.0 -- its sprite (the disc is 40 of the texture's 64 px)
local EDGE     = 0.085             -- a parked marker stays this far in from every screen edge (of the height)
local LOOK_IN  = 0.085             -- looked at: the anchor comes within this of the screen centre...
local LOOK_OUT = 0.115             -- ...and goes past this to close again
local WORD     = 0.0175            -- a label's em: calm, mixed case
local SMALL    = 0.0150            -- the distance's
local WHITE    = { 242, 243, 245 }
local SHADE    = { 11, 12, 14 }
local ARROW_CW = 1.0               -- DrawSprite turns clockwise for a positive rotation (screen y is down)
local ORIGIN_CAP = 28              -- draw origins a frame (the game takes about 32): past it a marker skips a frame

local FRAMES  = 10                 -- morph frames: 0 the circle ... 9 the pin
-- The icons in the circle (media/markers/i_<face>.png, tools/make-marker-icons.mjs): the lab's seven and, for the jobs'
-- vehicles and stops (12-19), truck (a pickup or service truck), tow (a flatbed), taxi, bus, garbage, pickup, dropoff,
-- person (a rider) and keycard.
local FACES   = { 'car', 'van', 'truck', 'tow', 'taxi', 'bus', 'garbage', 'dumpster', 'box', 'money', 'wrench',
                  'pickup', 'dropoff', 'person', 'keycard', 'spot' }
local FILL, LINE, ICON = {}, {}, {}

for k = 0, FRAMES - 1 do FILL[k], LINE[k] = 'f' .. k, 'l' .. k end
for _, face in ipairs(FACES) do ICON[face] = 'i_' .. face end

-- A face's own name, or a common Font Awesome name for it (jobs pass 'fa-truck-pickup', 'fa-solid fa-taxi', 'bus'...).
-- Anything else draws the spot.
local FACE_OF = {
    car = 'car', ['car-side'] = 'car', ['car-rear'] = 'car', ['car-burst'] = 'car', ['car-on'] = 'car', sedan = 'car',
    van = 'van', ['van-shuttle'] = 'van', ['shuttle-van'] = 'van', ['truck-front'] = 'van', ['truck-moving'] = 'van',
    ['truck-fast'] = 'van', ['box-truck'] = 'van',
    truck = 'truck', ['pickup-truck'] = 'truck', ['truck-pickup'] = 'truck', ['truck-field'] = 'truck', ['truck-monster'] = 'truck',
    service = 'truck', ['service-truck'] = 'truck', utility = 'truck',
    tow = 'tow', ['tow-truck'] = 'tow', ['truck-tow'] = 'tow', flatbed = 'tow', ['truck-flatbed'] = 'tow', wrecker = 'tow',
    ['truck-ramp-box'] = 'tow', trailer = 'tow',
    taxi = 'taxi', cab = 'taxi', ['car-taxi-front'] = 'taxi',
    bus = 'bus', ['bus-simple'] = 'bus', ['bus-alt'] = 'bus', ['bus-front'] = 'bus', coach = 'bus',
    garbage = 'garbage', ['garbage-truck'] = 'garbage', ['truck-garbage'] = 'garbage', refuse = 'garbage',
    dumpster = 'dumpster', ['dumpster-fire'] = 'dumpster', trash = 'dumpster', ['trash-can'] = 'dumpster', recycle = 'dumpster',
    box = 'box', boxes = 'box', ['box-open'] = 'box', ['boxes-stacked'] = 'box', parcel = 'box', package = 'box',
    money = 'money', ['money-bill'] = 'money', ['money-bills'] = 'money', ['money-bill-wave'] = 'money', ['sack-dollar'] = 'money',
    vault = 'money', ['credit-card'] = 'money',
    wrench = 'wrench', screwdriver = 'wrench', ['screwdriver-wrench'] = 'wrench', toolbox = 'wrench',
    pickup = 'pickup', ['pick-up'] = 'pickup', collect = 'pickup', ['arrow-up-from-bracket'] = 'pickup', upload = 'pickup',
    ['person-arrow-up-from-line'] = 'pickup', ['hand-holding'] = 'pickup',
    dropoff = 'dropoff', ['drop-off'] = 'dropoff', deliver = 'dropoff', download = 'dropoff', ['arrow-down-to-bracket'] = 'dropoff',
    ['person-arrow-down-to-line'] = 'dropoff', ['flag-checkered'] = 'dropoff',
    person = 'person', rider = 'person', passenger = 'person', customer = 'person', user = 'person', ['user-large'] = 'person',
    ['person-walking'] = 'person', ['person-walking-luggage'] = 'person', ['street-view'] = 'person',
    keycard = 'keycard', ['key-card'] = 'keycard', ['id-badge'] = 'keycard', ['id-card'] = 'keycard', ['id-card-clip'] = 'keycard',
    ['address-card'] = 'keycard', key = 'keycard', badge = 'keycard',
    spot = 'spot', ['location-dot'] = 'spot', ['location-pin'] = 'spot', ['map-pin'] = 'spot',
}

-- Where a Font Awesome name means another face than the same short name: fa-truck is a box truck (the van).
local FA_FACE = { truck = 'van' }

-- Font Awesome's style words, never an icon.
local STYLE = { fa = true, fas = true, far = true, fab = true, fal = true, fad = true, ['fa-solid'] = true, ['fa-regular'] = true,
    ['fa-light'] = true, ['fa-thin'] = true, ['fa-duotone'] = true, ['fa-sharp'] = true, ['fa-brands'] = true }

local function faceOf(icon)
    for word in tostring(icon or ''):lower():gmatch('%S+') do
        if not STYLE[word] then
            local fa = word:find('^fa%-') ~= nil
            local name = word:gsub('^fa%-', ''):gsub('_', '-')

            return (fa and FA_FACE[name]) or FACE_OF[name] or 'spot'
        end
    end

    return 'spot'
end

local made, font = false, nil
local layouts, layoutCount = {}, 0
local forceLook = {}               -- (the offline test only) marker keys shown as looked at
local frameOrigins = 0

local function ensureTextures()
    if made then return end

    made = true

    local txd = CreateRuntimeTxd(TXD)

    for k = 0, FRAMES - 1 do
        CreateRuntimeTextureFromImage(txd, FILL[k], MEDIA .. FILL[k] .. '.png')
        CreateRuntimeTextureFromImage(txd, LINE[k], MEDIA .. LINE[k] .. '.png')
    end

    for _, face in ipairs(FACES) do CreateRuntimeTextureFromImage(txd, ICON[face], MEDIA .. ICON[face] .. '.png') end

    for _, tex in ipairs({ 'dot', 'arrow', 'font' }) do CreateRuntimeTextureFromImage(txd, tex, MEDIA .. tex .. '.png') end

    local raw = LoadResourceFile(RES, MEDIA .. 'font.json')

    font = raw and json.decode(raw) or nil

    if font then
        -- from the caps' middle down to the glyph cell's centre (atlas px), and the letter spacing
        font.dy = font.cellH * 0.5 - (font.base - font.cap * 0.5)
        font.track = font.size * 0.012
    end
end

local function clamp01(v)
    return v < 0.0 and 0.0 or v > 1.0 and 1.0 or v
end

-- The one ease there is, for opacity only (never a position).
local function fadeTo(cur, target, k, dt)
    return cur + (target - cur) * (1.0 - math.exp(-k * dt))
end

local function alphaOf(v)
    return math.floor(255 * clamp01(v) + 0.5)
end

local function origin(x, y, z)
    if frameOrigins >= ORIGIN_CAP then return false end

    frameOrigins = frameOrigins + 1
    SetDrawOrigin(x, y, z, 0)

    return true
end

-- A sprite square on screen, h tall, centred at (x, y).
local function spr(tex, x, y, h, rgb, a, rot)
    DrawSprite(TXD, tex, x, y, h / cam.aspect, h, rot or 0.0, rgb[1], rgb[2], rgb[3], a)
end

-- A string's glyphs and width (atlas px), kept (the same words are drawn every frame).
local function layout(str)
    local L = layouts[str]

    if L then return L end

    if layoutCount > 256 then layouts, layoutCount = {}, 0 end

    L = { w = 0.0 }

    local g = font.g
    local function add(cp)
        local gl = g[tostring(cp)] or g['63']

        -- Russian, Chinese and Japanese are not on the sheet: the game's own text draws those words (12-22; they read "????")
        if cp > 127 and not g[tostring(cp)] then L.other = (L.other or 0) + (cp >= 0x2E80 and 1.0 or 0.55) end

        if gl then
            -- a space only moves the pen: nothing to draw
            L[#L + 1] = (cp == 32 or cp == 160) and { 0, 0, 0, gl[4], blank = true } or gl
            L.w = L.w + gl[4] + font.track
        end
    end

    if utf8.len(str) then
        for _, cp in utf8.codes(str) do add(cp) end
    else
        for i = 1, #str do add(str:byte(i)) end
    end

    if #L > 0 then L.w = L.w - font.track end

    layouts[str] = L
    layoutCount = layoutCount + 1

    return L
end

-- How wide words are (screen width units) at em `size`.
local function wordsWidth(str, size)
    if not font or not str or str == '' then return 0.0 end

    local L = layout(str)

    if L.other then return L.other * size / cam.aspect end

    return L.w * size / font.size / cam.aspect
end

-- Words from x (their left, or their centre with `centre`), their caps' middle on y, at em `size`, from the
-- draw origin if one is set. `clean`: the letters without their soft shadow.
local function words(str, x, y, size, rgb, a, centre, clean)
    if a <= 0 or not str or str == '' then return 0.0 end

    local other = font and layout(str).other

    if not font or not DrawSpriteUv or other then
        -- no atlas, no DrawSpriteUv on this build or letters the atlas lacks: the game's own text, the closest it has
        SetTextFont(other and 0 or 4)
        SetTextScale(0.0, size * 21.0)
        SetTextColour(rgb[1], rgb[2], rgb[3], a)
        SetTextDropshadow(1, 0, 0, 0, a)
        SetTextCentre(centre == true)
        BeginTextCommandDisplayText('STRING')
        AddTextComponentSubstringPlayerName(str)
        EndTextCommandDisplayText(x, y - size * 0.55)

        return 0.0
    end

    local L = layout(str)
    local k = size / font.size
    local kx = k / cam.aspect
    local w = L.w * kx
    local pen = centre and x - w * 0.5 or x
    local v0 = clean and font.clean or 0
    local cy = y + font.dy * k
    local ch = font.cellH * k
    local aw, ah = font.aw, font.ah

    for i = 1, #L do
        local gl = L[i]

        if not gl.blank then
            DrawSpriteUv(TXD, 'font', pen + (gl[3] * 0.5 - font.pad) * kx, cy, gl[3] * kx, ch,
                gl[1] / aw, (gl[2] + v0) / ah, (gl[1] + gl[3]) / aw, (gl[2] + v0 + font.cellH) / ah,
                0.0, rgb[1], rgb[2], rgb[3], a)
        end

        pen = pen + (gl[4] + font.track) * kx
    end

    return w
end

local function distWords(m, d)
    local cfg = m.cfg

    if not cfg.distance then return '' end
    if cfg.units == 'ft' then return ('%d ft'):format(math.floor(d * 3.28084 + 0.5)) end
    if cfg.units == 'yd' then return ('%d yd'):format(math.floor(d * 1.09361 + 0.5)) end

    return ('%d m'):format(math.floor(d + 0.5))
end

local function edgeFade(sx, sy)
    local e = math.min(sx, 1.0 - sx, sy, 1.0 - sy)

    return math.max(0.0, math.min(1.0, e / 0.05))
end

-- Where a parked part goes: on the thing (at the anchor, offset ox, oy in screen units), or on the screen edge
-- in the direction of the thing. Returns inside, x, y (screen), angle (radians, screen y down). From this
-- frame's projection only; nothing is remembered.
local function edgeSpot(m, sx, sy, ox, oy)
    local asp = cam.aspect
    local mx, my = EDGE / asp, EDGE
    local dx, dy

    if sx then
        local px, py = sx + ox, sy + oy

        if px >= mx and px <= 1.0 - mx and py >= my and py <= 1.0 - my then return true, px, py, 0.0 end

        dx, dy = (px - 0.5) * asp, py - 0.5
    else
        local w = m.w
        local e = edgeAngle(w.ax, w.ay, w.az) -- behind the camera

        dx, dy = math.cos(e), math.sin(e)
    end

    local len = math.sqrt(dx * dx + dy * dy)

    if len < 1e-6 then dx, dy, len = 0.0, 1.0, 1.0 end

    dx, dy = dx / len, dy / len

    local hx, hy = 0.5 * asp - EDGE, 0.5 - EDGE
    local t = math.min(math.abs(dx) > 1e-6 and hx / math.abs(dx) or math.huge, math.abs(dy) > 1e-6 and hy / math.abs(dy) or math.huge)

    return false, 0.5 + dx * t / asp, 0.5 + dy * t, math.atan(dy, dx)
end

-- The fade every tier shares: range (its last 4 m), behind something (dimmed with walls on, gone with walls
-- off, full with walls 'through'; never for a part parked on the edge), and a short fade in when it first shows.
-- A marker given fade = false (opt-in, 12-21) never fades: whole in range, gone past it, no easing in or out.
local function shownAlpha(m, d, dt, parked)
    local wallT = 1.0
    local walls = wallsOf(m)

    if m.behind and not parked and walls ~= 'through' then wallT = walls == 'dim' and 0.62 or 0.0 end

    if m.fade == false then
        m.wallA, m.showA = wallT, 1.0

        return d <= m.range and wallT or 0.0
    end

    m.wallA = fadeTo(m.wallA or wallT, wallT, 12.0, dt)
    m.showA = fadeTo(m.showA or 0.0, 1.0, 12.0, dt)

    return clamp01((m.range - d) / 4.0) * m.wallA * m.showA
end

-- A part pinned to the world: as above, faded near the screen edge, nothing off screen.
local function pinnedAlpha(m, d, sx, sy, on, dt)
    local a = shownAlpha(m, d, dt, false)

    if not on then return 0.0 end

    return a * edgeFade(sx, sy)
end

--------------------------------------------------
-- MARK: The tiers
--------------------------------------------------
-- What eases here: the edge fade (offA, an opacity) and the morph's clock (morphT, a shape). Never a position.

local MORPH_IN  = 0.18             -- seconds, circle -> pin
local MORPH_OUT = 0.15             -- seconds, pin -> circle
local HEAD      = 0.598            -- the circle's centre, this many sprite heights above the pin's tip
local RADIUS    = 0.371            -- the circle's radius, in sprite heights (47.5 of the texture's 128 px)

-- The circle -> pin at morph frame k (0 the circle, FRAMES - 1 the pin): the fill in the accent, Go Postal's
-- ink outline, the icon. Its sprite box centred at (x, y); every frame has the circle at the same place in it.
local function morphAt(m, x, y, k, a)
    local scale = m.scale or 1.0
    local h = PIN_SIZE * scale
    local w = h / math.max(0.5, cam.aspect)

    -- a circle folds into its own middle, a pin into its tip
    y = y + PIN_SIZE * (1.0 - scale) * (0.5 - (HEAD * (1.0 - k / (FRAMES - 1))))

    DrawSprite(TXD, FILL[k], x, y, w, h, 0.0, m.rgb[1], m.rgb[2], m.rgb[3], a)
    DrawSprite(TXD, LINE[k], x, y, w, h, 0.0, 255, 255, 255, a)
    DrawSprite(TXD, ICON[m.face] or ICON.spot, x, y, w, h, 0.0, 255, 255, 255, a)
end

-- Looked at: the anchor near the middle of the screen (opens inside LOOK_IN, closes past LOOK_OUT).
local function lookAt(m, sx, sy)
    local open = false

    if forceLook[m.key] then
        open = true
    elseif sx and sx >= 0.0 and sx <= 1.0 and sy >= 0.0 and sy <= 1.0 then
        local dx, dy = (sx - 0.5) * cam.aspect, sy - 0.5

        open = math.sqrt(dx * dx + dy * dy) < (m.look and LOOK_OUT or LOOK_IN)
    end

    m.look = open

    return open
end

-- The morph's clock: linear in time toward open (1) or closed (0), smoothstepped. A shape, never a place.
local function morphStep(m, open, dt)
    local t = m.morphT or 0.0

    if open then
        t = math.min(1.0, t + dt / MORPH_IN)
    else
        t = math.max(0.0, t - dt / MORPH_OUT)
    end

    m.morphT = t

    return t * t * (3.0 - 2.0 * t)
end

local function frameOfMorph(e)
    return math.floor(e * (FRAMES - 1) + 0.5)
end

-- A low dot's reveal at the origin: a hairline grows out of the dot, then the words fade in beside it.
local function sideWords(m, a, e)
    local asp = cam.aspect
    local x0 = (DOT * 0.5 + 0.0025) / asp
    local len = 0.020 * e / asp

    DrawRect(x0 + len * 0.5, 0.0, len, 0.0042, SHADE[1], SHADE[2], SHADE[3], alphaOf(a * e * 0.45))
    DrawRect(x0 + len * 0.5, 0.0, len, 0.0017, m.rgb[1], m.rgb[2], m.rgb[3], alphaOf(a * e))

    local ta = alphaOf(a * clamp01((e - 0.4) / 0.6))

    if ta > 0 then words(m.label, x0 + (0.020 + 0.0055) / asp, 0.0, WORD, WHITE, ta) end
end

-- The pin's words, centred under its tip; a high one adds the distance in the accent.
local function tipWords(m, d, ta, withDist)
    local label = m.label or ''
    local dist = withDist and distWords(m, d) or ''
    local asp = cam.aspect
    local w1 = wordsWidth(label, WORD)
    local gap = dist ~= '' and 0.0065 / asp or 0.0
    local x = -(w1 + gap + wordsWidth(dist, SMALL)) * 0.5

    words(label, x, 0.0135, WORD, WHITE, ta)

    if dist ~= '' then words(dist, x + w1 + gap, 0.0135, SMALL, m.rgb, ta) end
end

-- On the thing, at its draw origin: the dot (low) or the circle -> pin (mid, high), and the words while looked at.
local function tierPinned(m, d, a, e)
    local w = m.w

    m.drawnAt, m.drawnA, m.drawnE = GetGameTimer(), a, e

    if not origin(w.ax, w.ay, w.az) then return end

    if m.prio == 'low' then
        spr('dot', 0.0, 0.0, DOT_S * (m.scale or 1.0), m.rgb, alphaOf(a))

        if e > 0.005 then sideWords(m, a, e) end
    else
        -- pin = true (opt-in, 12-21): the pin at rest, its tip on the anchor; looking still brings the words
        morphAt(m, 0.0, -PIN_SIZE * 0.5, frameOfMorph(m.pin and 1.0 or e), alphaOf(a))

        -- words = true (opt-in, 12-22, the work vehicle's kickoff): the words at rest too
        local ta = alphaOf(a * (m.words and 1.0 or clamp01((e - 0.4) / 0.6)))

        if ta > 0 then tipWords(m, d, ta, m.prio == 'high') end
    end

    ClearDrawOrigin()
end

local function drawTier(m, d, sx, sy, on, dt)
    if m.prio == 'high' then
        -- the circle's centre decides on or parked, so it comes off the edge exactly where it then sits
        local inside, ex, ey, ang = edgeSpot(m, sx, sy, 0.0, -PIN_SIZE * HEAD)
        local a = shownAlpha(m, d, dt, not inside)
        local e = morphStep(m, inside and lookAt(m, sx, sy), dt)

        m.offA = fadeTo(m.offA or (inside and 0.0 or 1.0), inside and 0.0 or 1.0, 14.0, dt)

        if a <= 0.004 then return end

        if inside then return tierPinned(m, d, a, e) end

        -- parked: always the circle (S679: "when its in compass mode it wont be a pin just a circle")
        local off = alphaOf(a * m.offA)

        morphAt(m, ex, ey + PIN_SIZE * (HEAD - 0.5), 0, alphaOf(a))
        spr('arrow', ex + math.cos(ang) * (PIN_SIZE * RADIUS + 0.0095) / cam.aspect, ey + math.sin(ang) * (PIN_SIZE * RADIUS + 0.0095),
            0.020, m.rgb, off, math.deg(ang) * ARROW_CW)

        -- the distance on the circle's inner side, opposite the arrow, so the two never meet on any edge
        local dist = distWords(m, d)

        if dist ~= '' then
            local c, s = math.cos(ang), math.sin(ang)
            local half = wordsWidth(dist, SMALL) * cam.aspect * 0.5
            local r = PIN_SIZE * RADIUS + 0.0070

            words(dist, ex - c * (r + half * math.abs(c)) / cam.aspect, ey - s * (r + SMALL * 0.5 * math.abs(s)), SMALL, WHITE, off, true)
        end

        return
    end

    -- low and mid: on screen only
    local a = pinnedAlpha(m, d, sx, sy, on, dt)
    local e = morphStep(m, on and lookAt(m, sx, sy), dt)

    if a <= 0.004 then return end

    tierPinned(m, d, a, e)
end

-- MARK: Leaving
-- Sag 12-23: "when that thing vanishes ... it kind of collapses on itself". A marker its script takes away while it is
-- on screen folds into itself where it last stood, in LEAVE_S: the words draw back into the dot (or the pin) first,
-- then it swells a touch and shrinks to nothing. One that shows grows out of nothing the same way (APPEAR_S).
-- Only the size and the words change, never the place. fade = false markers come and go at once, as they asked.
local LEAVE_S  = 0.34
local APPEAR_S = 0.18
local SEEN_MS  = 150               -- drawn this lately: it was on screen
local LEAVING_MAX = 8

local function ease(t)
    return t * t * (3.0 - 2.0 * t)
end

local function leave(m)
    if m.fade == false or not m.cfg.enabled or not m.drawnAt or GetGameTimer() - m.drawnAt > SEEN_MS then return end
    if (m.drawnA or 0.0) < 0.05 or #leaving >= LEAVING_MAX then return end

    local w = m.w

    leaving[#leaving + 1] = {
        w = { ax = w.ax, ay = w.ay, az = w.az }, prio = m.prio, pin = m.pin, face = m.face, label = m.label, rgb = m.rgb,
        cfg = m.cfg, a = m.drawnA, e = m.words and 1.0 or m.drawnE or 0.0, scale = 1.0, t = 0.0,
    }

    m.drawnAt = nil
end

local function drawLeaving(dt, me)
    for i = #leaving, 1, -1 do
        local g = leaving[i]

        g.t = g.t + dt / LEAVE_S

        if g.t >= 1.0 then
            table.remove(leaving, i)
        else
            local w = g.w
            local _, _, on = project(w.ax, w.ay, w.az)

            if on then
                local t = g.t
                local e = g.e * (1.0 - ease(clamp01(t / 0.45)))

                -- a touch bigger as the words come home, then down to nothing
                g.scale = t < 0.35 and 1.0 + 0.14 * ease(t / 0.35) or 1.14 * (1.0 - ease((t - 0.35) / 0.65))

                local dx, dy, dz = w.ax - me.x, w.ay - me.y, w.az - me.z

                tierPinned(g, math.sqrt(dx * dx + dy * dy + dz * dz), g.a * clamp01((1.0 - t) / 0.25), e)
            end
        end
    end
end

-- MARK: end of the tiers

--------------------------------------------------
-- MARK: The loop
--------------------------------------------------

-- A marker given a priority `untilNear` him: he is there (or in it), so it goes back to the one it had.
local function reached(m)
    m.prio = m.restPrio or 'mid'
    m.opts.priority, m.opts.untilNear = m.prio, nil
    m.restPrio, m.untilNear = nil, nil

    TriggerEvent('gg_lib:markers:reached', m.owner, m.id)
end

local function live()
    if #leaving > 0 then return true end

    for _, m in pairs(markers) do
        if m.cfg.enabled then return true end
    end

    return false
end

local function loop()
    if running and not sleeping then return end

    gen = gen + 1
    running, sleeping = true, false

    local thread = gen

    CreateThread(function()
        local last = GetGameTimer()

        while live() do
            local now = GetGameTimer()
            local dt = math.min(0.1, math.max(0.001, (now - last) / 1000.0))

            last = now

            updateCam()

            local ped = PlayerPedId()
            local me = GetEntityCoords(ped)
            local inside = GetVehiclePedIsIn(ped, false)
            local sleep = 500

            frameOrigins = 0

            for _, m in pairs(markers) do
                if m.cfg.enabled then
                    if m.hideInside and inside ~= 0 and inside == m.entity then
                        -- he sits in it: it folds away, nothing drawn, and it comes back when he gets out
                        leave(m)
                        m.showA, m.morphT, m.look, m.offA, m.growT = 0.0, 0.0, false, nil, nil

                        if m.untilNear then reached(m) end
                        if sleep > INSIDE_MS then sleep = INSIDE_MS end
                    elseif resolve(m) then
                        local w = m.w
                        local dx, dy, dz = w.ax - me.x, w.ay - me.y, w.az - me.z
                        local d = math.sqrt(dx * dx + dy * dy + dz * dz)

                        if m.untilNear and d <= m.untilNear then reached(m) end

                        local out = d - m.range

                        if out > 0 then
                            -- out of range: sleep until it could be in range (closing at 60 m/s)
                            local ms = math.floor(out * 1000 / 60.0)

                            if ms < sleep then sleep = ms end
                        else
                            sleep = 0

                            -- seen through things: no new line of sight probe (one still out is collected)
                            if m.ray or wallsOf(m) ~= 'through' then probe(m, now, ped, inside) end

                            -- projected (for the edge, the look and the fades) and drawn in this same pass
                            local sx, sy, on = project(w.ax, w.ay, w.az)

                            if on then calibrate(w.ax, w.ay, w.az, sx, sy) end

                            if m.fade ~= false then
                                m.growT = math.min(1.0, (m.growT or 0.0) + dt / APPEAR_S)
                                m.scale = ease(m.growT)
                            else
                                m.scale = 1.0
                            end

                            drawTier(m, d, sx, sy, on, dt)
                        end
                    else
                        -- what it marked is gone from the world
                        leave(m)
                    end
                end
            end

            if #leaving > 0 then
                sleep = 0
                drawLeaving(dt, me)
            end

            if sleep > 0 then sleeping = true end

            Wait(sleep)

            -- a fresh thread took over while this one slept
            if gen ~= thread then return end

            sleeping = false
        end

        running = false
    end)
end

--------------------------------------------------
-- MARK: API (exports; gg.markers in modules/markers/client.lua)
--------------------------------------------------

local function vec(v)
    if type(v) == 'vector3' or type(v) == 'table' then
        local x, y, z = tonumber(v.x or v[1]), tonumber(v.y or v[2]), tonumber(v.z or v[3])

        if x and y and z then return vector3(x + 0.0, y + 0.0, z + 0.0) end
    end

    return nil
end

local function keyOf(res, id)
    return res .. ':' .. tostring(id)
end

-- Takes a marker's options (a copy kept for update). Its eased opacity and morph carry on unless it now marks
-- something else.
local function apply(m, o, before)
    local entity = tonumber(o.entity)

    entity = entity and entity ~= 0 and math.floor(entity) or nil

    -- nothing to mark: the marker stays as it was
    if not entity and not vec(o.coords) then return false end

    if entity ~= m.entity then m.w, m.dims, m.ray, m.behind, m.showA, m.morphT, m.look, m.offA, m.growT = {}, nil, nil, nil, nil, nil, nil, nil, nil end

    m.entity = entity
    m.coords = not entity and vec(o.coords) or nil
    m.prio       = PRIO[o.priority] and o.priority or 'mid'
    m.icon       = o.icon
    m.face       = faceOf(o.icon)
    m.label      = o.label ~= nil and tostring(o.label) or nil
    m.bone       = type(o.bone) == 'string' and o.bone or nil
    m.offset     = vec(o.offset)
    m.lift       = tonumber(o.lift)
    m.range      = (tonumber(o.range) or DEFAULT_RANGE) + 0.0
    m.hideInside = o.hideInside == true and m.entity ~= nil
    -- opt-in looks (12-21, the electrician); without them a marker is as before
    m.pin        = o.pin == true
    m.words      = o.words == true
    m.walls      = nil -- its script's setting
    m.fade       = o.fade ~= false

    if o.walls == 'through' then
        m.walls = 'through'
    elseif o.walls == 'dim' or o.walls == true then
        m.walls = true
    elseif o.walls == 'hide' or o.walls == false then
        m.walls = false
    end
    m.ownAccent  = parseAccent(o.accent)
    m.rgb        = m.ownAccent or parseAccent(m.cfg.accent) or { 63, 163, 209 }

    -- a priority for a while: back to the one it had once he is within untilNear metres (or in it)
    local near = tonumber(o.untilNear)

    if near and near > 0 then
        if not m.untilNear then m.restPrio = before or 'mid' end

        m.untilNear = near + 0.0
    else
        m.untilNear, m.restPrio = nil, nil
    end

    return true
end

local function add(res, opts)
    if type(opts) ~= 'table' then return nil end

    local cfg = ownerOf(res)
    local id = opts.id

    if id == nil then
        cfg.seq = cfg.seq + 1
        id = 'mk' .. cfg.seq
    end

    id = tostring(id)

    local key = keyOf(res, id)
    local m = markers[key] or { key = key, id = id, owner = res, cfg = cfg, w = {} }
    local o = {}

    for k, v in pairs(opts) do o[k] = v end

    o.id = nil

    if not apply(m, o, m.prio) then return nil end

    m.opts = o
    markers[key] = m

    ensureTextures()

    if cfg.enabled then loop() end

    return id
end

local function update(res, id, fields)
    local m = markers[keyOf(res, id)]

    if not m or type(fields) ~= 'table' then return false end

    local o = {}

    for k, v in pairs(m.opts) do o[k] = v end
    for k, v in pairs(fields) do o[k] = v end

    -- what it marks: the one just given
    if fields.entity ~= nil and fields.entity ~= false then o.coords = nil end
    if fields.coords ~= nil and fields.coords ~= false then o.entity = nil end

    for k, v in pairs(o) do if v == false and k ~= 'hideInside' and k ~= 'walls' and k ~= 'fade' then o[k] = nil end end

    -- untilNear goes with the priority it was given with: a new priority alone ends it
    if fields.priority ~= nil and fields.untilNear == nil then o.untilNear = nil end

    local before = m.prio

    if not apply(m, o, before) then return false end

    m.opts = o

    if m.cfg.enabled then loop() end

    return true
end

local function remove(res, id)
    local key = keyOf(res, id)

    local m = markers[key]

    if not m then return false end

    markers[key] = nil
    leave(m)

    if #leaving > 0 then loop() end

    return true
end

local function clear(res)
    for key, m in pairs(markers) do
        if m.owner == res then markers[key] = nil end
    end

    return true
end

local function set(res, key, value)
    local cfg = ownerOf(res)

    if key == 'walls' and value == 'through' then
        cfg.walls = 'through'
    elseif key == 'enabled' or key == 'walls' or key == 'distance' then
        cfg[key] = value ~= false and value ~= nil
    elseif key == 'units' then
        if not UNITS[value] then return false end

        cfg.units = value
    elseif key == 'accent' then
        if not parseAccent(value) then return false end

        cfg.accent = value

        for _, m in pairs(markers) do
            if m.owner == res and not m.ownAccent then m.rgb = parseAccent(value) end
        end
    else
        return false
    end

    if key == 'enabled' and cfg.enabled and next(markers) then loop() end

    return true
end

local function caller()
    return GetInvokingResource() or RES
end

exports('ggMarkerAdd', function(opts) return add(caller(), opts) end)
exports('ggMarkerUpdate', function(id, fields) return update(caller(), id, fields) end)
exports('ggMarkerRemove', function(id) return remove(caller(), id) end)
exports('ggMarkerClear', function() return clear(caller()) end)
exports('ggMarkerHas', function(id) return markers[keyOf(caller(), id)] ~= nil end)
exports('ggMarkerSet', function(key, value) return set(caller(), key, value) end)
exports('ggMarkerGet', function(key) return ownerOf(caller())[key] end)

-- A script that stops takes its markers with it.
AddEventHandler('onResourceStop', function(name)
    if name == RES then return end

    clear(name)
    owners[name] = nil
end)

-- for the offline test only (tools/markers.test.lua sets GGMarkersTest before it loads this file)
if GGMarkersTest then GGMarkersTest.internal = {
    markers = markers, owners = owners, cam = cam, corr = corr, forceLook = forceLook, edgeSpot = edgeSpot,
    origins = function() return frameOrigins end, originCap = ORIGIN_CAP, faceOf = faceOf, faces = FACES,
    morph = { frames = FRAMES, inS = MORPH_IN, outS = MORPH_OUT, head = HEAD, radius = RADIUS, pin = PIN_SIZE, edge = EDGE },
    isRunning = function() return running end,
} end
