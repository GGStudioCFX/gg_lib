--------------------------------------------------
-- MARK: Jobs and Places
--------------------------------------------------

-- A GG job needs no row: it reports its own name, company, color, badge and location to gg_lib (gg.jobs.register),
-- and City Hall lists it while it runs. A row here is another job or place, or the owner's own word on a GG job.

-- The GG jobs that are out. One that is not here is never listed; a new job joins in the update it ships with.
schema.GG_JOBS = {
    { value = "",                  label = "Not a GG Job" },
    { value = "gg_taxijob",        label = "Taxi Job" },
    { value = "gg_busjob",         label = "Bus Job" },
    { value = "gg_garbagejob",     label = "Garbage Job" },
    { value = "gg_towjob",         label = "Tow Job" },
    { value = "gg_gopostal",       label = "Postal Job" },
    { value = "gg_gruppejob",      label = "Gruppe 6" },
    { value = "gg_electricianjob", label = "Electrician Job" },
    { value = "gg_hunting",        label = "Hunting" },
}

schema.RELEASED = {}

for _, job in ipairs(schema.GG_JOBS) do
    if job.value ~= "" then schema.RELEASED[job.value] = true end
end

-- The framework's own jobs, read by the server when the page opens (server/jobs.lua).
local function jobOptions()
    local options = { { value = "", label = "None" } }

    for _, job in ipairs(schema.frameworkJobs and schema.frameworkJobs() or {}) do
        options[#options + 1] = { value = job.name, label = ("%s (%s)"):format(job.label, job.name) }
    end

    return options
end

local columns = {
    { key = "id", label = "Id", type = "string", hidden = true },
    settings.column.label(),
    { key = "enabled", label = "Listed", type = "boolean", section = "listing", help = "Off hides it from the app and the clerks without deleting it." },
    { key = "in_jobs", label = "Show in the Jobs Tab", type = "boolean", section = "listing", help = "Off keeps it on the map only." },
    { key = "icon",  label = "Icon",  type = "icon",  section = "listing", auto = false, when = { resource = "" } },
    { key = "color", label = "Color", type = "color", section = "listing", when = { resource = "" } },
    { key = "description", label = "Description", type = "string", max_length = 220, section = "listing", help = "A line or two about it. Empty on a GG job keeps that job's own." },
    { key = "job", label = "Framework Job", type = "enum", section = "job", allow_unlisted = true, options = jobOptions, when = { resource = "" }, help = "The job a player is given. None makes it a place to visit." },
    { key = "grade", label = "Rank", type = "integer", min = 0, max = 100, section = "job", when = { resource = "" }, help = "0 is the job's first rank." },
    { key = "apply", label = "Players Can Apply", type = "boolean", section = "job", when = { resource = "" }, help = "Off shows the job and where it is, without giving it out." },
    { key = "resource", label = "GG Job", type = "enum", section = "job", allow_unlisted = true, options = schema.GG_JOBS, help = "Changes how that GG job is listed. Its name, icon and location still come from the job." },
    { key = "coords", label = "Location", type = "coords", section = "map", when = { resource = "" }, help = "Where the pin sits and the GPS leads. Place it in game." },
    { key = "show_blip",   label = "Show Blip",  type = "boolean", section = "map", when = { resource = "" }, help = "A blip on the game's own map too." },
    { key = "blip_sprite", label = "Blip Icon",  type = "blipsprite", section = "map", when = { resource = "", show_blip = true } },
    { key = "blip_color",  label = "Blip Color", type = "blipcolor",  section = "map", when = { resource = "", show_blip = true } },
}

local function row(values)
    local out = {
        id = "", label = "New Place", enabled = true, in_jobs = true, icon = "lib:location-dot", color = schema.ACCENT_HEX, description = "",
        job = "", grade = 0, apply = true, resource = "", coords = { x = 0.0, y = 0.0, z = 30.0, heading = 0.0 },
        show_blip = false, blip_sprite = 1, blip_color = 0,
    }

    for key, value in pairs(values or {}) do out[key] = value end

    return out
end

settings.define("settings.listings.list", settings.shape.rows({
    group    = "listings",
    label    = "Jobs and Places",
    help     = "Add any other job or place. Your GG jobs are listed without a row; add one here only to change how it is listed.",
    item     = columns,
    sections = {
        { id = "listing", label = "Listing",  icon = "fa-list" },
        { id = "job",     label = "Job",      icon = "fa-briefcase" },
        { id = "map",     label = "Location", icon = "fa-map-location-dot" },
    },
    item_default = row(),
    add_label  = "Add Job or Place",
    add_place  = "coords",
    duplicate  = true,
    row_fields = { "label" },
    min_items  = 0,
    max_items  = 200,
    auto_key   = "id",
    depends    = { path = "settings.general.enabled", equals = true },
    default    = {
        row({ id = "police",    label = "Mission Row Police", in_jobs = false, job = "police",    apply = false, icon = "lib:shield-halved", color = "#3d6af2", coords = { x = 434.07, y = -981.92, z = 30.71, heading = 90.0 } }),
        row({ id = "ambulance", label = "Pillbox Medical",    in_jobs = false, job = "ambulance", apply = false, icon = "lib:truck-medical", color = "#e04848", coords = { x = 298.67, y = -584.53, z = 43.26, heading = 70.0 } }),
    },
}))
