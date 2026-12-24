# gg.payout: pay that waits at the depot

By default a finished job pays at once. An owner who turns on Collect Pay in Person has it wait at the
depot instead, and the worker collects it there (Sag, 2026-12-23):

| mode | what the worker sees |
| --- | --- |
| `table` | A small square table at the depot with one pile of cash for every finished job not yet collected (up to five: an open cash case, a cash bag, a roll of notes, two money bags). The worker clicks it, steps up to its nearest edge and takes the pay in one quick grab. |
| `ped` | The depot ped hands the pay over in an envelope when the worker picks Collect Money on him. Until then it is in his pocket and he goes on with what he was doing. |
| `instant` | Paid the moment the job ends, as before. |

Everything is stock GTA V, nothing is streamed: the table `prop_rub_table_01` (every build), the piles
`prop_cash_case_01`, `h4_prop_h4_cash_bag_01a`, `ex_cash_roll_01` and `prop_poly_bag_money` (a build
without a DLC pile shows `prop_cash_pile_01` in its place), `bkr_prop_money_wrapped_01` in the hand,
and the one-hand grab `anim@scripted@player@freemode@gen_grab@male@` (`mp_common` before build 2802).
The ped hands over `prop_cash_envelope_01`.

The table and the pay on it are client-only objects: only the worker sees their own pay. The
worker's own moves are ordinary scripted anims, so the players around see them.

The ledger is `gg_studio_job_payouts` (one row per worker and job), so pay survives a job restart,
a log-off and a server restart. The ledger is cleared before anything is paid, and put back if the
job's pay function fails, so a pay can never be taken twice.

## Server

```lua
gg.payout.setup({
    job    = "gg_busjob",                       -- ledger key (default: the resource)
    pay    = function(source, owed) ... end,    -- pays { money, experience, count, data }; returns a table or false, err
    points = function(source) return {{ id = 1, x = .., y = .., z = .., mode = "table" }} end,
    reach  = 4.0,                               -- metres from a point that count as there
    collected = function(source, result, taken) end, -- counters, notices
})

gg.payout.add(source, { money = 820, experience = 140, data = { stops = 12 } })   -- waits at the depot
gg.payout.add(source, { money = 820, experience = 140 }, { instant = true })      -- paid now
gg.payout.owed(source)  -- { money, experience, count }
gg.payout.collect(source, pointId, anywhere)  -- what the client callback runs
```

`add` pushes the new total to the worker's game (`<resource>:payout:owed`).

## Client

```lua
gg.payout.setup({
    label = locale("payout.collect"), icon = "fas fa-envelope", reach = 2.0,
    caseFrom   = function() return cfg.payout.case_from end,
    bagFrom    = nil,                    -- default: a third of caseFrom
    canCollect = function() return not bus.working end,
    collected  = function(result) end,   -- notify, refresh the tablet
    refused    = function(code) end,     -- not_ready, nothing_owed, too_far, busy, failed
    changed    = function(owed) end,     -- the total changed
})

gg.payout.table(depotIndex, vector4(x, y, z, heading))  -- a table depot (ground position)
gg.payout.removeTable(depotIndex); gg.payout.clearTables()
gg.payout.ped(depotIndex, ped, "WORLD_HUMAN_CLIPBOARD")      -- when the job spawns its depot ped on ped pay
gg.payout.removePed(depotIndex)                              -- ped deleted, or the depot is not on ped pay
gg.payout.fromPed(depotIndex, ped, "WORLD_HUMAN_CLIPBOARD")  -- from the depot ped's Collect Pay target
gg.payout.held(depotIndex)                                   -- "envelope" | "bag" | "case" | nil
gg.payout.collect(depotIndex)  -- what the table's target does; false when out of reach
gg.payout.owed(); gg.payout.busy()
```

Tables are built within 45 m and taken down past 55 m. The pay is collected from any side.

`gg.payout.piles(owed)` (shared) is how many piles a pay shows. `gg.payout.pick(money, caseFrom, bagFrom)`
(shared) sizes the pay; `gg.payout.inHand` is what the ped holds for it: always `envelope`.

## The ped hand-over (ped mode)

All base game; the numbers are `payout.HAND`, `payout.GIVE` and `payout.HOLD` in shared.lua.

1. The pay stays in his pocket while he works; his Collect Money target is always there.
2. **Hand-over.** The worker picks Collect Money on him (`gg.payout.fromPed`) from up to `REACH` m: they turn to each
   other, the envelope comes out in his right hand (`GIVE.show`), changes hands (`GIVE.take`) and goes into the
   worker's pocket (`GIVE.pocket`). Nobody is walked to a mark. A refusal leaves it with him.

A resource passes `waits` to the server side: with collecting off, pay left from before is paid at once on load.

## Settings

`gg.payout.previewParts()` returns every pile for a settings `preview_object.with`, so placing a pay
table in /ggsettings shows the whole set:

```lua
preview_object = { model = gg.payout.TABLES[1].model, with = gg.payout.previewParts() }
```

## Not done yet

- The hold and the hand-over of 2026-12-23 are tested offline only: check the pay sits right in the hand in game
  and tune `payout.HAND`.
