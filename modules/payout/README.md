# gg.payout: pay that waits at the depot

A finished job does not drop money into the worker's pocket. It waits at the depot and the worker
collects it in person. Each depot picks how (an owner setting, one per depot):

| mode | what the worker sees |
| --- | --- |
| `table` | A small square table at the depot with one pile of cash for every finished job not yet collected (up to five: an open cash case, a cash bag, a roll of notes, two money bags). The worker clicks it, steps up to its nearest edge and takes the pay in one quick grab. |
| `ped` | The depot ped holds the pay while it is owed and the worker is near, and hands it over: an envelope from his pocket, a money bag from a third of the job's Briefcase From amount, or the briefcase from it (the bag and case wait on the ground beside him and he picks them up). The worker clicks his Collect Pay, steps onto the mark in front of him and both play the paired give and take. |
| `instant` | Paid the moment the job ends, as before. |

Everything is stock GTA V, nothing is streamed: the table `prop_rub_table_01` (every build), the piles
`prop_cash_case_01`, `h4_prop_h4_cash_bag_01a`, `ex_cash_roll_01` and `prop_poly_bag_money` (a build
without a DLC pile shows `prop_cash_pile_01` in its place), `bkr_prop_money_wrapped_01` in the hand,
and the one-hand grab `anim@scripted@player@freemode@gen_grab@male@` (`mp_common` before build 2802).
The ped hands over `prop_cash_envelope_01`, `prop_poly_bag_money` or `prop_ld_case_01`.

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
    label = locale("payout.collect"), icon = "fas fa-sack-dollar", reach = 2.0,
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
(shared) is what a ped pay comes in: `envelope`, `bag` or `case`.

## The ped hand-over (ped mode)

All base game; times are the clips' own (`payout.HAND`, `payout.GIVE`, `payout.HOLD` in shared.lua).

1. **Hold.** A registered ped (`gg.payout.ped`) watches the worker every 500 ms. Pay owed, the worker within
   12 m and free to collect: he leaves his scenario (its own exit, up to 3 s) and takes the pay out.
   - Envelope `prop_cash_envelope_01`: `amb@world_human_stand_mobile@male@text@enter` / `enter`, in the
     right hand (PH_R_Hand 28422) at 1.32 s, then the `text@base` / `base` loop from 2.4 s.
   - Money bag `prop_poly_bag_money` (from a third of Briefcase From) or briefcase `prop_ld_case_01`
     (from Briefcase From): it waits on the ground 0.2 m right and 0.4 m in front of him once the worker
     is within 30 m; he picks it up with `pickup_object` / `pickup_low` (in hand on bone 57005 at
     0.84 s, clip 1.867 s), then holds it with `missheistdocksprep1hold_cellphone` / `hold_cellphone`
     (flag 49).
   He looks at the worker and, within 6 m and more than 30 degrees off, turns to face them (at most
   every 2 s; he is unfrozen only for the turn).
2. **Put away.** The worker past 16 m, nothing owed, or the amount crosses into another kind: the
   envelope goes back with `text@exit` / `exit` (gone at 1.275 s, clip 2.833 s); the bag or case goes back
   on its spot with `pickup_object` / `putdown_low` (released at 1.77 s, clip 3.533 s) and is deleted past
   35 m or when nothing is owed. He turns back to his own heading and starts his scenario again.
3. **Hand-over** (`gg.payout.fromPed`, his Collect Pay target). He holds the right pay (taken out now
   if not), faces the worker, and the worker walks onto the mark 0.932 m in front of him and 0.017 m to
   his right, facing him (the clips' own scene offsets); more than 0.35 m off is `too_far`. Then the
   server collect (ledger unchanged); a refusal leaves him holding. On ok both play `mp_common`
   `givetake1_a` (him) / `givetake1_b` (worker), 3.333 s, started in the same frame. At 1.2 s the pay
   moves to the worker's same bone and `LOCAL_PLYR_CASH_COUNTER_INCREASE` /
   `DLC_HEISTS_GENERAL_FRONTEND_SOUNDS` plays from the worker. At 2.0 s the envelope goes in the
   worker's pocket (`text@enter` to 1.4 s, gone at 1.32 s); a bag or case stays in hand
   (`hold_cellphone` grip) until the worker gets in a vehicle, walks 40 m, swims, dies or 60 s pass.
   At 3.333 s he turns back to his scenario.

Before 1.0.32 the carry played `missheistdocksprep1hold_cellphone` / `static`, which does not exist:
the carry pose never played.

## Settings

`gg.payout.previewParts()` returns every pile for a settings `preview_object.with`, so placing a pay
table in /ggsettings shows the whole set:

```lua
preview_object = { model = gg.payout.TABLES[1].model, with = gg.payout.previewParts() }
```

## Not done yet

- Nothing here has been seen in game since the table went small (2026-11-09). The ped hold and the
  paired hand-over (1.0.32) are tested offline only (`knowledge/source/gg_lib/payout.test.lua`); the bag
  and case may jump at the take frame (the two hands' 57005 frames differ): tune `payout.HAND` offsets.
