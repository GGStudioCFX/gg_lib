gg.util = gg.util or {}

local SEPARATORS = {
    ["1,234.56"] = { group = ",", decimal = "." },
    ["1.234,56"] = { group = ".", decimal = "," },
    ["1 234,56"] = { group = " ", decimal = "," },
    ["1234.56"]  = { group = "",  decimal = "." },
}

local SYMBOLS = {
    USD = "$", CAD = "CA$", AUD = "A$", NZD = "NZ$", SGD = "S$", HKD = "HK$",
    TWD = "NT$", BRL = "R$", MXN = "MX$", ARS = "AR$", CLP = "CLP$", COP = "COL$",
    UYU = "$U", BSD = "$", BBD = "$", BMD = "$", BZD = "$", BND = "$", FJD = "$",
    GYD = "$", JMD = "$", KYD = "$", LRD = "$", NAD = "$", SBD = "$", SRD = "$",
    TTD = "$", XCD = "$", ZWL = "$",

    EUR = "€", GBP = "£", JPY = "¥", CNY = "¥", INR = "₹", KRW = "₩",
    KPW = "₩", RUB = "₽", UAH = "₴", TRY = "₺", ILS = "₪", VND = "₫",
    THB = "฿", PHP = "₱", NGN = "₦", GHS = "₵", CRC = "₡", PYG = "₲",
    LAK = "₭", MNT = "₮", KZT = "₸", AZN = "₼", GEL = "₾", BDT = "৳",
    KHR = "៛", PLN = "zł", CZK = "Kč", HUF = "Ft", ISK = "kr", NOK = "kr",
    SEK = "kr", DKK = "kr", CHF = "CHF", ZAR = "R", EGP = "E£", LBP = "L£",
    SYP = "S£", SDG = "SDG", SHP = "£", FKP = "£", GIP = "£", JEP = "£",

    PKR = "₨", LKR = "₨", NPR = "₨", MUR = "₨", SCR = "₨", IDR = "Rp",
    MYR = "RM", VES = "Bs.", BOB = "Bs.", PEN = "S/", GTQ = "Q", HNL = "L",
    NIO = "C$", DOP = "RD$", CUP = "₱", SVC = "₡", PAB = "B/.",
}

local SUFFIXED = { PLN = true, CZK = true, HUF = true, SEK = true, NOK = true, DKK = true, ISK = true }

local DEFAULT_SEPARATORS = SEPARATORS["1,234.56"]

local function genericGeneral()
    return cfg and cfg.generic and cfg.generic.general or nil
end

local function groupDigits(digits, separator)
    if separator == "" then return digits end

    local marked = digits:reverse():gsub("(%d%d%d)", "%1\1"):reverse()

    if marked:sub(1, 1) == "\1" then marked = marked:sub(2) end

    return (marked:gsub("\1", separator))
end

function gg.util.formatNumber(number, decimals)
    local general    = genericGeneral()
    local separators = SEPARATORS[general and general.number_format] or DEFAULT_SEPARATORS

    number   = tonumber(number) or 0
    decimals = tonumber(decimals) or 0

    local text = ("%%.%df"):format(decimals):format(math.abs(number))
    local digits, fraction = text:match("^(%d+)%.?(%d*)$")

    if not digits then return text end

    local formatted = groupDigits(digits, separators.group)

    if fraction ~= "" then
        formatted = formatted .. separators.decimal .. fraction
    end

    return (number < 0 and "-" or "") .. formatted
end

function gg.util.formatMoney(amount, decimals)
    local general  = genericGeneral()
    local currency = general and general.currency_type or "USD"
    local formatted = gg.util.formatNumber(amount, decimals)

    local symbol = SYMBOLS[currency]

    if not symbol then
        return ("%s %s"):format(currency, formatted)
    end

    if SUFFIXED[currency] then
        return ("%s %s"):format(formatted, symbol)
    end

    return symbol .. formatted
end

-- MARK: Short figures
-- A running total from 100,000 (Sag 12-19: "if it's 100,000 or more, it just concatenates the number"): 491K, 1.25M,
-- $491K, the jobs tablet's rule and gg_lib's page's (kit/lib/format.ts, web/src/lib/money.ts), so a figure reads the
-- same everywhere: three figures at most, cut down and never rounded up (199,999 is 199K), the server's decimal mark
-- (2,14M on a 1.234,56 server) and the marks of the server's language, gg_lib's words util_num_unit_1 to 4 and
-- util_num_base (491 Tsd. and 1,25 Mio. in German; 49.1万 in Japanese, counted in ten thousands). Below 100,000 every
-- digit, as formatNumber and formatMoney. An amount a player agrees to (a confirm, an input) keeps every digit.
local SHORT_FROM = 100000

local SHORT_ENGLISH = { base = 1000, marks = { "%sK", "%sM", "%sB", "%sT" } }

local shortUnits = {}   -- [language] = { base, marks }, read once from gg_lib's locale

local function shortMarks()
    local general = genericGeneral()
    local lang = general and general.language

    if type(lang) ~= "string" or not lang:match("^[%a%-]+$") then lang = "en" end
    if shortUnits[lang] then return shortUnits[lang] end

    local units = SHORT_ENGLISH
    local raw = LoadResourceFile and LoadResourceFile("gg_lib", ("locales/%s.json"):format(lang))
    local ok, words = pcall(function() return raw and json and json.decode(raw) end)

    if ok and type(words) == "table" then
        local base = tonumber(words.util_num_base) == 10000 and 10000 or 1000
        local marks = {}

        for index = 1, 4 do
            local mark = words["util_num_unit_" .. index]

            if type(mark) == "string" and mark:find("%s", 1, true) then
                marks[index] = mark
            elseif base == 1000 then
                marks[index] = SHORT_ENGLISH.marks[index]
            end
        end

        -- A table without the four marks (an older locale): the English ones.
        if #marks == 4 then units = { base = base, marks = marks } end
    end

    shortUnits[lang] = units

    return units
