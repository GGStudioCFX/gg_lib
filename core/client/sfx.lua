-- A short recording of gg_lib's own, by name (web/src/lib/sfx.ts), heard by this player only. A module asks from the job
-- it runs in, so it comes as a local event.
AddEventHandler("gg_lib:sfx", function(name)
    if type(name) ~= "string" then return end

    SendNUIMessage({ action = "sfx:play", data = { NAME = name } })
end)
