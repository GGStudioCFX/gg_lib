--------------------------------------------------
-- MARK: Live settings between admins
--------------------------------------------------

-- Sag, 2026-12-12: "whenever things are being edited, it syncs with all clients that are admins that could be on
-- there. Just so like two admins can't break it or change the same thing."
--
-- Every save and reset of a GG script's settings lands here from the script's own store (modules/settings/server.lua,
-- tellStudio), whoever made it: /ggsettings, the World Editor, a restore, a reset. Then, at once:
--   * every admin with /ggsettings open who may see that script is told (core/client/editor.lua -> the page's
--     applyRemoteChange): his page takes the new values, and a setting he has an unsaved edit of keeps his edit on
--     screen, marked with who saved it, and his Save is refused until he undoes it and sees theirs;
--   * every World Editor open on that job redraws those lists (GGWorldEditor.changed).
-- The admin who made the change is left out of both: his own page has it already.
--
-- Backstops that were already there: a list someone holds in the World Editor refuses a /ggsettings save, and a page
-- older than the script's revision is refused by the store ("settings changed since this page was opened").

local function nameOf(actor)
    if type(actor) ~= "string" or actor == "" then return nil end

    return actor:match("^(.-) %(") or actor
end

AddEventHandler("gg_lib:settings:changed", function(resource, paths, revision, actor)
    if type(resource) ~= "string" or type(paths) ~= "table" then return end

    local list = {}

    for _, path in ipairs(paths) do
        if type(path) == "string" then list[#list + 1] = path end
    end

    if #list == 0 then return end

    actor = type(actor) == "string" and actor or nil

    local message = { resource = resource, paths = list, revision = tonumber(revision), by = nameOf(actor) }
    local watchers = GG_PRESENCE and GG_PRESENCE.watchers and GG_PRESENCE.watchers() or {}

    for _, player in ipairs(watchers) do
        if GetPlayerName(player) ~= nil and Admins.canView(player, resource) == true and (actor == nil or Admins.actor(player) ~= actor) then
            TriggerClientEvent("gg_lib:settings:changed", player, message)
        end
    end

    if GGWorldEditor and GGWorldEditor.changed then
        local ok, err = pcall(GGWorldEditor.changed, resource, list, actor)

        if not ok then print(("^1[gg_lib] World Editor: could not pass on a change to %s: %s^0"):format(resource, tostring(err))) end
    end
end)