end

local function shortBody(whole)
    local units = shortMarks()
    local step = 0

    while step < #units.marks - 1 and whole >= units.base ^ (step + 2) do step = step + 1 end

    local unit = units.base ^ (step + 1)
    local places = math.max(0, 3 - #tostring(math.floor(whole / unit)))
    local scaled = math.floor(whole / (unit / 10 ^ places))
    local decimals = places

    -- 100K, not 100.00K; 2.1M, not 2.10M.
    while decimals > 0 and scaled % 10 == 0 do
        scaled = scaled // 10
        decimals = decimals - 1
    end

    local number = gg.util.formatNumber(scaled / 10 ^ decimals, decimals)

    return (units.marks[step + 1]:gsub("%%s", function() return number end, 1))
end

--- A running count: every digit below 100,000, short from there (100K, 2.14M).
function gg.util.formatNumberShort(number, decimals)
    number   = tonumber(number) or 0
    decimals = math.max(0, math.floor(tonumber(decimals) or 0))

    local shown = math.abs(tonumber(("%%.%df"):format(decimals):format(number)) or 0)

    if shown < SHORT_FROM then return gg.util.formatNumber(number, decimals) end

    local body = shortBody(math.floor(shown))

    return number < 0 and ("-" .. body) or body
end

--- A running total of money: $99,999 below 100,000, $100K and $2.14M from there; the symbol keeps its side.
function gg.util.formatMoneyShort(amount)
    amount = math.floor(tonumber(amount) or 0)

    if math.abs(amount) < SHORT_FROM then return gg.util.formatMoney(amount) end

    local full = gg.util.formatMoney(math.abs(amount))
    local digits = gg.util.formatNumber(math.abs(amount))
    local at = full:find(digits, 1, true)
    local body = at and (full:sub(1, at - 1) .. shortBody(math.abs(amount)) .. full:sub(at + #digits)) or full

    return amount < 0 and ("-" .. body) or body
end

local UNITS = {
    metric = {
        short  = { per_metre = 1.0,         unit = "m",  decimals = 0 },
        long   = { per_metre = 0.001,       unit = "km", decimals = 1 },
        switch = 1000.0,
        speed  = { per_mps = 3.6,           unit = "km/h", decimals = 0 },
    },
    imperial = {
        short  = { per_metre = 1.09361,     unit = "yd", decimals = 0 },
        long   = { per_metre = 0.000621371, unit = "mi", decimals = 1 },
        switch = 548.64,
        speed  = { per_mps = 2.23694,       unit = "mph", decimals = 0 },
    },
}

local DEFAULT_UNITS = "metric"

function gg.util.units()
    local general = genericGeneral()
    local chosen  = general and general.unit_system

    return UNITS[chosen] and chosen or DEFAULT_UNITS
end

-- Where a payout lands: the script's own pick when it made one ("cash" or
-- "bank"), else Shared Settings' Money Goes To.
local MONEY_ACCOUNTS = { cash = true, bank = true }

function gg.util.moneyAccount(own)
    if MONEY_ACCOUNTS[own] then return own end

    local general = genericGeneral()
    local chosen  = general and general.money_account

    return MONEY_ACCOUNTS[chosen] and chosen or "cash"
end

local function round(value, decimals)
    if not decimals or decimals <= 0 then
        return math.floor(value + 0.5)
    end

    local factor = 10 ^ decimals

    return math.floor(value * factor + 0.5) / factor
end

function gg.util.distance(metres, longFrom)
    local system = UNITS[gg.util.units()]

    metres = math.max(0, tonumber(metres) or 0)

    local scale = metres >= (tonumber(longFrom) or system.switch) and system.long or system.short

    return round(metres * scale.per_metre, scale.decimals), scale.unit, scale.decimals
end

function gg.util.formatDistance(metres, longFrom)
    local value, unit, decimals = gg.util.distance(metres, longFrom)

    return ("%s %s"):format(gg.util.formatNumber(value, decimals), unit)
end

function gg.util.speed(mps)
    local scale = UNITS[gg.util.units()].speed

    return round(math.max(0, tonumber(mps) or 0) * scale.per_mps, scale.decimals), scale.unit, scale.decimals
end

function gg.util.formatSpeed(mps)
    local value, unit, decimals = gg.util.speed(mps)

    return ("%s %s"):format(gg.util.formatNumber(value, decimals), unit)
end

--- Splits a stored color into the four channels every native asks for.
--- Accepts #rrggbbaa, #rrggbb and #rgb, so a default written by hand works
--- without anybody having to remember the opacity.
function gg.util.rgba(value, fallback)
    local hex = string.match(tostring(value or ""), "^#?(%x+)$")

    if not (hex and (#hex == 3 or #hex == 6 or #hex == 8)) then
        hex = string.match(tostring(fallback or ""), "^#?(%x+)$")
    end

    if not (hex and (#hex == 3 or #hex == 6 or #hex == 8)) then return 255, 255, 255, 255 end

    if #hex == 3 then hex = (hex:gsub("(%x)", "%1%1")) end

    return tonumber(hex:sub(1, 2), 16) or 255,
           tonumber(hex:sub(3, 4), 16) or 255,
           tonumber(hex:sub(5, 6), 16) or 255,
           #hex == 8 and (tonumber(hex:sub(7, 8), 16) or 255) or 255
end
