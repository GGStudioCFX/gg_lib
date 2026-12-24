functions = functions or {}

--------------------------------------------------
-- MARK: What City Hall lists
--------------------------------------------------

-- Every running GG job by its own report (gg_studio_jobs: the name, color, badge and depots its tablet shows),
-- then the owner's rows. A GG job needs no framework job, so it is somewhere to go, never something to apply for. Built again when a script starts or stops, a save is made, or it is a minute old.

local HOLD = 60

local built, builtAt = nil, 0

functions.ForgetListings = function() built = nil end

local function hex(color)
    if type(color) ~= "string" then return schema.ACCENT_HEX end

    local r, g, b = color:match("(%d+)%D+(%d+)%D+(%d+)")

    if r and not color:find("^#") then
        return ("#%02x%02x%02x"):format(math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b)))
    end

    return color:match("^#%x%x%x%x%x%x") or schema.ACCENT_HEX
end

local function glyph(icon)
    local name = type(icon) == "string" and icon:match("([%w%-]+)%s*$")

    return ("lib:%s"):format(name and name:gsub("^fa%-", "") or "briefcase")
end

local function point(place)
    local x, y, z = tonumber(place.x), tonumber(place.y), tonumber(place.z)

    return x and y and vector3(x + 0.0, y + 0.0, (z or 0.0) + 0.0) or nil
end

local function build()
    local list, byId = {}, {}

    local function add(entry)
        if byId[entry.id] then return end

        list[#list + 1] = entry
        byId[entry.id] = entry
    end

    local own = {}

    for _, row in ipairs(cfg.rows) do
        if row.resource ~= "" then own[row.resource] = row end
    end

    local ok, directory = pcall(function() return gg.jobs.directory() end)
    local names = {}

    for name in pairs(ok and directory or {}) do names[#names + 1] = name end

    table.sort(names)

    for _, name in ipairs(names) do
        local data = directory[name]
        local resource = data.resource or name
        local row = own[resource]
        local places = type(data.places) == "table" and data.places or {}
        local wanted = schema.RELEASED[resource] and (row and row.enabled or not row and cfg.general.gg_jobs)

        if wanted and places[1] and point(places[1]) and GetResourceState(resource) == "started" then
            local base = {
                resource    = resource,
                icon        = glyph(data.icon),
                color       = hex(data.accent),
                description = row and row.description ~= "" and row.description or data.description or "",
                job         = "",
                grade       = 0,
                apply       = false,
            }

            for index, place in ipairs(places) do
                local coords = point(place)

                if coords then
                    local entry = {
                        id      = index == 1 and resource or ("%s:%d"):format(resource, index),
                        -- The name its blip has on the map, over what the job is.
                        label   = place.label or data.company or data.label or name,
                        company = data.label or "",
                        -- A job is listed once; its other yards are pins on the map.
                        in_jobs = index == 1 and (not row or row.in_jobs),
                        coords  = coords,
                    }

                    for key, value in pairs(base) do entry[key] = value end

                    if entry.company == entry.label then entry.company = "" end

                    add(entry)
                end
            end
        end
    end

    for _, row in ipairs(cfg.rows) do
        if row.enabled and row.resource == "" then
            add({
                id = row.id, label = row.label, company = "", resource = "", icon = row.icon, color = hex(row.color), description = row.description,
                job = row.job, grade = row.grade, apply = row.apply, in_jobs = row.in_jobs, coords = row.coords.xyz,
            })
        end
    end

    return { list = list, byId = byId }
end

functions.Listings = function()
    if not built or os.time() - builtAt > HOLD then built, builtAt = build(), os.time() end

    return built
end

local warned = {}

--- Whether City Hall can give the job out: the framework has it, at that rank.
functions.CanGive = function(entry)
    if not entry.apply or entry.job == "" then return false end

    local job = functions.Job(entry.job)

    if job and (not next(job.grades) or job.grades[entry.grade]) then return true end

    if not warned[entry.id] and next(functions.Jobs()) then
        warned[entry.id] = true
        gg.print.warn(("City Hall lists %s without an Apply button: the framework has no job '%s' at rank %d. Set it under Jobs and Places."):format(entry.label, entry.job, entry.grade))
    end

    return false
end

--------------------------------------------------
-- MARK: As one player sees it
--------------------------------------------------

local function levelOf(profile, resource)
    local row = profile and profile.jobs and profile.jobs[resource]

    -- Never worked there yet (Sag 12-24: "it'll still have the bar. It'll just say ... level 1"): an empty bar at level 1. The
    -- owner's own places have none.
    if type(row) ~= "table" or not tonumber(row.level) then
        return resource ~= "" and { level = 1, max = false, xp = 0, from = 0, to = 100 } or false
    end

    return {
        level = math.floor(tonumber(row.level)),
        max   = tonumber(row.max_level) or false,
        xp    = tonumber(row.xp) or 0,
        from  = tonumber(row.xp_from) or 0,
        to    = tonumber(row.xp_to) or false,
    }
end

local function tenth(value) return math.floor(value * 10 + 0.5) / 10 end

functions.Directory = function(current, identifier)
    local ok, profile = pcall(function() return identifier and gg.jobprofile.get(identifier) end)
    local rows = {}

    for index, entry in ipairs(functions.Listings().list) do
        local job = functions.Job(entry.job)
        local gives = functions.CanGive(entry)

        rows[index] = {
            id = entry.id, resource = entry.resource, label = entry.label, company = entry.company,
            kind = entry.in_jobs and "job" or "marker",
            can_apply = gives,
            job_label = job and job.label or "",
            grade_label = gives and (job.grades[entry.grade] or "") or "",
            icon = entry.icon, color = entry.color, description = entry.description,
            x = tenth(entry.coords.x), y = tenth(entry.coords.y), z = tenth(entry.coords.z),
            current = current ~= nil and entry.in_jobs and entry.job ~= "" and current.name == entry.job,
            level = entry.in_jobs and levelOf(ok and profile or nil, entry.resource) or false,
        }
    end

    return rows
end
