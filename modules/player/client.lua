gg.player = gg.player or {}

gg.player.teleport = function(coord)
    local ped = PlayerPedId()
    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do
        Wait(0)
    end
    RequestCollisionAtCoord(coord.x, coord.y, coord.z)
    SetEntityCoords(ped, coord.x, coord.y, coord.z, false, false, false, true)
    SetEntityHeading(ped, coord.w)
    while not HasCollisionLoadedAroundEntity(ped) do
        Wait(0)
    end
    DoScreenFadeIn(500)
end

local TabletProp
gg.player.ToggleTablet = function(toggle)
    if toggle then
        if not DoesEntityExist(TabletProp) then
            local PlayerPed =  PlayerPedId()
            local PlayerCoords = GetEntityCoords(PlayerPed)
            gg.util.loadAnimDict("amb@code_human_in_bus_passenger_idles@female@tablet@idle_a")
            TaskPlayAnim(PlayerPed, 'amb@code_human_in_bus_passenger_idles@female@tablet@idle_a', 'idle_a', 2.0, 2.0, -1, 51, 0, false, false, false)
            TabletProp = CreateObject(GetHashKey("prop_cs_tablet"), PlayerCoords.x, PlayerCoords.y, PlayerCoords.z,  true,  true, true)
            AttachEntityToEntity(TabletProp, PlayerPed, GetPedBoneIndex(PlayerPed, 28422), -0.05, 0.0, 0.0, 0.0, 0.0, 0.0, true, true, false, true, 1, true)
        end
    else
        ClearPedTasks(PlayerPedId())
        if DoesEntityExist(TabletProp) then
            DeleteEntity(TabletProp)
        end
    end

    return true
end

local CLOTHING = {
  componentIds = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 },
  propIds = { 0, 1, 2, 6, 7 },

  modelMale = joaat('mp_m_freemode_01'),
  modelFemale = joaat('mp_f_freemode_01'),

  componentKeyToId = {
    face = 0,
    mask = 1,
    hair = 2,
    arms = 3,
    pants = 4,
    bag = 5,
    shoes = 6,
    accessory = 7,
    undershirt = 8,
    kevlar = 9,
    badge = 10,
    jacket = 11,
  },

  propKeyToId = {
    hat = 0,
    glasses = 1,
    ear = 2,
    watch = 6,
    bracelet = 7,
  },

  state = {
    isApplied = false,
    cachedComponents = {},
    cachedProps = {},
  }
}

gg.player.setClothing = function(cfgClothing)
  local ped = PlayerPedId()
  local state = CLOTHING.state

  local function isMale()
    local model = GetEntityModel(ped)
    if model == CLOTHING.modelMale then return true end
    if model == CLOTHING.modelFemale then return false end
    return IsPedMale(ped)
  end

  local function getValues(entry)
    if not entry then return nil, nil end
    local drawable = entry.drawable
    if drawable == nil then drawable = entry.drawableId end
    local texture = entry.texture
    if texture == nil then texture = entry.textureId end
    return drawable, texture
  end

  local function cacheCurrent()
    local components = {}
    for i = 1, #CLOTHING.componentIds do
      local id = CLOTHING.componentIds[i]
      components[id] = {
        id = id,
        drawable = GetPedDrawableVariation(ped, id),
        texture = GetPedTextureVariation(ped, id),
      }
    end

    local props = {}
    for i = 1, #CLOTHING.propIds do
      local id = CLOTHING.propIds[i]
      props[id] = {
        id = id,
        drawable = GetPedPropIndex(ped, id),
        texture = GetPedPropTextureIndex(ped, id),
      }
    end

    state.cachedComponents = components
    state.cachedProps = props
  end

  local function restoreCached()
    local components = state.cachedComponents
    if components and next(components) then
      for _, v in pairs(components) do
        SetPedComponentVariation(ped, v.id, v.drawable, v.texture, 0)
      end
    end

    local props = state.cachedProps
    if props and next(props) then
      for _, v in pairs(props) do
        if v.drawable == nil or v.drawable < 0 then
          ClearPedProp(ped, v.id)
        else
          SetPedPropIndex(ped, v.id, v.drawable, v.texture or 0, true)
        end
      end
    end
  end

  local function applyComponents(components)
    if not components or not next(components) then return end

    for key, componentId in pairs(CLOTHING.componentKeyToId) do
      if not componentId then goto _ end
      local entry = components[key] or components[componentId] or components[tostring(componentId)]
      local drawable, texture = getValues(entry)
      if drawable ~= nil and texture ~= nil then
        SetPedComponentVariation(ped, componentId, drawable, texture, 0)
      end
      ::_::
    end
  end

  local function applyProps(props)
    if not props or not next(props) then return end

    for key, propId in pairs(CLOTHING.propKeyToId) do
      if not propId then goto _ end
      
      local entry = props[key] or props[propId] or props[tostring(propId)]
      local drawable, texture = getValues(entry)

      if drawable ~= nil then
        if drawable < 0 then
          ClearPedProp(ped, propId)
        else
          SetPedPropIndex(ped, propId, drawable, texture or 0, true)
        end
      end
      
      ::_::
    end
  end

  if state.isApplied then
    restoreCached()
    state.isApplied = false
    state.cachedComponents = {}
    state.cachedProps = {}
    return
  end

  local outfit = cfgClothing and (isMale() and cfgClothing.male or cfgClothing.female)
  if not outfit then return end

  state.isApplied = true
  cacheCurrent()
  applyComponents(outfit.components)
  applyProps(outfit.props)
