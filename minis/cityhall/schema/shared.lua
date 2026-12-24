--------------------------------------------------
-- MARK: Shared
--------------------------------------------------

cfg = cfg or {}
cfg.settings = cfg.settings or {}

schema = schema or {}

schema.ACCENT_COLOR = "rgb(40, 180, 90)"
schema.ACCENT_HEX   = "#28b45a"

function schema.copy(value)
    if type(value) ~= "table" then return value end

    local out = {}
    for key, entry in pairs(value) do out[key] = schema.copy(entry) end

    return out
end

function schema.toVector(point)
    return vector4(point.x + 0.0, point.y + 0.0, point.z + 0.0, (point.heading or 0.0) + 0.0)
end

--- The color its app wears: every GG script's, unless the owner gave each its own.
function schema.accent()
    if settings.generic.get("theme.apply_to_all") == false then return cfg.settings.ui_theme.primary_color end

    return settings.generic.get("theme.primary_color") or cfg.settings.ui_theme.primary_color
end

--------------------------------------------------
-- MARK: Script Identity
--------------------------------------------------

settings.script({
    label    = "City Hall",
    short    = "City Hall",
    icon     = "fa-landmark",
    category = "mini_scripts",
    order    = 900,
})

settings.group("general",  { label = "General",         icon = "fa-sliders",       help = "Turn City Hall on, and choose how players reach it." })
settings.group("listings", { label = "Jobs and Places", icon = "fa-map-location-dot", help = "Every job and place City Hall lists. Your GG jobs list themselves." })
settings.group("clerks",   { label = "Clerks",          icon = "fa-user-tie",      help = "Where players find someone to talk to about a job." })
