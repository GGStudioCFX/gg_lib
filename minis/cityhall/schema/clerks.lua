--------------------------------------------------
-- MARK: Clerks
--------------------------------------------------

local GREET = { name = "GENERIC_HI",  param = "SPEECH_PARAMS_FORCE", anim = "gestures@m@standing@casual|gesture_hello" }
local BYE   = { name = "GENERIC_BYE", param = "SPEECH_PARAMS_FORCE", anim = "gestures@m@standing@casual|gesture_bye_soft" }

-- The same choices every GG job gives its own people.
local SCENES = {
    { value = "GG_MAP",    label = "Checking a Route Map" },
    { value = "GG_NOTES",  label = "Writing Down Calls" },
    { value = "GG_TABLET", label = "Going Over a Tablet" },
    { value = "GG_GUARD",  label = "Keeping Watch, Radio" },
    { value = "WORLD_HUMAN_CLIPBOARD",    label = "Holding a Clipboard" },
    { value = "WORLD_HUMAN_STAND_MOBILE", label = "On the Phone" },
    { value = "WORLD_HUMAN_AA_COFFEE",    label = "Holding a Coffee" },
}

local columns = {
    settings.column.label(),
    { key = "coords", label = "Position", type = "coords", section = "place", help = "Where the clerk stands. Place them in game.", preview_from = { model = "row.ped_model", scene = "row.ped_scene" } },
    { key = "ped_model", label = "Ped Model", type = "ped", section = "place" },
    { key = "ped_scene", label = "Ped Animation", type = "enum", section = "place", allow_unlisted = true, options = SCENES },
    { key = "speech", label = "Says Hello and Goodbye", type = "boolean", section = "place" },
    { key = "show_blip",   label = "Show Blip",  type = "boolean", section = "blip" },
    { key = "blip_sprite", label = "Blip Icon",  type = "blipsprite", section = "blip", when = { show_blip = true } },
    { key = "blip_color",  label = "Blip Color", type = "blipcolor", section = "blip", when = { show_blip = true } },
    { key = "blip_scale",  label = "Blip Size",  type = "number", min = 0.4, max = 1.6, step = 0.05, section = "blip", when = { show_blip = true } },
}

schema.CLERK_GREET, schema.CLERK_BYE = GREET, BYE

settings.define("settings.clerks.list", settings.shape.rows({
    group    = "clerks",
    label    = "Clerks",
    help     = "Each opens the side menu with every job. Add one at City Hall, one at the bus station, wherever players should find work.",
    item     = columns,
    sections = {
        { id = "place", label = "Clerk", icon = "fa-user-tie" },
        { id = "blip",  label = "Blip",  icon = "fa-map-pin" },
    },
    item_default = {
        label = "Job Center", coords = { x = 0.0, y = 0.0, z = 30.0, heading = 0.0 },
        ped_model = "a_f_y_business_02", ped_scene = "GG_TABLET", speech = true,
        show_blip = true, blip_sprite = 419, blip_color = 0, blip_scale = 0.7,
    },
    add_label  = "Add Clerk",
    add_place  = "coords",
    duplicate  = true,
    row_fields = { "label" },
    min_items  = 0,
    max_items  = 50,
    depends    = { path = "settings.general.enabled", equals = true },
    default    = {
        {
            label = "City Hall", coords = { x = -262.79, y = -964.18, z = 31.22, heading = 181.71 },
            ped_model = "a_f_y_business_02", ped_scene = "GG_TABLET", speech = true,
            show_blip = true, blip_sprite = 419, blip_color = 0, blip_scale = 0.7,
        },
    },
}))
