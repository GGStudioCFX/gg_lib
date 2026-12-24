functions = functions or {}

--------------------------------------------------
-- MARK: The framework's jobs
--------------------------------------------------

local function rawJobs()
    local framework = gg.bridge and gg.bridge.framework

    if framework == "qbx_core" then return exports.qbx_core:GetJobs() end
    if framework == "qb-core" then return exports["qb-core"]:GetCoreObject().Shared.Jobs end
    if framework == "es_extended" then return exports.es_extended:getSharedObject().GetJobs() end
end

local function gradeNumber(key, grade)
    return math.floor(tonumber(type(grade) == "table" and grade.grade or nil) or tonumber(key) or -1)
end

local cache, cachedAt = nil, 0

--- { [name] = { name, label, grades = { [number] = label } } }, read again after a minute.
functions.Jobs = function()
    if cache and os.time() - cachedAt <= 60 then return cache end

    local ok, raw = pcall(rawJobs)
    local out = {}

    for name, job in pairs(ok and type(raw) == "table" and raw or {}) do
        local id = type(name) == "string" and name or type(job) == "table" and job.name

        if type(job) == "table" and type(id) == "string" then
            local grades = {}

            for key, grade in pairs(job.grades or {}) do
                local number = gradeNumber(key, grade)

                if number >= 0 then grades[number] = tostring(type(grade) == "table" and (grade.label or grade.name) or number) end
            end

            out[id] = { name = id, label = tostring(job.label or id), grades = grades }
        end
    end

    cache, cachedAt = out, os.time()

    return out
end

functions.Job = function(name)
    return name and name ~= "" and functions.Jobs()[name] or nil
end

schema.frameworkJobs = function()
    -- Asked for by the settings page, which opens while City Hall is still off.
    if not (gg.bridge and gg.bridge.framework) then return {} end

    local list = {}

    for _, job in pairs(functions.Jobs()) do list[#list + 1] = { name = job.name, label = job.label } end

    table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)

    return list
end

--- The player's job: { name, label, grade, gradeLabel }.
functions.CurrentJob = function(source)
    local ok, info = pcall(gg.framework.GetPlayerJobInfo, source)

    if not ok or type(info) ~= "table" or not info.name then return nil end

    local grade = info.grade

    if type(grade) == "table" then grade = grade.level or grade.grade end

    grade = math.floor(tonumber(grade) or 0)

    local job = functions.Job(info.name)

    return {
        name       = tostring(info.name),
        label      = tostring(info.label or info.name),
        grade      = grade,
        gradeLabel = tostring(info.gradeName or (job and job.grades[grade]) or ""),
    }
end

functions.SetJob = function(source, job, grade)
    local ok, done = pcall(gg.framework.SetJob, source, job, grade)

    return ok and done ~= false
end
