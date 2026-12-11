gg.ui = gg.ui or {}

--------------------------------------------------
-- MARK: Esc never opens the pause menu
--------------------------------------------------

-- While this resource's UI, menu or camera view is open, Esc and the pause key go to it and not to
-- the pause menu, and after it closes too, until Esc is let go and 400 ms more: a page lets go of
-- the focus when Esc goes down, and the game opens the pause menu when the key comes back up.
--
--   gg.ui.escGuard(true[, key])   hold, once per key (default "default"): holding twice is one hold
--   gg.ui.escGuard(false[, key])  let go; the pause menu stays shut until Esc is up and 400 ms more
--   gg.ui.holdPause(ms)           keep it shut for ms (default 400, at most 5000), e.g. after an Esc close
--   gg.ui.escHeld()               true while any GG surface holds it
--
-- Holds this resource leaves on go when it stops. gg.nui.toggle holds and lets go by itself.

local function ready()
    return GetResourceState("gg_lib") == "started"
end

gg.ui.escGuard = function(on, key)
    if not ready() then return false end

    local ok, done = pcall(function() return exports.gg_lib:escGuard(on and true or false, key) end)

    return ok and done == true
end

gg.ui.holdPause = function(ms)
    if not ready() then return false end

    local ok, done = pcall(function() return exports.gg_lib:holdPause(ms) end)

    return ok and done == true
end

gg.ui.escHeld = function()
    if not ready() then return false end

    local ok, held = pcall(function() return exports.gg_lib:escHeld() end)

    return ok and held == true
end
