
gg.display = gg.display or {}

local RESOURCE = GetCurrentResourceName()

-- A notice on one player's screen (or everyone's with -1), drawn by this script's own client
-- side, so it goes through the same provider and both shapes work:
--   gg.display.notify(src, { title, description, type, duration })
--   gg.display.notify(src, { title, msg, status, timeout })
--   gg.display.notify(src, "Saved", "success", 4000)
function gg.display.notify(target, data, kind, duration)
    local id = tonumber(target)

    if not id then
        print(("^3[gg.display] %s: notify needs a player id first, got %s^7"):format(RESOURCE, tostring(target)))
        return
    end

    if data == nil then return end

    TriggerClientEvent(RESOURCE .. ":client:notify", math.floor(id), data, kind, duration)
end

gg.display.webhook = function(webhook, payload)
    if type(webhook) ~= "string" or webhook == "" then return end
    if type(payload) ~= "table" then return end

    local resourceName = GetCurrentResourceName()

    local embed = {
        {
            ["color"] = payload.color or 16777215,
            ["title"] = "**" .. (payload.title or "No Title") .. "**",
            ["description"] = payload.description or "",
            ["footer"] = {
                ["text"] = (payload.footer or "Event Log") .. " • " .. resourceName,
            },
            ["timestamp"] = os.date("!%Y-%m-%dT%H:%M:%SZ")
        }
    }

    local body = {
        username = payload.username or ("Logger • " .. resourceName),
        avatar_url = payload.avatar_url,
        embeds = embed
    }

    PerformHttpRequest(webhook, function(err, text, headers)
        if err ~= 200 and err ~= 204 then
            print(("[^1ERROR^7] Webhook from %s failed. Code: %s | Message: %s")
                :format(resourceName, tostring(err), tostring(text)))
        end
    end, 'POST', json.encode(body), { ["Content-Type"] = "application/json" })
end
