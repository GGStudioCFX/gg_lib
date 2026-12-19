gg.jobprofile = gg.jobprofile or {}

-- MARK: One profile for every GG job
--
-- Every GG job tablet (the jobs kit) opens the same Profile page. Each job reports
-- its own row here when a worker's progress changes: its name and icon, the level and
-- the XP into it, two headline stats and its badges, in the server's language. A
-- profile is then one read of every job's row, so a job whose resource is stopped
-- still shows. The banner belongs to the player and is the same on every tablet.
--
-- Rows are JSON, so a job can report what it has without a table change here.

-- The banners every tablet can draw (the jobs kit's kit/profile/banners.ts): Los Santos
-- districts on Rockstar's map tiles. Lore-friendly and free; nothing is uploaded.
gg.jobprofile.BANNERS = {
    "davis", "vinewood", "downtown", "del_perro", "port", "lsia", "mirror_park", "sandy", "paleto",
}

local banners = {}

for _, id in ipairs(gg.jobprofile.BANNERS) do banners[id] = true end

local ready = false

local function prepare()
    if ready then return true end

    local ok, err = pcall(function()
        MySQL.query.await([=[
        CREATE TABLE IF NOT EXISTS `gg_studio_job_profiles` (
            `identifier` VARCHAR(64) NOT NULL COLLATE 'utf8mb4_general_ci',
            `banner` VARCHAR(32) NULL DEFAULT NULL COLLATE 'utf8mb4_general_ci',
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`identifier`) USING BTREE
        )
        COLLATE='utf8mb4_general_ci'
        ENGINE=InnoDB;
        ]=])

        MySQL.query.await([=[
        CREATE TABLE IF NOT EXISTS `gg_studio_job_progress` (
            `identifier` VARCHAR(64) NOT NULL COLLATE 'utf8mb4_general_ci',
            `job` VARCHAR(64) NOT NULL COLLATE 'utf8mb4_general_ci',
            `data` LONGTEXT NULL COLLATE 'utf8mb4_general_ci',
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`identifier`, `job`) USING BTREE
        )
        COLLATE='utf8mb4_general_ci'
        ENGINE=InnoDB;
        ]=])
    end)

    if not ok then
        gg.print.error(("Job profiles unavailable: %s"):format(err))

        return false
    end

    ready = true

    return true
end

local function valid(identifier)
    return type(identifier) == "string" and identifier ~= "" and #identifier <= 64
end

-- The last row written per identifier and job, so an unchanged save writes nothing.
local written = {}

--- Files a job's row for one worker. `data` is a table the tablets read as is:
--- label, icon (Font Awesome class), level, max_level, xp, xp_from, xp_to (nil at the top),
--- stats = { { label, value, icon, money } } (two at most), badges = earned, badge_total.
function gg.jobprofile.report(identifier, job, data)
    if not valid(identifier) or type(job) ~= "string" or job == "" or type(data) ~= "table" then return false end
    if not prepare() then return false end

    local encoded = json.encode(data)
    local key = identifier .. "\0" .. job

    if written[key] == encoded then return true end

    written[key] = encoded

    MySQL.insert.await(
        "INSERT INTO gg_studio_job_progress (identifier, job, data) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE data = VALUES(data)",
        { identifier, job, encoded }
    )

    return true
end

--- Everything one profile shows: { banner = id|nil, jobs = { [job] = data } }.
function gg.jobprofile.get(identifier)
    if not valid(identifier) or not prepare() then return { banner = nil, jobs = {} } end

    local banner = MySQL.scalar.await("SELECT banner FROM gg_studio_job_profiles WHERE identifier = ?", { identifier })
    local rows = MySQL.query.await("SELECT job, data, UNIX_TIMESTAMP(updated_at) AS at FROM gg_studio_job_progress WHERE identifier = ?", { identifier }) or {}
    local jobs = {}

    for _, row in ipairs(rows) do
        local ok, data = pcall(json.decode, row.data or "")

        if ok and type(data) == "table" then
            data.at = math.floor(tonumber(row.at) or 0)
            jobs[row.job] = data
        end
    end

    return { banner = banners[banner] and banner or nil, jobs = jobs }
