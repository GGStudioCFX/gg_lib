gg.db = gg.db or {}

local applied = nil  -- key -> true, for this resource only
local preparing = false

-- oxmysql is up once it is started and connected. One without isReady (an old version) has only
-- started to say; its queries wait for the connection themselves.
function gg.db.isReady()
    if GetResourceState("oxmysql") ~= "started" then return false end

    local ok, connected = pcall(function() return exports.oxmysql:isReady() end)

    return not ok or connected == true
end

-- A script whose fxmanifest has no '@oxmysql/lib/MySQL.lua' gets oxmysql's lib here, the first time
-- it needs the database, instead of an error about a nil MySQL (gg_closeup_lab, 23 Nov).
local function mysql()
    if type(MySQL) == "table" and MySQL.query then return MySQL end

    local source = LoadResourceFile("oxmysql", "lib/MySQL.lua")
    local chunk = source and load(source, "@@oxmysql/lib/MySQL.lua", "t", _ENV)

    if chunk then chunk() end

    return type(MySQL) == "table" and MySQL or nil
end

local said = false

-- Holds the calling thread until oxmysql is up, however long that takes, and makes sure this script
-- has MySQL. False only when oxmysql's lib cannot be read. Still waiting well after the boot (the
-- server up two minutes, this a minute) is said once, unless the script is on gg.ready, whose own
-- line names oxmysql.
function gg.db.await()
    local started = GetGameTimer()

    while not gg.db.isReady() do
        if not said and GetGameTimer() >= 120000 and GetGameTimer() - started >= 60000 then
            said = true

            local ready = rawget(gg, "ready")

            if not (type(ready) == "table" and ready.used) then
                print(("^3[gg_lib] %s is waiting for oxmysql: %s. It carries on by itself once it is up.^0"):format(
                    GetCurrentResourceName(), GetResourceState("oxmysql") ~= "started" and "oxmysql is not started (ensure oxmysql)"
                        or "it has not connected to the database (check mysql_connection_string in server.cfg)"))
            end
        end

        Wait(250)
    end

    return mysql() ~= nil
end

local function ensureTable()
    MySQL.query.await([=[
    CREATE TABLE IF NOT EXISTS `gg_studio_migrations` (
        `resource` VARCHAR(64) NOT NULL COLLATE 'utf8mb4_general_ci',
        `key` VARCHAR(190) NOT NULL COLLATE 'utf8mb4_general_ci',
        `applied_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`resource`, `key`) USING BTREE
    )
    COLLATE='utf8mb4_general_ci'
    ENGINE=InnoDB
    ROW_FORMAT=DYNAMIC;
    ]=])
end

local function loadApplied()
    local resource = GetCurrentResourceName()
    local rows = MySQL.query.await("SELECT `key` FROM gg_studio_migrations WHERE resource = ?", { resource })

    applied = {}

    for _, row in ipairs(rows or {}) do
        applied[row.key] = true
    end
end

-- Read on the first migration, not as the script starts: a script that never migrates never touches
-- the database, and one that starts before oxmysql waits for it instead of failing.
local function prepare()
    while preparing do Wait(50) end

    if applied then return true end

    preparing = true

    local ok, err = pcall(function()
        gg.db.await()
        ensureTable()
        loadApplied()
    end)

    preparing = false

    if not ok then
        gg.print.error(("Migrations unavailable: %s"):format(err))
        return false
    end

    return true
end

function gg.db.migrate(key, statement)
    if type(key) ~= "string" or key == "" then return false end
    if not prepare() then return false end
    if applied[key] then return false end

    local ok, err = pcall(function()
        if type(statement) == "function" then
            statement()
        else
            MySQL.query.await(statement)
        end
    end)

    if not ok then
        gg.print.error(("Migration '%s' failed: %s"):format(key, err))
        return false
    end

    MySQL.insert.await(
        "INSERT IGNORE INTO gg_studio_migrations (resource, `key`) VALUES (?, ?)",
        { GetCurrentResourceName(), key }
    )

    applied[key] = true

    gg.print.log(("Applied migration '%s'"):format(key))

    return true
end

function gg.db.hasMigrated(key)
    if not prepare() then return false end

    return applied[key] == true
end
