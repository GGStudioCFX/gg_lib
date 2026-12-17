local payout = gg.payout

-- MARK: Client: the table and the hand-over
--
-- Everything on the table is local to the worker's own game: the table and the pay on it
-- are client-only objects, because only the worker it belongs to sees their own pay. The
-- worker's own moves are ordinary scripted anims, so the players around see them.
-- A job calls gg.payout.setup once, gg.payout.table(id, coords) for every table depot,
-- gg.payout.ped(id, ped, scene) when it spawns a depot ped on ped pay (he holds the pay
-- while it is owed), and gg.payout.fromPed(id, ped, scene) from that ped's Collect Pay target.

local RESOURCE = GetCurrentResourceName()

local RENDER_IN  = 45.0
local RENDER_OUT = 55.0

-- The grab, newest first: a one-hand grab at waist height (Drug Wars, build 2802), then the
-- base game's take-from-a-hand for older builds. take = when the hand closes on the pay,
-- stash = when it goes into the pocket, length = when the worker is free again.
local GRABS = {
    { dict = "anim@scripted@player@freemode@gen_grab@male@", clip = "med_rh", take = 0.55, stash = 1.05, length = 1.45 },
    { dict = "mp_common", clip = "givetake1_b", take = 0.45, stash = 1.0, length = 1.5 },
}

local GIVE = payout.GIVE
local HOLD = payout.HOLD

-- Carrying the case or the bag off: the right fingers close on the handle, the arm hangs.
-- The dict's only clip is hold_cellphone (it was "static" before 1.0.32, which does not
-- exist, so the carry pose never played).
local CARRY = {
    dict     = "missheistdocksprep1hold_cellphone",
    clip     = "hold_cellphone",
    seconds  = 60,
    distance = 40.0,
}

local HAND_BONE = 28422 -- PH_R_Hand: what a bundle or an envelope is held by

-- Where the worker stands to take the pay: this far out from the table's nearest edge.
local STAND_OFF = 0.42

local options = {}
local state = {
    owed     = { money = 0, experience = 0, count = 0 },
    busy     = false,
    carrying = nil,
}
local points = {}

--------------------------------------------------
-- MARK: Helpers
--------------------------------------------------

local function exists(model)
    return IsModelInCdimage(joaat(model))
end

-- The newest table this build has.
local function tableDef()
    for _, def in ipairs(payout.TABLES) do
        if exists(def.model) then return def end
    end
end

-- A pile's model on this build, and how far it is lifted onto the top.
local function pileModel(pile)
    if exists(pile.model) then return pile.model, pile.lift end

    local fallback = pile.fallback

    if fallback and exists(fallback.model) then return fallback.model, fallback.lift end
end

local function spawn(model, at, heading, solid)
    if not exists(model) or not gg.util.loadModel(model) then return nil end

    local hash = joaat(model)
    local object = CreateObject(hash, at.x + 0.0, at.y + 0.0, at.z + 0.0, false, false, false)

    SetModelAsNoLongerNeeded(hash)

    if not object or object == 0 then return nil end

    SetEntityHeading(object, (heading or 0.0) + 0.0)
    FreezeEntityPosition(object, true)

    if not solid then SetEntityCollision(object, false, false) end

    return object
end

local function remove(object)
    if object and DoesEntityExist(object) then
        DetachEntity(object, false, false)
        DeleteObject(object)
    end
end

local function grabClip()
    for _, grab in ipairs(GRABS) do
        if DoesAnimDictExist(grab.dict) and gg.util.loadAnimDict(grab.dict) then return grab end
    end
end

local function caseFrom()
    local value = type(options.caseFrom) == "function" and options.caseFrom() or options.caseFrom

    return math.max(1, math.floor(tonumber(value) or 5000))
end

-- The pay from which the ped holds a money bag (nil: a third of caseFrom).
local function bagFrom()
    local value = type(options.bagFrom) == "function" and options.bagFrom() or options.bagFrom

    return tonumber(value)
end

local function owesSomething()
    return payout.owes(state.owed)
end

local function canCollect()
    if state.busy or state.carrying then return false end
    if not owesSomething() then return false end
    if type(options.canCollect) == "function" and not options.canCollect() then return false end

    return true
end

