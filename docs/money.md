# Money

One way for every GG script to price something in Cash, Bank or Dirty Money: the owner turns on which accounts a
price takes, the player picks one when he confirms, and the server takes it from there.

[← back to the README](../README.md)

---

## Three accounts

| Account | What it is |
| --- | --- |
| `cash` | The framework's cash |
| `bank` | The framework's bank |
| `dirty` | The inventory's dirty money item when it has one, else the framework's black account |

`black`, `black_money` and `dirty_money` all mean `dirty`, so older settings (and gg_lib's own Cash / Bank /
Black Money list) keep working.

Dirty money is taken the way GG Studio's Hunting and the casino's Dirty Money Counter take it:

| Server | Dirty money is | Taking $X | Paying $X |
| --- | --- | --- | --- |
| ox_inventory with `black_money` | the `black_money` item, a dollar each | X of them | X of them |
| `markedbills` (QBCore, Qbox) | bags, each with its worth on it (`metadata.worth`, or `info.worth`) | the bags, biggest first, till X is covered; the change back as one bag | one bag worth X |
| neither (ESX) | the framework's `black_money` account | X off the account | X onto the account |

If a bag will not come out part way through, the bags already taken go back and nothing is paid. When a server has
no dirty money item and no black account either (qb-core and qbx_core have none out of the box), dirty money paid
to the player goes into cash and the server console says why; taking dirty money there always fails.

## A purchase, start to finish

```lua
-- The owner's toggles for this price, from your schema (Cash / Bank / Dirty Money).
local setting = cfg.shop.thermite.pay   -- { cash = true, bank = false, dirty = true }

-- What the confirm offers, and what the player has in each (to open on one that covers the price; never shown).
local offer  = gg.money.allowed(setting)        -- { "cash", "dirty" }
local wallet = gg.money.wallet(source)          -- { cash = 1200, bank = 9000, dirty = 300 }

-- The player confirmed and sent his pick. Check it on the server: a page can send anything.
local account = gg.money.pick(setting, picked)  -- nil when that account is off
if not account then return false end

if not gg.money.take(source, account, price, "thermite") then
    return false -- not enough in that account; nothing was taken
end

if not gg.inventory.addItem(source, { item = "gg_thermite", count = 1 }) then
    gg.money.give(source, account, price, "thermite refund") -- back where it came from
    return false
end
```

Keep the account a price was taken from wherever a refund can come later (a deposit, a rental, a tracker's unused
time): a refund goes back into that account, never into another.

## Calls

Server only, except `allowed`, `pick`, `account` and `dollars`, which also work in a script's client.

| Call | What it does |
| --- | --- |
| `gg.money.balance(src, account)` | What he has, in whole dollars (0 for an account that is not one) |
| `gg.money.wallet(src)` | `{ cash, bank, dirty }`, each in whole dollars |
| `gg.money.take(src, account, amount, reason?)` | Takes the amount; `true` when paid, `false` with nothing taken when he has too little |
| `gg.money.give(src, account, amount, reason?)` | Pays the amount in; `true` and the account it went into (`"cash"` when dirty money had nowhere to go), `false` when nothing could be paid |
| `gg.money.allowed(setting, fallback?)` | The accounts a price takes, always in the order cash, bank, dirty |
| `gg.money.pick(setting, chosen, fallback?)` | The player's pick when the setting allows it, else `nil` |
| `gg.money.dirtyItem()` | `"black_money"`, `"markedbills"` or `nil`: this server's dirty money item |
| `gg.money.account(name)` | `"cash"`, `"bank"`, `"dirty"` or `nil` for any of their names |
| `gg.money.dollars(amount)` | Whole dollars, rounded down; `nil` for anything not a number, NaN or infinity (never $0) |

Every amount is whole dollars, rounded down, and checked on the server. It has to be a number of 0 or more (or a
string of one, such as `"250"`): `nil`, `"abc"`, a table, NaN, infinity, anything below 0 and anything under $1
but over 0 (`0.5`) are refused. `take` and `give` then return `false`, move nothing, and print one console line
naming your script, the call, the amount and the reason you passed. A non-number never goes through as free. Only a
real 0 is paid without moving anything (a free rental).

## The owner's setting

`gg.money.allowed` reads any of these:

| Setting | Allows |
| --- | --- |
| `{ cash = true, bank = false, dirty = true }` | the three toggles (`black` for dirty works too) |
| `{ "cash", "dirty" }` | a list |
| `"cash"`, `"bank"` or `"dirty"` | that one |
| `"either"` | cash or bank |
| `"all"` | all three |

Every toggle off (or no setting) gives the `fallback` you pass, in any of the same shapes, else cash: a price is never
left with no way to pay.
