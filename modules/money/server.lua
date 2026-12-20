-- gg.money on the server: what a player has in an account, taking a price from it, paying into it. Whole dollars,
-- every amount checked here. Lifted from Hunting's money (base/core/functions/server/money.lua) and Gruppe 6's port of
-- it for the Fence (core/gameplay/server/robbery.lua), with Hunting's behaviour kept:
--
--   Dirty Money is the inventory's dirty money item when it has one: ox_inventory's black_money (a dollar each), else
--   the marked bills QBCore and Qbox carry it in (a bag with its worth on it, metadata.worth or info.worth), as
--   gg_casino's Dirty Money Counter takes it. Without either it is the framework's black account (ESX's black_money;
--   qbx_core and qb-core have none out of the box).
--     take   the loose item a dollar each, or the bags biggest first till the price is covered, the change back as
--            one bag with its worth; anything taken goes back if a removal fails. Nothing taken when he has too little.
--     give   the loose item, or one bag with its worth; no item: the black account; no black account either: cash,
--            and the console says why (Hunting's payNow).
--
-- A refund goes back into the account the price was taken from: gg.money.give(src, account, amount) with that account.

gg.money = gg.money or {}

local DIRTY_ITEMS = { "black_money", "markedbills" }

-- The amount a take or give was asked for, in whole dollars, or nil and why: never a non-number going through as free
-- (coordinator 12-19, before any job used it). A finite number >= 0 (or a string of one), rounded down; $0 only when it
-- really is 0, so 0.5 is refused, not free. nil, "abc", {}, NaN, infinity and anything below 0 are refused.
local function amountOf(amount)
    local value = type(amount) == "number" and amount or (type(amount) == "string" and tonumber(amount)) or nil

    if type(value) ~= "number" then return nil, "not a number" end
    if value ~= value or value == math.huge or value == -math.huge then return nil, "not a finite number" end
    if value < 0 then return nil, "below 0" end

    local whole = math.floor(value)

    if whole == 0 and value ~= 0 then return nil, "under $1" end

    return whole
end

-- One console line for a refused amount, naming the script that asked and its reason.
local function refuse(call, amount, why, reason)
    local said = ("%s: gg.money.%s refused %s (%s)%s"):format(GetCurrentResourceName and GetCurrentResourceName() or "?", call,
        type(amount) == "string" and ("%q"):format(amount) or tostring(amount), why,
        reason ~= nil and (", reason: " .. tostring(reason)) or "")

    if gg.print and gg.print.warn then gg.print.warn(said) else print("[gg.money] " .. said) end

    return false
end

-- The framework's name for an account (the bridges map black to black_money).
local function frameworkAccount(account)
    return account == "dirty" and "black" or account
end

-- 'black_money' | 'markedbills' | nil: the dirty money item this server's inventory has.
function gg.money.dirtyItem()
    for _, item in ipairs(DIRTY_ITEMS) do
        local ok, found = pcall(gg.items.exists, item)

        if ok and found then return item end
    end

    return nil
end

-- The dirty money item he carries: its rows ({ slot, count, metadata, worth }) and their sum in dollars. A marked bills
-- bag counts its worth (metadata.worth, or info.worth on qb-inventory), anything else a dollar each.
local function dirtyRows(source, item)
    local rows, total = {}, 0
    local ok, items = pcall(gg.inventory.getItems, source)

    for _, row in pairs(ok and type(items) == "table" and items or {}) do
        if type(row) == "table" and row.name == item then
            local count = math.floor(tonumber(row.count or row.amount) or 0)
            local metadata = row.metadata or row.info
            local worth = type(metadata) == "table" and math.floor(tonumber(metadata.worth) or 0) or 0

            if count > 0 then
                rows[#rows + 1] = { slot = row.slot, count = count, metadata = metadata, worth = worth > 0 and worth or nil }
                total = total + count * (worth > 0 and worth or 1)
            end
        end
    end

    return rows, total
end

local function giveDirty(source, item, amount)
    amount = math.floor(amount)

    if amount <= 0 then return true end

    local bag = item == "markedbills"

    return gg.inventory.addItem(source, {
        item     = item,
        count    = bag and 1 or amount,
        metadata = bag and { worth = amount } or nil,
    }) == true
end

-- Takes `amount` of dirty money (gg_casino's Dirty Money Counter takes it the same way): the loose item a dollar each,
-- or the bags biggest first till it is covered, the change back as one bag with its worth. No dirty money item: the
-- framework's black account. False (nothing taken) when he has too little.
local function takeDirty(source, amount, reason)
    local item = gg.money.dirtyItem()

    if not item then return gg.framework.RemoveMoney(source, "black", amount, reason) == true end

    local rows, total = dirtyRows(source, item)

    if total < amount then return false end

    local bags = false

    for _, row in ipairs(rows) do
        if row.worth then bags = true end
    end

    if not bags then return gg.inventory.removeItem(source, { item = item, count = amount }) == true end

    table.sort(rows, function(a, b) return (a.worth or 1) > (b.worth or 1) end)

    local taken, left = {}, amount

    for _, row in ipairs(rows) do
        if left <= 0 then break end

        local each = row.worth or 1
        local n = math.min(row.count, math.ceil(left / each))
        local ok, removed = pcall(gg.inventory.removeItem, source, { item = item, count = n, slot = row.slot, metadata = row.worth and row.metadata or nil })

        if not ok or removed ~= true then
            -- what was taken goes back as it was
            for _, part in ipairs(taken) do
                pcall(gg.inventory.addItem, source, { item = item, count = part.count, metadata = part.row.worth and part.row.metadata or nil })
            end

            return false
        end

        taken[#taken + 1] = { row = row, count = n }
        left = left - n * each
    end

    -- the bags went over the price: the change back in one bag
    if left < 0 then giveDirty(source, item, -left) end

    return true
end

-- What he has in an account, in whole dollars (0 for an account that is not there).
function gg.money.balance(source, account)
    account = gg.money.account(account)

    if not account then return 0 end

    if account == "dirty" then
        local item = gg.money.dirtyItem()

        if item then
            local _, total = dirtyRows(source, item)

            return total
        end
    end

    local ok, have = pcall(gg.framework.GetMoney, source, frameworkAccount(account))
    have = ok and tonumber(have) or 0

    if have ~= have or have == math.huge then return 0 end

    return math.max(0, math.floor(have))
end

-- What he has in each account: { cash, bank, dirty }, for the confirm to open on one that covers the price (never shown).
function gg.money.wallet(source)
    return {
        cash  = gg.money.balance(source, "cash"),
        bank  = gg.money.balance(source, "bank"),
        dirty = gg.money.balance(source, "dirty"),
    }
end

-- Takes `amount` whole dollars (rounded down) from the account. True when paid ($0 is paid), false with nothing taken
-- when he has too little or the account is not one; a refused amount (amountOf) is false and one console line.
function gg.money.take(source, account, amount, reason)
    local asked = amount
    local why

    amount, why = amountOf(asked)

    if not amount then return refuse("take", asked, why, reason) end

    account = gg.money.account(account)

    if not account then return false end
    if amount == 0 then return true end
    if gg.money.balance(source, account) < amount then return false end
    if account == "dirty" then return takeDirty(source, amount, reason) end

    return gg.framework.RemoveMoney(source, account, amount, reason) == true
end

-- Pays `amount` whole dollars (rounded down) into the account: a sale, a reward, or a refund into the account the price
-- was taken from. True and the account it went into ('cash' when Dirty Money had nowhere to go); false when nothing
-- could be paid; a refused amount (amountOf) is false and one console line.
function gg.money.give(source, account, amount, reason)
    local asked = amount
    local why

    amount, why = amountOf(asked)

    if not amount then return refuse("give", asked, why, reason) end

    account = gg.money.account(account)

    if not account then return false end
    if amount == 0 then return true, account end

    if account == "dirty" then
        local item = gg.money.dirtyItem()

        if item then
            if giveDirty(source, item, amount) then return true, "dirty" end

            return false
        end
    end

    -- No dirty money item and no black account either (qbx_core and qb-core have none out of the box): the money goes
    -- into cash, so it still pays, and the console says why.
    for _, into in ipairs(account == "dirty" and { "dirty", "cash" } or { account }) do
        if gg.framework.AddMoney(source, frameworkAccount(into), amount, reason) == true then
            if into ~= account then
                local said = ("Dirty Money, but this server has no dirty money item (black_money, markedbills) or black account: paid $%d in cash."):format(amount)

                if gg.print and gg.print.warn then gg.print.warn(said) else print("[gg.money] " .. said) end
            end

            return true, into
        end
    end

    return false
end
