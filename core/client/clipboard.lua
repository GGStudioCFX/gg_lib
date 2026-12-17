-- Copies text to the player's clipboard through gg_lib's page, so a script needs no page
-- of its own for it. Text only, capped so a bad call cannot flood the page.

local LIMIT = 4096

exports("ggClipboard", function(text)
    if type(text) == "number" then text = tostring(text) end
    if type(text) ~= "string" or text == "" then return false end

    -- Cut on a whole character, never inside one.
    if #text > LIMIT then
        local stop = LIMIT

        while stop > 0 do
            local byte = text:byte(stop + 1)

            if not byte or byte < 0x80 or byte >= 0xC0 then break end

            stop = stop - 1
        end

        text = text:sub(1, stop)
    end

    SendNUIMessage({ action = "gg_clipboard", data = { text = text } })

    return true
end)
