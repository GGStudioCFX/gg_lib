--------------------------------------------------
-- MARK: Wiring
--------------------------------------------------

-- What City Hall reads at runtime, built from cfg.settings at load and after every save.

local APPS = { phone = { true, false }, tablet = { false, true }, both = { true, true }, none = { false, false } }

local function text(value, fallback)
    return type(value) == "string" and value ~= "" and value or fallback
end

local function blipOf(row)
    return { show = row.show_blip == true, sprite = tonumber(row.blip_sprite) or 1, color = tonumber(row.blip_color) or 0, scale = (tonumber(row.blip_scale) or 0.8) + 0.0 }
end

function schema.rebuild()
    local tuned = cfg.settings
    local general = tuned.general
    local app = APPS[general.app] or APPS.both

    cfg.general = {
        enabled    = general.enabled == true,
        phone      = app[1],
        tablet     = app[2],
        remote     = general.apply_in_app ~= false,
        gg_jobs    = general.gg_jobs ~= false,
        cooldown   = math.max(0, tonumber(general.job_cooldown) or 0),
        quit       = general.quit_job ~= false,
        unemployed = text(general.unemployed_job, "unemployed"),
    }

    cfg.clerks = {}

    for _, row in ipairs(cfg.general.enabled and general.clerks ~= false and tuned.clerks.list or {}) do
        cfg.clerks[#cfg.clerks + 1] = {
            label  = text(row.label, "City Hall"),
            coords = schema.toVector(row.coords),
            model  = text(row.ped_model, "a_f_y_business_02"),
            scene  = text(row.ped_scene),
            speech = row.speech ~= false,
            blip   = blipOf(row),
        }
    end

    cfg.rows = {}

    local seen = {}

    for order, row in ipairs(tuned.listings.list or {}) do
        local id = text(row.id, ("row_%d"):format(order))

        if not seen[id] then
            seen[id] = true

            cfg.rows[#cfg.rows + 1] = {
                id          = id,
                enabled     = row.enabled ~= false,
                in_jobs     = row.in_jobs ~= false,
                label       = text(row.label, id),
                icon        = text(row.icon, "lib:location-dot"),
                color       = text(row.color, schema.ACCENT_HEX),
                description = text(row.description, ""),
                job         = text(row.job, ""),
                grade       = math.max(0, math.floor(tonumber(row.grade) or 0)),
                apply       = row.apply ~= false,
                resource    = text(row.resource, ""),
                coords      = schema.toVector(row.coords),
                blip        = blipOf(row),
            }
        end
    end
end

schema.rebuild()

settings.derive(schema.rebuild)