local function refuse(code)
    if type(options.refused) == "function" then pcall(options.refused, code) end
end

local function collected(result)
    if type(options.collected) == "function" then pcall(options.collected, result) end
end

local function attach(object, ped, bone, offset, rotation)
    FreezeEntityPosition(object, false)
    SetEntityCollision(object, false, false)

    offset = offset or { 0.0, 0.0, 0.0 }
    rotation = rotation or { 0.0, 0.0, 0.0 }

    AttachEntityToEntity(object, ped, GetPedBoneIndex(ped, bone or HAND_BONE),
        offset[1], offset[2], offset[3], rotation[1], rotation[2], rotation[3],
        true, true, false, false, 2, true)
end

local function holdInHand(ped, model, bone, offset, rotation)
    local object = spawn(model, GetEntityCoords(ped), 0.0, false)
    if not object then return nil end

    attach(object, ped, bone, offset, rotation)

    return object
end

--------------------------------------------------
-- MARK: Carrying the case off
--------------------------------------------------

local function stow()
    local carry = state.carrying
    if not carry then return end

    state.carrying = nil

    remove(carry.object)

    local ped = PlayerPedId()

    if IsEntityPlayingAnim(ped, CARRY.dict, CARRY.clip, 3) then StopAnimTask(ped, CARRY.dict, CARRY.clip, 2.0) end
end

