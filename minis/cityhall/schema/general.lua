--------------------------------------------------
-- MARK: General
--------------------------------------------------

local ON = { path = "settings.general.enabled", equals = true }

settings.define("settings.general.enabled", {
    group   = "general",
    label   = "Use City Hall",
    help    = "Off, there is no app, no clerk and no blips, and players load nothing. Takes effect at once, no restart.",
    type    = "boolean",
    default = false,
})

settings.define("settings.general.app", {
    group   = "general",
    label   = "Open It On",
    help    = "Puts the City Hall app on the phone or tablet script this server runs. None leaves the clerk only.",
    type    = "enum",
    view    = "buttons",
    options = {
        { value = "phone",  label = "Phone" },
        { value = "tablet", label = "Tablet" },
        { value = "both",   label = "Both" },
        { value = "none",   label = "None" },
    },
    default = "both",
    depends = ON,
})

settings.define("settings.general.apply_in_app", {
    group   = "general",
    label   = "Apply in the App",
    help    = "Off, the app still shows every job, and players go to a clerk to take one.",
    type    = "boolean",
    default = true,
    depends = ON,
})

settings.define("settings.general.clerks", {
    group   = "general",
    label   = "Spawn Clerks",
    help    = "The people under Clerks, who open the side menu when a player talks to them. Off also removes their blips.",
    type    = "boolean",
    default = true,
    depends = ON,
})

settings.define("settings.general.gg_jobs", {
    group   = "general",
    label   = "List GG Jobs Automatically",
    help    = "Every running GG job adds itself with its own name, icon, color and location. Move a depot in that job and it moves here too.",
    type    = "boolean",
    default = true,
    depends = ON,
})

settings.define("settings.general.job_cooldown", {
    group   = "general",
    label   = "Wait Between Job Changes",
    help    = "How long a player waits before taking or quitting another job here.",
    type    = "number",
    min     = 0,
    max     = 3600,
    step    = 5,
    suffix  = "s",
    default = 30,
    depends = ON,
})

settings.define("settings.general.quit_job", {
    group   = "general",
    label   = "Players Can Quit Here",
    help    = "They are given the job below.",
    type    = "boolean",
    default = true,
    depends = ON,
})

settings.define("settings.general.unemployed_job", {
    group      = "general",
    label      = "Unemployed Job",
    help       = "The framework job of a player who quits, at its first rank.",
    type       = "string",
    max_length = 64,
    default    = "unemployed",
    depends    = ON,
    validate   = function(value)
        if value == "" or value:find("%s") then return false, "needs a job name with no spaces" end
        return true
    end,
})

settings.define("settings.ui_theme.primary_color", {
    group   = "general",
    label   = "Accent Color",
    help    = "Used while Apply Theme to All UIs is off.",
    type    = "color",
    default = schema.ACCENT_COLOR,
    hidden  = function() return settings.generic.get("theme.apply_to_all") ~= false end,
})
