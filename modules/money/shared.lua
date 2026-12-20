-- gg.money: one way for every GG script to price a purchase in Cash, Bank or Dirty Money (S686, Sag 12-19: "I want them
-- to be able to select which currency they pick. So if it's dirty money, bank, cash"). The owner's toggles say which
-- accounts a price may be paid from; the player picks one in the confirm; the server takes it (modules/money/server.lua).
-- docs/money.md has the whole of it.
--
-- Accounts: 'cash' | 'bank' | 'dirty'. 'black', 'black_money' and 'dirty_money' are read as 'dirty' (gg_lib's settings
-- list, Hunting and Gruppe 6 call it black).

gg.money = gg.money or {}

local ORDER = { "cash", "bank", "dirty" }

local NAMES = {
    cash = "cash", money = "cash",
    bank = "bank",
    dirty = "dirty", black = "dirty", black_money = "dirty", dirty_money = "dirty", blackmoney = "dirty",
}

gg.money.ACCOUNTS = ORDER

-- 'cash' | 'bank' | 'dirty' for any of their names, else nil.
function gg.money.account(name)
    if type(name) ~= "string" then return nil end

    return NAMES[name:lower()]
end

-- Whole dollars, rounded down; nil for anything that is not a number (nil, "abc", a table), and for NaN or infinity,
-- which no comparison catches (a modded game's 0/0 passes both `<= 0` and `> max`; Hunting's security review
-- 2026-12-01). Never reads a non-number as $0.
function gg.money.dollars(amount)
    amount = (type(amount) == "number" or type(amount) == "string") and tonumber(amount) or nil

    if type(amount) ~= "number" or amount ~= amount or amount == math.huge or amount == -math.huge then return nil end

    return math.floor(amount)
end

-- The accounts a price may be paid from, in the confirm's order (cash, bank, dirty), from the owner's setting:
--   { cash = true, bank = false, dirty = true }   the three toggles (`black` for dirty too)
--   { "cash", "dirty" }                           a list
--   "cash" | "bank" | "dirty" | "either" | "all"  one account, cash or bank, or all three
-- Nothing allowed (every toggle off, or no setting) gives `fallback` (a setting of any of these shapes; default cash),
-- so a price is never left with no way to pay.
function gg.money.allowed(setting, fallback)
    local on = {}

    if type(setting) == "string" then
        local s = setting:lower()

        if s == "either" then
            on.cash, on.bank = true, true
        elseif s == "all" then
            on.cash, on.bank, on.dirty = true, true, true
        elseif gg.money.account(s) then
            on[gg.money.account(s)] = true
        end
    elseif type(setting) == "table" then
        for key, value in pairs(setting) do
            if type(key) == "number" then
                local account = gg.money.account(value)

                if account then on[account] = true end
            elseif value == true then
                local account = gg.money.account(key)

                if account then on[account] = true end
            end
        end
    end

    local list = {}

    for _, account in ipairs(ORDER) do
        if on[account] then list[#list + 1] = account end
    end

    if #list == 0 then
        if fallback ~= nil and fallback ~= setting then return gg.money.allowed(fallback, "cash") end

        return { "cash" }
    end

    return list
end

-- The account the player picked, when the setting allows it; nil otherwise. The server checks every pick with this
-- (a page can send anything).
function gg.money.pick(setting, chosen, fallback)
    local account = gg.money.account(chosen)

    if not account then return nil end

    for _, allowed in ipairs(gg.money.allowed(setting, fallback)) do
        if allowed == account then return account end
    end

    return nil
end