end

--- Sets the player's banner (one of gg.jobprofile.BANNERS). Returns true when it is set.
function gg.jobprofile.setBanner(identifier, banner)
    if not valid(identifier) or not banners[banner] or not prepare() then return false end

    MySQL.insert.await(
        "INSERT INTO gg_studio_job_profiles (identifier, banner) VALUES (?, ?) ON DUPLICATE KEY UPDATE banner = VALUES(banner)",
        { identifier, banner }
    )

    return true
end

--------------------------------------------------
-- MARK: Overview: every GG job in one profile
--------------------------------------------------
-- Sag 12-11 (Go Postal's Profile, made every job's on 12-13): "the overview page on someone's profile ... should be
-- more standalone. Where it doesn't tie to a certain job ... more of an overview of every job ... show them everything
-- total ... their highest badge ... they can select like hunting, garbage, and then it'll automatically just fill this
-- menu with it ... the banner at the top should be something that ... gets better and better". Lifted from
-- gg_gopostal core/nui/server/overview.lua (gopostal-update 7ff7b37) for the jobs kit's Profile page.
--
-- gg.jobprofile.overview(identifier, opts) answers:
--   totals  { level, xp, earned (own profile only, else false), jobs, badges, badge_total, competitions }
--   jobs    { { job, label, icon, level, max_level, xp, xp_from, xp_to, headline, earned, badges, badge_total, current } }
--   badges  { count, total, top = { { job, job_label, id, icon, label, tier, tiers, value, next, progress } } }
--   detail  { job, label, icon, level, max_level, xp, xp_from, xp_to, badges, badge_total, stats = { { key, label,
--           value, icon, money, format } } } of the job picked, or false (format: how the tablet writes the value, e.g.
--           'distance' for metres shown as m / km; a job's own string, passed as given)
--   picked  the job picked, or false
--   banner  { id, tier, tier_id, next, level, tiers = { { id, level } } }
-- opts (all optional):
--   me      the viewer is this player: money shows (another player's view carries none)
--   picked  the job the selector asks for
--   job     the asking job (default the calling resource): marked current, picked when worked
--   live    function(identifier) -> row, badges: a fresher row (the shape report files) and badge list for the
--           asking job than its filed one
--   extra   function(identifier, job) -> stats: more lines for the picked job's detail
-- A job shows only while its resource runs. Words come from the asking job's locale (ui_profile_hunting*), English
-- when it has none.

local BANNER_TIERS = {
    { id = "rookie",  level = 0 },
    { id = "regular", level = 10 },
    { id = "veteran", level = 25 },
    { id = "elite",   level = 50 },
    { id = "legend",  level = 100 },
}

gg.jobprofile.BANNER_TIERS = BANNER_TIERS

local TOP_BADGES = 4

-- A stat is money when the job says so (money = true), or by the icons the jobs kit gives its Earned stat. A job's
-- own money = false wins over its icon (garbage's Waste Bucks wear coins and are no money).
local MONEY_ICONS = { ["fa-money-bill-wave"] = true, ["fa-coins"] = true, ["fa-dollar-sign"] = true, ["fa-sack-dollar"] = true }

local function int(value)
    return math.max(0, math.floor(tonumber(value) or 0))
end

-- How the tablet writes a stat's value (Taxi's distance: format = 'distance', metres shown as m / km), as the job gave it.
local function formatOf(stat)
    local format = type(stat) == "table" and stat.format

    return type(format) == "string" and format ~= "" and format or nil
end

local function isMoney(stat)
    if type(stat) ~= "table" then return false end
    if stat.money ~= nil then return stat.money == true end

    return MONEY_ICONS[stat.icon] == true
end

local function say(key, fallback)
    local ok, text = pcall(function() return lang:get(key) end)

    if ok and type(text) == "string" and text ~= "" and text ~= key then return text end

    return fallback
end

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end

    local ok, a, b, c = pcall(fn, ...)

    if not ok then return nil end

    return a, b, c
end

local function running(job, current)
    if job == current then return true end

    local ok, state = pcall(GetResourceState, job)

    return ok and state == "started"
end

-- Jobs that file no shared row yet, read where they keep their numbers.
local HUNTING_LEVELS = { 0, 100, 250, 500, 750, 1000, 1500, 2000, 3000, 4000, 5000, 10000, 25000, 50000, 85000, 125000, 175000, 250000, 350000, 500000 }

local function huntingLevels()
    local stored = MySQL.scalar.await("SELECT value FROM gg_studio_settings WHERE resource = ? AND path = ? LIMIT 1", { "gg_hunting", "hunting.progression.levels" })
    local levels = type(stored) == "string" and call(json.decode, stored) or nil

    if type(levels) ~= "table" or #levels < 2 then return HUNTING_LEVELS end

    return levels
end

local function huntingLevel(xp, levels)
    local level = 0

    for index, at in ipairs(levels) do
        if xp >= (tonumber(at) or math.huge) then level = index end
    end

    return math.max(1, level), int(levels[math.max(1, level)]), levels[level + 1] and int(levels[level + 1]) or false
end

local OWN_TABLES = {
    gg_hunting = function(identifier)
        local found = MySQL.single.await(
            "SELECT playerReputation, animals_trapped, total_kills FROM gg_hunting_player_data WHERE citizenid = ? LIMIT 1", { identifier })

        if type(found) ~= "table" then return nil end

        local xp, kills, trapped = int(found.playerReputation), int(found.total_kills), int(found.animals_trapped)
        local levels = call(huntingLevels) or HUNTING_LEVELS
        local level, from, to = huntingLevel(xp, levels)

        return {
            label     = say("ui_profile_hunting", "Hunting"),
            icon      = "fa-crosshairs",
            level     = level,
            max_level = #levels,
            xp        = xp,
            xp_from   = from,
            xp_to     = to,
            stats     = {
                { label = say("ui_profile_hunting_animals", "Animals"), value = kills + trapped, icon = "fa-paw", key = "animals" },
                { label = say("ui_profile_hunting_hunted", "Hunted"),   value = kills,           icon = "fa-crosshairs", key = "hunted" },
                { label = say("ui_profile_hunting_trapped", "Trapped"), value = trapped,         icon = "fa-dungeon", key = "trapped" },
            },
        }
    end,
}

-- One job's row, the same shape from every source.
local function rowOf(job, data, current)
    local stats = {}

    for _, stat in ipairs(type(data.stats) == "table" and data.stats or {}) do
        if type(stat) == "table" then
            stats[#stats + 1] = { key = stat.key, label = tostring(stat.label or ""), value = int(stat.value), icon = stat.icon, money = isMoney(stat), format = formatOf(stat) }
        end
    end

    local earned, headline = false, false

    for _, stat in ipairs(stats) do
        if stat.money then
            earned = (earned or 0) + stat.value
        elseif not headline then
            headline = { label = stat.label, value = stat.value, icon = stat.icon, format = stat.format }
        end
    end

    return {
        job         = job,
        label       = tostring(data.label or job),
        icon        = data.icon or "fa-briefcase",
        level       = data.level ~= false and int(data.level) or false,
        max_level   = int(data.max_level),
        xp          = int(data.xp),
        xp_from     = int(data.xp_from),
        xp_to       = data.xp_to and int(data.xp_to) or false,
        headline    = headline,
        earned      = earned,
        stats       = stats,
        badges      = int(data.badges),
        badge_total = int(data.badge_total),
        top         = type(data.top) == "table" and data.top or {},
        current     = current == true,
    }
end

local function jobRows(identifier, current, live)
    local rows = {}
    local profile = gg.jobprofile.get(identifier)

    for job, data in pairs(type(profile.jobs) == "table" and profile.jobs or {}) do
        if type(job) == "string" and type(data) == "table" and running(job, current) then rows[job] = rowOf(job, data, job == current) end
    end

    local liveRow, liveBadges = call(live, identifier)

    if type(liveRow) == "table" then rows[current] = rowOf(current, liveRow, true) end

    for job, read in pairs(OWN_TABLES) do
        if not rows[job] and running(job, current) then
            local data = call(read, identifier)

            if type(data) == "table" then rows[job] = rowOf(job, data, job == current) end
        end
    end

    return rows, profile.banner, type(liveBadges) == "table" and liveBadges or nil
end

-- Every lifetime counter of an engine job, labelled from its listing (gg.jobs.directory).
local function engineStats(job, directory, summary)
    local listing = directory and directory[job]
    local lifetime = summary and summary[job] and summary[job].lifetime
    local stats = {}

    if type(listing) ~= "table" or type(lifetime) ~= "table" then return stats end

    for counter, value in pairs(lifetime) do
        local def = type(listing.counters) == "table" and listing.counters[counter]

        if type(def) == "table" and def.label then
            stats[#stats + 1] = { key = counter, label = tostring(def.label), value = int(value), icon = def.icon, money = def.money == true, format = formatOf(def) }
        end
    end

    table.sort(stats, function(a, b) return a.label < b.label end)

    return stats
end

local function tierOf(level)
    local tier, nextAt = 1, false

    for index, row in ipairs(BANNER_TIERS) do
        if level >= row.level then tier = index elseif not nextAt then nextAt = row.level end
    end

    return tier, nextAt
end

local function share(entry)
    return (int(entry.tier) / math.max(1, int(entry.tiers))) * 100 + int(entry.tier)
end

-- Every competition the player took part in, over every job (the profile header's Competitions, Sag 12-19: "it'll
-- obviously add up for every job"): one row of gg_studio_job_compete is one job's week or month, so each counts once,
-- the current one too. Nil when the table cannot be read (no job engine has made it yet).
local function competitions(identifier)
    local ok, count = pcall(function()
        return MySQL.scalar.await("SELECT COUNT(*) FROM gg_studio_job_compete WHERE identifier = ? AND value > 0", { identifier })
    end)

    if not ok or count == nil then return nil end

    return int(count)
end

local function engine()
    local ok, jobs = pcall(function() return gg.jobs end)

    return ok and type(jobs) == "table" and jobs or nil
end

function gg.jobprofile.overview(identifier, opts)
    opts = type(opts) == "table" and opts or {}

    local me = opts.me == true
    local current = type(opts.job) == "string" and opts.job or GetCurrentResourceName()
    local rows, banner, liveBadges = jobRows(identifier, current, opts.live)
    local jobs = engine()
    local directory = jobs and call(jobs.directory) or nil
    local summary = jobs and call(jobs.summary, identifier) or nil
    local list, top = {}, {}

    -- An engine job whose filed row carries no dollars (garbage files routes and Waste Bucks, which are no money) still
    -- adds what the engine counted as paid: its lifetime counters marked money.
    for job, row in pairs(rows) do
        local counters = type(directory) == "table" and type(directory[job]) == "table" and directory[job].counters
        local lifetime = type(summary) == "table" and type(summary[job]) == "table" and summary[job].lifetime

        if row.earned == false and type(counters) == "table" and type(lifetime) == "table" then
            for counter, value in pairs(lifetime) do
                if type(counters[counter]) == "table" and counters[counter].money == true then row.earned = (row.earned or 0) + int(value) end
            end
        end
    end
    local totals = { level = 0, xp = 0, earned = me and 0 or false, jobs = 0, badges = 0, badge_total = 0 }

    -- A job that counts its own (opts.competitions) keeps its number; one that sets totals.competitions on the answer
    -- after this call does too.
    if tonumber(opts.competitions) then
        totals.competitions = int(opts.competitions)
    else
        totals.competitions = competitions(identifier)
    end

    for job, row in pairs(rows) do
        list[#list + 1] = row
        totals.jobs = totals.jobs + 1
        totals.level = totals.level + (row.level or 0)
        totals.xp = totals.xp + row.xp
        totals.badges = totals.badges + row.badges
        totals.badge_total = totals.badge_total + row.badge_total

        if me and row.earned then totals.earned = totals.earned + row.earned end

        local badges = (job == current and liveBadges) or row.top
        local counters = type(directory) == "table" and type(directory[job]) == "table" and directory[job].counters or {}

        for _, badge in ipairs(type(badges) == "table" and badges or {}) do
            if type(badge) == "table" and int(badge.tier) > 0 then
                local def = type(counters[badge.counter]) == "table" and counters[badge.counter] or nil
                -- A money badge on someone else's profile keeps its tier only.
                local hidden = not me and (badge.counter == "money" or isMoney({ icon = badge.icon, money = def and def.money }))
                local nextGoal = not hidden and tonumber(badge.next) and int(badge.next) > 0 and int(badge.next) or false
                local value = not hidden and int(badge.value) or false
                local progress = false

                if not hidden then progress = nextGoal and math.min(1, value / nextGoal) or 1 end

                top[#top + 1] = { job = job, job_label = row.label, id = tostring(badge.id or ""), icon = badge.icon, label = badge.label or (def and def.label) or false,
                    tier = int(badge.tier), tiers = int(badge.tiers), value = value, next = nextGoal, progress = progress }
            end
        end
    end

    table.sort(list, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        if a.xp ~= b.xp then return a.xp > b.xp end

        return a.job < b.job
    end)

    table.sort(top, function(a, b)
        if share(a) ~= share(b) then return share(a) > share(b) end

        return a.job .. a.id < b.job .. b.id
    end)

    local best = {}

    for index = 1, math.min(TOP_BADGES, #top) do best[index] = top[index] end

    -- The selector: the job asked for when they worked it, else the asking job, else their best.
    local pick = (type(opts.picked) == "string" and rows[opts.picked] and opts.picked) or (rows[current] and current) or (list[1] and list[1].job) or nil
    local detail = false

    if pick then
        local row = rows[pick]
        local stats = engineStats(pick, directory, summary)

        if #stats == 0 then
            for index, stat in ipairs(row.stats) do stats[index] = stat end
        else
            -- An engine counter takes the format the job's own row gives the same key.
            local formats = {}

            for _, stat in ipairs(row.stats) do
                if stat.key ~= nil and stat.format then formats[stat.key] = stat.format end
            end

            for _, stat in ipairs(stats) do
                if not stat.format and stat.key ~= nil then stat.format = formats[stat.key] end
            end
        end

        for _, stat in ipairs(call(opts.extra, identifier, pick) or {}) do
            if type(stat) == "table" then stats[#stats + 1] = stat end
        end

        local shown = {}

        for _, stat in ipairs(stats) do
            local money = isMoney(stat)

            if me or not money then shown[#shown + 1] = { key = stat.key, label = stat.label, value = int(stat.value), icon = stat.icon, money = money, format = formatOf(stat) } end
        end

        detail = {
            job = pick, label = row.label, icon = row.icon, level = row.level, max_level = row.max_level,
            xp = row.xp, xp_from = row.xp_from, xp_to = row.xp_to, badges = row.badges, badge_total = row.badge_total,
            stats = shown,
        }
    end

    local out = {}

    for index, row in ipairs(list) do
        out[index] = {
            job = row.job, label = row.label, icon = row.icon, level = row.level, max_level = row.max_level,
            xp = row.xp, xp_from = row.xp_from, xp_to = row.xp_to, headline = row.headline,
            earned = me and row.earned or false, badges = row.badges, badge_total = row.badge_total, current = row.current,
        }
    end

    local tier, nextAt = tierOf(totals.level)
    local tiers = {}

    for index, row in ipairs(BANNER_TIERS) do tiers[index] = { id = row.id, level = row.level } end

    return {
        totals = totals,
        jobs   = out,
        badges = { count = totals.badges, total = totals.badge_total, top = best },
        detail = detail,
        picked = pick or false,
        banner = { id = banner or false, tier = tier, tier_id = BANNER_TIERS[tier].id, next = nextAt, level = totals.level, tiers = tiers },
    }
end
