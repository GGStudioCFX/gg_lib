# Job panel

The panel every GG job shows at the screen's edge: the job, its step, its keys and what it pays.

[← back to the README](../README.md)

---

## Where it sits

**Server:** Script Studio > gg_lib > Job Panel sets where every panel starts (Job Panel Side, Job Panel
Position).

**Each player:** hold the panel's key (the one that hides and shows it, H on the jobs) for a moment. The
panel comes up framed with a small bar: drag it up or down, pick Left or Right (or the arrow keys), then
Save. Reset goes back to the server's place, Cancel or Esc keeps the old one. The place is kept on the
player's own machine and every job's panel uses it. A script can open the same editor from its own UI
with `gg.panel.editPosition()`.

## Hidden

Folded away, the panel is a small chip: its key in the job's accent and the job's icon (or drawn mark) beside it, on
a dark chip with an accent rim, no job name. A job that wants words after the icon gives `job.tag` (none by default):

```lua
gg.panel.show({ job = { mark = "bus", label = "Bus", tag = "Route 4" }, toggleBind = "panel", ... })
```

A payout while it is folded shows as one quiet line under the chip (`+$185 +40 XP`) for a moment, not the
whole card.

## Docking beside it

A job's own UI that sits beside the panel (a menu next to it) reads where the panel is, in vh, and follows it when
it opens, folds, moves or is reset:

```lua
local layout = gg.panel.layout()
-- { shown = true, folded = true, side = "right", top = 46.3, width = 2.8, height = 2.8, inset = 1.2 }

gg.panel.onLayout(function(layout)
    SendNUIMessage({ action = "panel_layout", data = layout })
end)
```

- `shown`: false while no panel is up (then the sizes are 0).
- `folded`: true when only the key cap shows; the box is then the cap's, else the open panel's.
- `side`: `"right"` or `"left"`; `inset`: the gap from that side of the screen.
- `top`, `width`, `height`: the box, from the top of the screen.

Every value is in vh, so a page lays itself out with the same numbers (`right: calc(${inset + width}vh + 1vh)`).
The event is `gg_lib:panel:layout` (a client event, the same table). It does not fire while the player is
dragging the panel, only for the place they save.

## Short numbers

From 100,000 a running total is written short: 491K, 1.25M, $491K. Three figures at most, cut down and
never rounded up (199,999 is 199K), with the server's decimal mark and its language's marks (491 Tsd.,
1,25 Mio., 49.1万). The jobs tablet writes them the same way. The panel shortens figures written with
`gg.util.formatMoney` / `formatNumber` by itself; a script writes its own with:

```lua
gg.util.formatMoneyShort(491250)    -- "$491K"
gg.util.formatNumberShort(1250000)  -- "1.25M"
```

An amount a player agrees to (a confirm, an input) keeps every digit: `gg.util.formatMoney`.

## Job vehicles on the map

A blip from `gg.blip.createVehicleBlip` leaves the minimap and the big map while the player sits in that
vehicle and comes back when they get out (`data.inside = true` keeps it). A blip a script made itself:

```lua
local blip = AddBlipForEntity(vehicle)
if gg.blip.hideInside then gg.blip.hideInside(blip, vehicle) end
```

In the world, the same vehicle gets a marker that hides while they drive it and goes to the screen edge when
they press Find: [Markers, the work vehicle](markers.md#the-work-vehicle).

## The uniform

`gg.player.changeOutfit(clothing, { done = function(on) end })` changes the uniform piece by piece: on
from the feet up (shoes, trousers, then the shirt and what is worn on it, then the head), off from the top
down, each with GTA's own clothing clip. It toggles like `gg.player.setClothing` (one record for both),
answers at once with how long it takes, and `done(on)` runs at the end. `gg.player.changeOutfitMs(clothing)`
says the length beforehand. A job keeps the old call for an older gg_lib:

```lua
if gg.player.changeOutfit then gg.player.changeOutfit(outfit, { done = finish }) else gg.player.setClothing(outfit) end
```
