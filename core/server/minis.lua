-- Mini scripts, server side (core/shared/minis.lua). Every one gets its /ggsettings page, on or off, so the
-- owner has a switch to turn. Off, that page is all there is: no loop runs, and no player loads anything.

CreateThread(function()
    Wait(0)

    for _, folder in ipairs(GGMinis.FOLDERS) do
        local def, why = GGMinis.define(folder)

        if not def then
            print(("^1[gg_lib] The mini script '%s' did not load: %s^0"):format(folder, tostring(why)))
        elseif GGMinis.isTaken(def.id) then
            print(("[gg_lib] %s runs as its own script, so the one in gg_lib stays off"):format(def.id))
        else
            -- Its bridges (framework, inventory) load once it is on.
            def.meta.gg_lib_mode = "later"

            local ok, err = GGMinis.run(def, "server", {
                MySQL = MySQL,
                SetMiniScript = function(on)
                    on = on == true

                    if GlobalState[GGMinis.key(def.id)] ~= on then GlobalState[GGMinis.key(def.id)] = on end
                end,
            })

            if not ok then
                GlobalState[GGMinis.key(def.id)] = false
                print(("^1[gg_lib] The mini script %s did not load: %s^0"):format(def.id, tostring(err)))
            end
        end
    end
end)
