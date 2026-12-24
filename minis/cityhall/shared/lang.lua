lang = {}

--------------------------------------------------
-- MARK: Text
--------------------------------------------------

-- Every line this script can say lives in locales/<code>.json, one flat object
-- of key to text. locales/en.json is the full set and the fallback; every other
-- file only needs the lines it actually translates, so a half-finished
-- translation still runs.
--
-- The language is not ours to pick. It comes from gg_lib's general.language --
-- the one switch that moves every GG script at once -- and this re-reads
-- whenever that changes, no restart.

local FALLBACK = "en"

local cache = {}
local absent = {}

local function readLocale(code)
    if cache[code] then return cache[code] end
    if absent[code] then return nil end

    local body = LoadResourceFile(GetCurrentResourceName(), ("locales/%s.json"):format(code))
    local ok, rows = pcall(json.decode, body or "")

    if not ok or type(rows) ~= "table" then
        absent[code] = true

        return nil
    end

    cache[code] = rows

    return rows
end

--- Every line, in the language currently chosen. Read it, do not hold it: the
--- table is rebuilt when the language changes.
lang.strings = {}

local function chosenCode()
    local generic = settings and settings.generic

    local code = generic and generic.get and generic.get("general.language")

    if type(code) ~= "string" or code == "" then return FALLBACK end

    return code
end

local applied = nil

function lang.apply()
    local code = chosenCode()

    if code == applied then return end

    local english = readLocale(FALLBACK)

    if not english then
        print("^1[gg_cityhall] locales/en.json is missing or malformed -- no text will render^0")

        return
    end

    applied = code

    -- Rebuilt from English every time rather than patched, or a language with
    -- fewer lines would inherit the last one's.
    for key in pairs(lang.strings) do lang.strings[key] = nil end
    for key, value in pairs(english) do lang.strings[key] = value end

    if code == FALLBACK then return end

    local rows = readLocale(code)

    if not rows then
        if gg and gg.print then gg.print.debug(("No %s translation shipped; staying in English"):format(code)) end

        return
    end

    for key, value in pairs(rows) do
        if type(value) == "string" and value ~= "" and english[key] ~= nil then
            lang.strings[key] = value
        end
    end
end

--- The language the lines are in now.
function lang.code()
    return applied or FALLBACK
end

--------------------------------------------------
-- MARK: Reading it
--------------------------------------------------

function lang:get(key, ...)
    local translation = self.strings[key]

    if not translation then
        if gg and gg.print and gg.print.debug then
            gg.print.debug(("Missing translation: %s"):format(tostring(key)))
        end

        return tostring(key)
    end

    if select("#", ...) == 0 then return translation end

    -- A caller that passes the wrong arguments should read badly, not take the
    -- whole callback down with it.
    local ok, formatted = pcall(string.format, translation, ...)

    if not ok then
        if gg and gg.print and gg.print.error then
            gg.print.error(("Translation '%s' does not take those arguments"):format(tostring(key)), formatted)
        end

        return translation
    end

    return formatted
end

--------------------------------------------------
-- MARK: Following the switch
--------------------------------------------------

lang.apply()

if settings and settings.generic and settings.generic.onChange then
    settings.generic.onChange(function() lang.apply() end)
end