-- The case or the bag stays in hand until the worker drives off, walks away or the time is up.
-- `object` is the one the ped handed over (already on the worker's hand); without it the
-- case is made in the hand.
local function carryCase(from, object, kind)
    stow()

    local ped = PlayerPedId()
    local hand = payout.HAND[kind or "case"] or payout.HAND.case

    object = object or holdInHand(ped, hand.model, hand.bone, hand.offset, hand.rotation)

    if not object then return end

    local animated = gg.util.loadAnimDict(CARRY.dict)

    if animated then TaskPlayAnim(ped, CARRY.dict, CARRY.clip, 4.0, -4.0, -1, 49, 0, false, false, false) end

    local carry = { object = object, from = from, started = GetGameTimer() }

    state.carrying = carry

    CreateThread(function()
        while state.carrying == carry do
            Wait(250)

            local me = PlayerPedId()
            local done = IsPedInAnyVehicle(me, true)
                or IsEntityDead(me)
                or IsPedSwimming(me)
                or GetGameTimer() - carry.started > CARRY.seconds * 1000
                or #(GetEntityCoords(me) - carry.from) > CARRY.distance
                or not DoesEntityExist(carry.object)

            if done then
                stow()
            elseif animated and not IsEntityPlayingAnim(me, CARRY.dict, CARRY.clip, 3) and not IsPedRagdoll(me) then
                TaskPlayAnim(me, CARRY.dict, CARRY.clip, 4.0, -4.0, -1, 49, 0, false, false, false)
            end
        end
    end)
end

--------------------------------------------------
-- MARK: The table
--------------------------------------------------

local function clearCash(point)
    for _, object in ipairs(point.cash) do remove(object) end

    point.cash = {}
end

-- One pile for every finished job not yet collected. Only what changed is touched.
local function render(point)
    if not point.table or not DoesEntityExist(point.table) or point.frozen then return end

    point.rendering = (point.rendering or 0) + 1

    local mine = point.rendering
    local want = payout.piles(state.owed)

    while #point.cash > want do
        remove(table.remove(point.cash))
    end

    local heading = GetEntityHeading(point.table)
    local top = point.def.top

    for index = #point.cash + 1, want do
        local pile = payout.PILES[index]
        local model, lift = pileModel(pile)
        local object = nil

        if model then
            local at = GetOffsetFromEntityInWorldCoords(point.table, pile.x, pile.y, top + lift)

            object = spawn(model, at, heading + pile.heading, false)
        end

        -- The pay or the table may have changed while the model loaded.
        if point.rendering ~= mine or not point.table then
            remove(object)

            return
        end

        -- A pile this build has no model for keeps its place, so the next one stays put.
        point.cash[#point.cash + 1] = object or false
    end
end

local collectAtTable

local function build(point)
    point.building = (point.building or 0) + 1

    local mine = point.building
    local def = tableDef()

    if not def then return end

    local at = point.coords
    local object = spawn(def.model, at, at.w, true)

    if point.building ~= mine or not point.active then
        remove(object)

        return
    end

    if not object then return end

    -- Settled onto whatever is under it, so a table placed a little high or low stands.
    FreezeEntityPosition(object, false)
    PlaceObjectOnGroundProperly(object)
    FreezeEntityPosition(object, true)

    point.def = def
    point.table = object
    point.cash = {}

    local centre = GetOffsetFromEntityInWorldCoords(object, 0.0, 0.0, def.top)

    point.zone = gg.target.addBoxZone({
        name     = ("%s_payout_%s"):format(RESOURCE, tostring(point.id)),
        coords   = vector3(centre.x, centre.y, centre.z + 0.15),
        size     = vector3(def.width, def.depth, 0.6),
        rotation = at.w,
        options  = {
            {
                name        = ("%s_payout_%s"):format(RESOURCE, tostring(point.id)),
                icon        = options.icon or "fas fa-sack-dollar",
                label       = options.label or "Collect Pay",
                distance    = tonumber(options.reach) or 2.0,
                canInteract = canCollect,
                onSelect    = function() collectAtTable(point) end,
            },
        },
    })

    render(point)
end

local function teardown(point)
    point.building = (point.building or 0) + 1
    point.rendering = (point.rendering or 0) + 1

    if point.zone then gg.target.removeZone(point.zone) end

    clearCash(point)
    remove(point.table)

    point.zone, point.table = nil, nil
end

--------------------------------------------------
-- MARK: Collecting at the table
--------------------------------------------------

-- The spot at the table's nearest edge the worker reaches from, and the heading that faces it.
local function markOf(point, from)
    local object = point.table
    local def = point.def
    local here = GetOffsetFromEntityGivenWorldCoords(object, from.x, from.y, from.z)
    local halfX, halfY = def.width * 0.5, def.depth * 0.5
    local heading = GetEntityHeading(object)
    local x, y, facing

    if math.abs(here.x) / halfX > math.abs(here.y) / halfY then
        local side = here.x >= 0 and 1 or -1

        x = side * (halfX + STAND_OFF)
        y = math.max(-halfY + 0.2, math.min(halfY - 0.2, here.y))
        facing = heading + 90.0 * side
    else
        local side = here.y >= 0 and 1 or -1

        x = math.max(-halfX + 0.2, math.min(halfX - 0.2, here.x))
        y = side * (halfY + STAND_OFF)
        facing = side > 0 and heading + 180.0 or heading
    end

    return GetOffsetFromEntityInWorldCoords(object, x, y, 0.0), facing % 360.0
end

-- The worker steps up to the table's nearest edge, takes the pay in one grab and pockets it.
collectAtTable = function(point)
    if not canCollect() or not point.table then return end

    state.busy = true

    local ped = PlayerPedId()
    local mark, heading = markOf(point, GetEntityCoords(ped))

    SetCurrentPedWeapon(ped, joaat("WEAPON_UNARMED"), true)

    if #(GetEntityCoords(ped).xy - mark.xy) > 0.25 then
        TaskGoStraightToCoord(ped, mark.x, mark.y, mark.z, 1.0, 2500, heading, 0.1)

        local deadline = GetGameTimer() + 2500

        while GetGameTimer() < deadline and #(GetEntityCoords(ped).xy - mark.xy) > 0.2 do Wait(50) end
    end

    TaskAchieveHeading(ped, heading, 500)
    Wait(500)

    -- Held as it is: the server's new total (nothing owed) can arrive before its answer, and
    -- the pay leaves the table with the hand, not before.
    point.frozen = true

    local result = gg.callback.await(("%s:payout:collect"):format(RESOURCE), point.id)

    if type(result) ~= "table" or not result.ok then
        point.frozen = false
        state.busy = false
        ClearPedTasks(ped)
        render(point)
        refuse(type(result) == "table" and result.error or "failed")

        return
    end

    local grab = grabClip()
    local take = grab and grab.take or 0.3
    local stash = grab and grab.stash or 0.8
    local length = grab and grab.length or 1.0

    if grab then TaskPlayAnim(ped, grab.dict, grab.clip, 4.0, -4.0, -1, 0, 0, false, false, false) end

    Wait(math.floor(take * 1000))

    clearCash(point)

    local held = holdInHand(ped, payout.PARTS.bundle, HAND_BONE, { 0.04, 0.0, -0.02 }, { -90.0, 0.0, 0.0 })

    Wait(math.floor((stash - take) * 1000))

    remove(held)

    Wait(math.floor((length - stash) * 1000))

    if grab then StopAnimTask(ped, grab.dict, grab.clip, 2.0) end

    point.frozen = false

    render(point)

    state.busy = false

    collected(result)
end

--------------------------------------------------
-- MARK: The depot ped holds the pay
--------------------------------------------------

-- A job registers its depot ped (gg.payout.ped) when it spawns it. While pay is owed and the
-- worker comes within HOLD_IN, the ped leaves his scenario and takes it out: the envelope from
-- his pocket, or the money bag / briefcase picked up from beside him (it waits on the ground
-- from GROUND_IN). He looks at the worker and turns to face them. When the worker leaves, is
-- paid or nothing is owed, he puts it away and goes back to his scenario. Everything here is
-- local to the worker's own game: only they see their own pay.

local peds = {}
local holdLoop = false

local function alive(entry)
    return peds[entry.id] == entry and DoesEntityExist(entry.ped)
end

-- Waits until `seconds` after `started` (a game timer), so clip times do not drift.
local function since(started, seconds)
    local left = started + math.floor(seconds * 1000) - GetGameTimer()

    if left > 0 then Wait(left) end
end

local function play(ped, clip, flag, blend)
    if not clip or not gg.util.loadAnimDict(clip.dict) then return false end

    TaskPlayAnim(ped, clip.dict, clip.clip, blend or 4.0, -4.0, -1, flag or clip.flag or 0, 0, false, false, false)

    return true
end

local function stopClip(ped, clip)
    if clip and IsEntityPlayingAnim(ped, clip.dict, clip.clip, 3) then StopAnimTask(ped, clip.dict, clip.clip, 2.0) end
end

-- A point x metres to the right and y forward of `origin` facing `heading`, at its height.
local function offsetFrom(origin, heading, x, y)
    local r = math.rad(heading)
    local c, s = math.cos(r), math.sin(r)

    return vector3(origin.x + x * c - y * s, origin.y + x * s + y * c, origin.z)
end

local function headingTo(from, to)
    return GetHeadingFromVector_2d(to.x - from.x, to.y - from.y)
end

local function angleOff(a, b)
    local d = math.abs((a - b) % 360.0)

    return d > 180.0 and 360.0 - d or d
end

local function dropObject(entry)
    remove(entry.object)

    entry.object, entry.objectKind, entry.inHand = nil, nil, false
end

-- A bag or case set on its spot beside the ped, from where he stands in his scenario.
local function setOnGround(entry, object, kind)
    local hand = payout.HAND[kind]
    local spot = offsetFrom(entry.home, entry.heading, hand.ground.x, hand.ground.y)

    DetachEntity(object, false, false)
    SetEntityCollision(object, false, false)
    SetEntityCoordsNoOffset(object, spot.x, spot.y, spot.z - 0.5, false, false, false)
    SetEntityHeading(object, entry.heading + 0.0)
    FreezeEntityPosition(object, false)
    PlaceObjectOnGroundProperly(object)
    FreezeEntityPosition(object, true)
end

-- The bag or case waiting on the ground for `kind`, made when it is not there yet.
local function groundObject(entry, kind)
    if entry.object and entry.objectKind == kind and DoesEntityExist(entry.object) then return entry.object end

    dropObject(entry)

    local object = spawn(payout.HAND[kind].model, entry.home, entry.heading, false)

    if not object then return nil end

    -- The model loaded while something else set one out, or the ped went.
    if not alive(entry) or entry.object then
        remove(object)

        return entry.object
    end

    entry.object, entry.objectKind, entry.inHand = object, kind, false

    setOnGround(entry, object, kind)

    return object
end

local function leaveScene(entry)
    local ped = entry.ped

    if IsPedUsingAnyScenario(ped) then
        -- The scenario's own exit plays; a hand-over never starts mid-exit.
        ClearPedTasks(ped)

        local deadline = GetGameTimer() + 3000

        while alive(entry) and IsPedUsingAnyScenario(ped) and GetGameTimer() < deadline do Wait(100) end
    end

    entry.inScene = false
end

-- A depot ped is frozen in place; he is let go only for the turn.
local function turnTo(entry, heading, target)
    local ped = entry.ped

    if angleOff(GetEntityHeading(ped), heading) < 10.0 then return end

    FreezeEntityPosition(ped, false)

    if target then
        TaskTurnPedToFaceEntity(ped, target, 1500)
    else
        TaskAchieveHeading(ped, heading, 1500)
    end

    local deadline = GetGameTimer() + 1500

    while alive(entry) and GetGameTimer() < deadline and angleOff(GetEntityHeading(ped), heading) > 8.0 do Wait(50) end

    if alive(entry) then FreezeEntityPosition(ped, true) end
end

-- The hold loop is upper body only; a turn or a bump can end it, so it is played again.
local function keepHolding(entry)
    local hand = payout.HAND[entry.kind]

    if hand and not IsEntityPlayingAnim(entry.ped, hand.hold.dict, hand.hold.clip, 3) and not IsPedRagdoll(entry.ped) then
        play(entry.ped, hand.hold, hand.hold.flag, 2.0)
    end
end

-- The ped takes `kind` out and holds it. False when he could not (no model, the ped went).
local function takeOut(entry, kind)
    local ped, hand = entry.ped, payout.HAND[kind]

    if not hand then return false end

    gg.util.loadAnimDict(hand.out.dict)
    gg.util.loadAnimDict(hand.hold.dict)

    leaveScene(entry)

    if not alive(entry) then return false end

    if hand.ground then
        -- Picked up where it waits: he faces his own heading for the reach to land on it.
        turnTo(entry, entry.heading)

        local object = groundObject(entry, kind)

        if not object or not alive(entry) then return false end

        play(ped, hand.out, 0)

        local started = GetGameTimer()

        since(started, hand.out.attach)

        if not alive(entry) or entry.object ~= object then return false end

        attach(object, ped, hand.bone, hand.offset, hand.rotation)
        entry.inHand = true

        since(started, hand.out.length)
    else
        -- A bag left on the ground from a bigger pay goes.
        dropObject(entry)

        if not gg.util.loadModel(hand.model) then return false end

        play(ped, hand.out, 0)

        local started = GetGameTimer()

        since(started, hand.out.attach)

        if not alive(entry) then return false end

        local object = holdInHand(ped, hand.model, hand.bone, hand.offset, hand.rotation)

        if not object then return false end

        if not alive(entry) then
            remove(object)

            return false
        end

        entry.object, entry.objectKind, entry.inHand = object, kind, true

        since(started, hand.out.length)
    end

    if not alive(entry) then return false end

    entry.kind = kind

    play(ped, hand.hold, hand.hold.flag)
    TaskLookAtEntity(ped, PlayerPedId(), -1, 2048, 3)

    return true
end

-- The ped puts what he holds away: the envelope back in his pocket, the bag or case back on
-- its spot (it stays there while the worker is within GROUND_OUT).
local function putAway(entry)
    local ped, hand = entry.ped, payout.HAND[entry.kind]

    TaskClearLookAt(ped)

    if not hand then
        entry.kind = nil

        return
    end

    if hand.ground then turnTo(entry, entry.heading) end

    if not alive(entry) then return end

    stopClip(ped, hand.hold)
    play(ped, hand.away, 0)

    local started = GetGameTimer()

    since(started, hand.away.release)

    if not alive(entry) then return end

    if entry.object and DoesEntityExist(entry.object) then
        if hand.ground then
            setOnGround(entry, entry.object, entry.kind)
            entry.inHand = false
        else
            dropObject(entry)
        end
    end

    since(started, hand.away.length)

    entry.kind = nil
end

local function backToScene(entry)
    TaskClearLookAt(entry.ped)
    turnTo(entry, entry.heading)

    if not alive(entry) then return end

    if entry.scene and entry.scene ~= "" then TaskStartScenarioInPlace(entry.ped, entry.scene, 0, true) end

    entry.inScene = true
end

-- One thread per ped at a time walks him from what he holds to what he should hold.
local function settle(entry)
    if entry.moving or entry.giving then return end

    entry.moving = true

    CreateThread(function()
        while alive(entry) and not entry.giving and entry.want ~= entry.kind do
            if entry.kind then
                putAway(entry)
            elseif not takeOut(entry, entry.want) then
                -- No model or clip on this build: try again in a while, not every beat.
                entry.retryAt = GetGameTimer() + 10000

                break
            end
        end

        if alive(entry) and not entry.giving and not entry.kind and not entry.inScene then backToScene(entry) end

        entry.moving = false
    end)
end

local function holdTick()
    local me = PlayerPedId()
    local here = GetEntityCoords(me)
    local free = canCollect()
    local owes = free and owesSomething()
    local cf, bf = caseFrom(), bagFrom()
    local now = GetGameTimer()

    for id, entry in pairs(peds) do
        if not DoesEntityExist(entry.ped) then
            payout.removePed(id)
        elseif not entry.giving then
            local at = GetEntityCoords(entry.ped)
            local distance = #(here - at)

            entry.want = free and payout.holdWant(state.owed, distance, entry.kind, cf, bf) or nil

            -- The bag or case waits on the ground while the worker is near and it is theirs to take.
            if not entry.moving and not entry.inHand then
                local kind = owes and payout.pick(state.owed.money, cf, bf) or nil
                local ground = kind and payout.HAND[kind].ground
                local limit = entry.object and HOLD.GROUND_OUT or HOLD.GROUND_IN

                if ground and distance <= limit then
                    groundObject(entry, kind)
                elseif entry.object then
                    dropObject(entry)
                end
            end

            if entry.kind and not entry.moving then
                keepHolding(entry)

                local facing = headingTo(at, here)

                if distance <= HOLD.FACE_IN and now >= (entry.turnAt or 0)
                    and angleOff(GetEntityHeading(entry.ped), facing) > HOLD.FACE_ANGLE then
                    entry.turnAt = now + 2000
                    entry.moving = true

                    CreateThread(function()
                        turnTo(entry, facing, me)
                        entry.moving = false
                    end)
                end
            end

            if entry.want ~= entry.kind and now >= (entry.retryAt or 0) then settle(entry) end
        end
    end
end

-- One loop for every depot ped, only while one is registered.
local function startHoldLoop()
    if holdLoop then return end

    holdLoop = true

    CreateThread(function()
        while next(peds) do
            holdTick()
            Wait(500)
        end

        holdLoop = false
    end)
end

local function register(id, ped, scene)
    local entry = peds[id]

    if entry and entry.ped == ped then
        if scene and scene ~= "" then entry.scene = scene end

        return entry
    end

    if entry then payout.removePed(id) end

    entry = {
        id      = id,
        ped     = ped,
        scene   = scene,
        home    = GetEntityCoords(ped),
        heading = GetEntityHeading(ped),
        inScene = true,
        inHand  = false,
    }

    peds[id] = entry

    startHoldLoop()

    return entry
end

--- Registers a depot ped that holds the pay while it is owed (call when the job spawns it).
---@param id number the pay point (the depot)
---@param ped number the depot ped (a local ped the job made, frozen in place)
---@param scene string|nil the scenario he stands in
function payout.ped(id, ped, scene)
    if not ped or not DoesEntityExist(ped) then return false end

    register(id, ped, scene)

    return true
end

--- Takes a depot ped off the hold (the job deletes him, or the depot is not on ped pay).
function payout.removePed(id)
    local entry = peds[id]
    if not entry then return end

    peds[id] = nil

    remove(entry.object)

    if DoesEntityExist(entry.ped) and (entry.kind or not entry.inScene) then
        stopClip(entry.ped, entry.kind and payout.HAND[entry.kind].hold)
        TaskClearLookAt(entry.ped)
        FreezeEntityPosition(entry.ped, true)

        if entry.scene and entry.scene ~= "" then TaskStartScenarioInPlace(entry.ped, entry.scene, 0, true) end
    end
end

--- What a depot ped holds now: "envelope", "bag", "case" or nil.
function payout.held(id)
    local entry = peds[id]

    return entry and entry.kind or nil
end

--------------------------------------------------
-- MARK: The depot ped hands it over
--------------------------------------------------

-- The hand-over ends: the worker is free, a refusal is told, the ped keeps holding.
local function giveDone(entry, code)
    entry.giving = false
    state.busy = false

    if code then refuse(code) end
end

--- Collects at a depot ped (his Collect Pay target). He holds the pay out; the worker steps to
--- the hand-over mark in front of him and both play the paired give and take: the envelope goes
--- in the worker's pocket, the bag or case stays in their hand.
---@param id number the pay point (the depot)
---@param ped number the depot ped (a local ped the job made)
---@param scene string|nil the scenario he goes back to
function payout.fromPed(id, ped, scene)
    if not canCollect() then
        if not owesSomething() then refuse("nothing_owed") end

        return
    end

    if not ped or not DoesEntityExist(ped) then return end

    local entry = register(id, ped, scene)

    state.busy = true
    entry.giving = true

    local me = PlayerPedId()
    local kind = payout.pick(state.owed.money, caseFrom(), bagFrom())
    local hand = payout.HAND[kind]

    gg.util.loadAnimDict(GIVE.dict)
    TaskTurnPedToFaceEntity(me, ped, 1000)

    -- A take-out, put-away or turn in flight finishes first.
    local deadline = GetGameTimer() + 8000

    while entry.moving and GetGameTimer() < deadline do Wait(50) end

    -- He holds the right pay out: the worker came straight to him, or the amount changed.
    if entry.kind ~= kind then
        if entry.kind then putAway(entry) end

        if not alive(entry) or not takeOut(entry, kind) then return giveDone(entry, "failed") end
    end

    if not alive(entry) then return giveDone(entry, "failed") end

    turnTo(entry, headingTo(GetEntityCoords(ped), GetEntityCoords(me)), me)
    keepHolding(entry)

    -- The worker steps onto the hand-over mark, facing him.
    local pedAt, pedHeading = GetEntityCoords(ped), GetEntityHeading(ped)
    local mark = offsetFrom(pedAt, pedHeading, GIVE.right, GIVE.forward)
    local facing = (pedHeading + 180.0) % 360.0

    SetCurrentPedWeapon(me, joaat("WEAPON_UNARMED"), true)

    if #(GetEntityCoords(me).xy - mark.xy) > 0.12 then
        TaskGoStraightToCoord(me, mark.x, mark.y, mark.z, 1.0, 3000, facing, 0.1)

        local walk = GetGameTimer() + 3000

        while GetGameTimer() < walk and #(GetEntityCoords(me).xy - mark.xy) > 0.12 do Wait(50) end
    end

    TaskAchieveHeading(me, facing, 600)
    Wait(600)

    if #(GetEntityCoords(me).xy - mark.xy) > HOLD.MARK then
        ClearPedTasks(me)

        return giveDone(entry, "too_far")
    end

    -- The ledger is cleared before anything is paid and put back if paying fails.
    local result, code = gg.callback.await(("%s:payout:collect"):format(RESOURCE), id)

    if type(result) ~= "table" or not result.ok then
        ClearPedTasks(me)

        return giveDone(entry, type(result) == "table" and result.error or (code == "busy" and "busy" or "failed"))
    end

    -- Both clips in the same frame; at the take frame the pay changes hands.
    local object = entry.object

    TaskPlayAnim(ped, GIVE.dict, GIVE.giver, 8.0, -8.0, -1, 0, 0, false, false, false)
    TaskPlayAnim(me, GIVE.dict, GIVE.taker, 8.0, -8.0, -1, 0, 0, false, false, false)

    local started = GetGameTimer()

    since(started, GIVE.take)

    entry.object, entry.objectKind, entry.inHand, entry.kind = nil, nil, false, nil

    local held = object

    if held and DoesEntityExist(held) then
        DetachEntity(held, false, false)
        attach(held, me, hand.bone, hand.offset, hand.rotation)
    else
        held = holdInHand(me, hand.model, hand.bone, hand.offset, hand.rotation)
    end

    PlaySoundFromEntity(-1, GIVE.sound.name, me, GIVE.sound.set, false, 0)

    since(started, GIVE.pocket)

    if hand.pocket then
        -- The envelope goes in the worker's pocket as their hand gets there.
        play(me, hand.pocket, 48)

        local pocketed = GetGameTimer()

        since(pocketed, hand.pocket.hide)
        remove(held)
        since(pocketed, hand.pocket.stop)
        stopClip(me, hand.pocket)
    else
        carryCase(GetEntityCoords(me), held, kind)
    end

    -- His clip ends; he goes back to his scenario.
    since(started, GIVE.length)

    entry.inScene = false
    entry.want = nil

    giveDone(entry)

    if alive(entry) then settle(entry) end

    collected(result)
end

--------------------------------------------------
-- MARK: API
--------------------------------------------------

--- Sets the job's pay table up. Call once.
---@param opts table
---   label      string     the target label (in the server's language)
---   icon       string     the target icon (default "fas fa-sack-dollar")
---   reach      number     target distance (default 2.0)
---   caseFrom   number|function  the pay from which the depot ped hands over the briefcase
---   bagFrom    number|function  the pay from which he hands over a money bag (default a third of caseFrom)
---   canCollect function() -> boolean   extra checks (not on a route, hands free)
---   collected  function(result)        after a collection: the job's notice or panel
---   refused    function(code)          not_ready, nothing_owed, too_far, busy, failed
---   changed    function(owed)          the total changed
function payout.setup(opts)
    options = type(opts) == "table" and opts or {}

    CreateThread(function()
        local owed = gg.callback.await(("%s:payout:owed"):format(RESOURCE))

        if type(owed) == "table" then payout.setOwed(owed) end
    end)
end

--- Adds or moves a pay table. `coords` is a vector4 on the ground.
function payout.table(id, coords)
    local point = points[id]

    if point then
        if point.active then teardown(point) end

        point.active = false
        point.coords = coords

        return
    end

    points[id] = { id = id, coords = coords, active = false, cash = {} }
end

--- Takes a pay table away.
function payout.removeTable(id)
    local point = points[id]
    if not point then return end

    point.active = false
    teardown(point)
    points[id] = nil
end

--- Takes every pay table away (a job rebuilding its depots).
function payout.clearTables()
    for id in pairs(points) do payout.removeTable(id) end
end

--- Collects at a pay table, as its target does, when the worker is within reach of it.
--- Returns whether the collection started.
function payout.collect(id)
    local point = points[id]

    if not point or not point.table or not canCollect() then return false end

    local reach = (tonumber(options.reach) or 2.0) + math.max(point.def.width, point.def.depth) * 0.5

    if #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(point.table)) > reach then return false end

    CreateThread(function() collectAtTable(point) end)

    return true
end

--- What the worker is owed: { money, experience, count }.
function payout.owed()
    return state.owed
end

--- Whether a collection is playing or the case is still in hand.
function payout.busy()
    return state.busy or state.carrying ~= nil
end

function payout.setOwed(owed)
    state.owed = {
        money      = math.max(0, math.floor(tonumber(owed and owed.money) or 0)),
        experience = math.max(0, math.floor(tonumber(owed and owed.experience) or 0)),
        count      = math.max(0, math.floor(tonumber(owed and owed.count) or 0)),
    }

    for _, point in pairs(points) do
        if point.active and point.table then CreateThread(function() render(point) end) end
    end

    if type(options.changed) == "function" then pcall(options.changed, state.owed) end
end

RegisterNetEvent(("%s:payout:owed"):format(RESOURCE), function(owed)
    payout.setOwed(owed)
end)

-- One loop for every table: build it as the worker comes near, take it down as they go.
CreateThread(function()
    while true do
        local here = GetEntityCoords(PlayerPedId())
        local any = false

        for _, point in pairs(points) do
            any = true

            local distance = #(here - point.coords.xyz)

            if not point.active and distance < RENDER_IN then
                point.active = true
                CreateThread(function() build(point) end)
            elseif point.active and distance > RENDER_OUT and not state.busy then
                point.active = false
                teardown(point)
            end
        end

        Wait(any and 750 or 2000)
    end
end)

AddEventHandler("onResourceStop", function(resource)
    if resource ~= RESOURCE then return end

    stow()

    for _, point in pairs(points) do teardown(point) end

    for id in pairs(peds) do payout.removePed(id) end
end)