end

-- MARK: Staged change
-- gg.player.changeOutfit: the uniform goes on piece by piece, each with the clip that fits it (Sag 12-19: "when you put
-- on clothes, there was a little bit more of like an animation ... like it kind of goes up and then down. So like when
-- you take them off, it takes off shirt, like pants. Just make it look a little bit more seamless for all jobs"). On,
-- from the feet up: shoes (crouched), trousers, then the torso, undershirt, arms and what is worn on them, then the
-- head. Off, from the top down: head, torso, trousers, shoes. A stage with nothing to change is left out. The clips are
-- GTA's own clothing changes (the shoes crouch, the trousers bend, the shirt and tie, the mask).
--
--   local started, ms = gg.player.changeOutfit(cfgClothing, { done = function(on) end })
--
-- Toggles exactly as gg.player.setClothing does (one record for both): on when off, back to what the player wore when
-- on. It runs in its own thread and answers at once with how long it takes; `done(on)` runs at the end. opts.ms: the
-- caller plays its own clip of that length and the pieces are spread across it (gg_lib plays none). opts.ped: the ped
-- (the player's by default). False when there is nothing to put on for this ped.
-- The flags: the shoes crouch with the whole body (0); the rest moves the arms only (48: upper body, the player can turn),
-- as the clothing menus that ship these clips play them.
local OUTFIT_STAGES = {
  { components = { 6 },                     props = {},          dict = "random@domestic",           clip = "pickup_low",         flag = 0,  ms = 1500, at = 0.55 },
  { components = { 4 },                     props = {},          dict = "re@construction",           clip = "out_of_breath",      flag = 48, ms = 1200, at = 0.5 },
  { components = { 8, 11, 3, 9, 10, 7, 5 }, props = { 6, 7 },    dict = "clothingtie",               clip = "try_tie_negative_a", flag = 48, ms = 1200, at = 0.45 },
  { components = { 1, 0, 2 },               props = { 0, 1, 2 }, dict = "mp_masks@standard_car@ds@", clip = "put_on_mask",        flag = 48, ms = 800,  at = 0.6 },
}

local KEY_OF_COMPONENT, KEY_OF_PROP = {}, {}

for key, id in pairs(CLOTHING.componentKeyToId) do KEY_OF_COMPONENT[id] = key end
for key, id in pairs(CLOTHING.propKeyToId) do KEY_OF_PROP[id] = key end

local function outfitValues(entry)
  if type(entry) ~= "table" then return nil, nil end

  local drawable = entry.drawable
  if drawable == nil then drawable = entry.drawableId end

  local texture = entry.texture
  if texture == nil then texture = entry.textureId end

  return tonumber(drawable), tonumber(texture)
end

local function outfitFor(ped, cfgClothing)
  if type(cfgClothing) ~= "table" then return nil end

  local model = GetEntityModel(ped)
  local male

  if model == CLOTHING.modelMale then
    male = true
  elseif model == CLOTHING.modelFemale then
    male = false
  else
    male = IsPedMale(ped)
  end

  -- Never the other one: a male ped with no male outfit gets nothing, not the female one.
  local outfit

  if male then outfit = cfgClothing.male else outfit = cfgClothing.female end

  return type(outfit) == "table" and outfit or nil
end

local function entryOf(list, key, id)
  if type(list) ~= "table" then return nil end

  return list[key] or list[id] or list[tostring(id)]
end

-- What one stage changes: { kind = "component"|"prop", id, drawable, texture } for every piece that differs from now.
local function stageChanges(ped, stage, outfit, cached)
  local out = {}

  for _, id in ipairs(stage.components) do
    local drawable, texture

    if outfit then
      drawable, texture = outfitValues(entryOf(outfit.components, KEY_OF_COMPONENT[id], id))
    elseif cached[id] then
      drawable, texture = cached[id].drawable, cached[id].texture
    end

    if drawable ~= nil and texture ~= nil
      and (GetPedDrawableVariation(ped, id) ~= drawable or GetPedTextureVariation(ped, id) ~= texture) then
      out[#out + 1] = { kind = "component", id = id, drawable = drawable, texture = texture }
    end
  end

  for _, id in ipairs(stage.props) do
    local drawable, texture

    if outfit then
      drawable, texture = outfitValues(entryOf(outfit.props, KEY_OF_PROP[id], id))
    elseif cached.props and cached.props[id] then
      drawable, texture = cached.props[id].drawable, cached.props[id].texture
    end

    if drawable ~= nil then
      local now = GetPedPropIndex(ped, id)
      local clear = drawable < 0

      if (clear and now >= 0) or (not clear and (now ~= drawable or GetPedPropTextureIndex(ped, id) ~= (texture or 0))) then
        out[#out + 1] = { kind = "prop", id = id, drawable = drawable, texture = texture or 0 }
      end
    end
  end

  return out
end

local function wear(ped, pieces)
  for _, piece in ipairs(pieces) do
    if piece.kind == "component" then
      SetPedComponentVariation(ped, piece.id, piece.drawable, piece.texture, 0)
    elseif piece.drawable < 0 then
      ClearPedProp(ped, piece.id)
    else
      SetPedPropIndex(ped, piece.id, piece.drawable, piece.texture, true)
    end
  end
end

local function snapshot(ped)
  local components, props = {}, {}

  for _, id in ipairs(CLOTHING.componentIds) do
    components[id] = { id = id, drawable = GetPedDrawableVariation(ped, id), texture = GetPedTextureVariation(ped, id) }
  end

  for _, id in ipairs(CLOTHING.propIds) do
    props[id] = { id = id, drawable = GetPedPropIndex(ped, id), texture = GetPedPropTextureIndex(ped, id) }
  end

  return components, props
end

-- The stages of the next change, in order, each with what it changes; and whether it puts the outfit on.
local function planChange(ped, cfgClothing)
  local state = CLOTHING.state
  local on = not state.isApplied
  local outfit = on and outfitFor(ped, cfgClothing) or nil

  if on and not outfit then return nil end

  local cached = {}

  if not on then
    for id, entry in pairs(state.cachedComponents or {}) do cached[id] = entry end

    cached.props = state.cachedProps or {}
  end

  local plan = {}

  for index = 1, #OUTFIT_STAGES do
    local stage = OUTFIT_STAGES[on and index or (#OUTFIT_STAGES - index + 1)]
    local pieces = stageChanges(ped, stage, outfit, cached)

    if #pieces > 0 then plan[#plan + 1] = { stage = stage, pieces = pieces } end
  end

  return plan, on
end

local function playStage(ped, stage, ms)
  if not DoesAnimDictExist(stage.dict) or not gg.util.loadAnimDict(stage.dict) then return false end

  TaskPlayAnim(ped, stage.dict, stage.clip, 4.0, -4.0, ms, stage.flag, 0.0, false, false, false)

  return true
end

--- How long the next gg.player.changeOutfit takes (ms), or nil when there is nothing to put on for this ped.
gg.player.changeOutfitMs = function(cfgClothing, opts)
  opts = type(opts) == "table" and opts or {}

  local plan = planChange(opts.ped or PlayerPedId(), cfgClothing)

  if not plan then return nil end
  if opts.ms then return math.max(0, math.floor(tonumber(opts.ms) or 0)) end

  local total = 0

  for _, step in ipairs(plan) do total = total + step.stage.ms end

  return total
end

gg.player.changeOutfit = function(cfgClothing, opts)
  opts = type(opts) == "table" and opts or {}

  local ped = opts.ped or PlayerPedId()
  local state = CLOTHING.state
  local plan, on = planChange(ped, cfgClothing)

  if not plan then return false end

  -- With the caller's own clip, the stages share its length; else each plays its own.
  local spread = tonumber(opts.ms)
  local slice = spread and #plan > 0 and math.floor(spread / #plan) or nil
  local total = 0

  for _, step in ipairs(plan) do total = total + (slice or step.stage.ms) end

  if spread then total = math.max(total, math.floor(spread)) end

  -- The clips start loading now, so the first stage does not wait on them.
  if not slice then
    for _, step in ipairs(plan) do
      if DoesAnimDictExist(step.stage.dict) then RequestAnimDict(step.stage.dict) end
    end
  end

  -- One record with setClothing: on, what the player wore is kept first.
  if on then
    state.isApplied = true
    state.cachedComponents, state.cachedProps = snapshot(ped)
  end

  CreateThread(function()
    local played = {}

    for _, step in ipairs(plan) do
      local ms = slice or step.stage.ms

      if not slice and playStage(ped, step.stage, ms) then played[#played + 1] = step.stage end

      local at = math.floor(ms * (slice and 0.5 or step.stage.at))

      Wait(at)

      pcall(wear, ped, step.pieces)

      Wait(ms - at)
    end

    if slice and total > slice * #plan then Wait(total - slice * #plan) end

    for _, stage in ipairs(played) do
      StopAnimTask(ped, stage.dict, stage.clip, 2.0)
      RemoveAnimDict(stage.dict)
    end

    if not on then
      state.isApplied = false
      state.cachedComponents = {}
      state.cachedProps = {}
    end

    if opts.done then pcall(opts.done, on) end
  end)

  return true, total
end
