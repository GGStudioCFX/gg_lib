-- CodeM Dispatch V2 (BLVCK), resource codem-dispatchv2. One client export,
-- CustomAlert, from CodeM's Events & Exports page:
-- https://codem.gitbook.io/codem-documentation/blvck/essentials/dispatch-v2/events-and-exports
-- duration is in seconds (3 to 120), blip.length in minutes, priority is true/false
-- (the red priority card), jobs are job names. Not run against the real resource.

gg.dispatch = gg.dispatch or {}

local function seconds(ms)
    if type(ms) ~= "number" then return nil end

    return math.max(3, math.min(120, math.floor(ms / 1000 + 0.5)))
end

-- CodeM reads 'fas fa-gun' and bare names; gg scripts also send 'fa-solid fa-paw'.
local function iconOf(icon)
    if type(icon) ~= "string" or icon == "" then return nil end

    return (icon:gsub("^fa%-solid%s+", "fas "):gsub("^fa%-regular%s+", "far "))
end

gg.dispatch.alert = function(data)
    data = data or {}

    local coords = data.coords or GetEntityCoords(PlayerPedId())
    local blip   = data.blipData or {}
    local jobs   = data.jobs or data.job or { "police" }

    if type(jobs) == "string" then jobs = { jobs } end

    local ok, err = pcall(function()
        exports["codem-dispatchv2"]:CustomAlert({
            code     = data.code or "10-80",
            message  = data.message or "No message provided",
            coords   = vector3(coords.x, coords.y, coords.z),
            street   = true,
            jobs     = jobs,
            icon     = iconOf(data.icon),
            priority = data.priority == 1,
            duration = seconds(data.time),
            blip     = {
                sprite = blip.sprite,
                color  = blip.color,
                scale  = blip.scale,
                radius = blip.radius,
                flash  = blip.flash,
                length = type(blip.length) == "number" and (blip.length / 60000) or nil,
            },
        })
    end)

    if not ok then
        print(("^1[gg_lib] codem-dispatchv2:CustomAlert() threw. That is codem-dispatchv2's code, not gg_lib's: %s^0"):format(tostring(err)))
    end

    return ok
end
