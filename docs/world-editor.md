# World Editor

The in-game editor for a GG job's positions, laid out like an engine's editor (Sag, 2026-12-11: "almost feeling
like you are inside the engine editing ... the goal is really optimal commands"). Every editor session belongs to
**one job**: it opens on that job and shows nothing of any other ("they shouldn't be able to edit hunting if they're
using the editor on Go Postal").

It opens only from the job's own location setup, never from a command (Sag, 2026-12-12: "we'll never have like GG
editor ... it's always going to be just something that's packed into the locations").

**Only what a job marks, all at once** (Sag, 2026-12-13: "What it really should be is more of just like a button on the
thing. So it'll be like edit routes ... I think we should mainly focus on just routes because that's more of like the
use case for it ... having all of the positions just automatically like pop up when you open it is kind of nice ...
it's got to be the same logic for every job"):

- A setting is in the editor when it says so: `editor = "Edit Routes"` (the words on its button) or `editor = true`
  ("Edit in World"). Mark the lists an owner edits often: delivery stops, pickups, drop-offs, box spots.
- Its button sits on the right of its row in `/ggsettings`, where the entries button is: **"11 entries ›"** still opens
  its rows (names, on/off), **"Edit Routes"** beside it opens the editor. Inside a row, its positions column carries the
  same button. A plain list of positions has the editor button alone.
- Every marked list of the job shows when the editor opens, on the one whose button was pressed.
- Nothing unmarked is ever in the editor: a ped keeps its position gizmo (`position_editor`), a vehicle bay or any other
  list its Studio tools (type or paste, Use My Position, Place New Point). A column of a marked list with
  `editor = false` stays out too.
- A script's own button (`ggOpenWorldEditor`, below) opens the same editor.

The Studio closes and comes back on that script when the editor is left. Neither opens while the script has unsaved
changes in the Studio.

Files: `core/server/world_editor.lua`, `core/client/world_editor.lua`, `web/src/surfaces/world/` (`WORLD_EDITOR.tsx`,
`WORLD_GIZMO.tsx`, `world.css`), `web/src/data/useWorldEditor.ts`, `web/public/editor/*.png` (the pins).

## The screen

| Where | What |
| --- | --- |
| Left: Explorer | the job's marked lists as a tree, with a search, an eye on each list (Alt-click: only this one) and **Show all**. At its foot, **Editor Settings** (Traffic and Peds on or off) |
| Right: Properties | the picked point: its area, X / Y / Z / Heading fields (arrow keys nudge, Shift more), Frame, Ground, Duplicate, 90°, Delete, Tab through its list. A clicked branch shows where Add puts new points |
| Right: Backups | this session's backup (Revert) and the job's last 15 (Restore) |
| Top | the tools (Select, Move, Add, Rotate), Snap, Undo (Ctrl Z), Redo, whether it is saved, and **Close** |
| Bottom | the camera keys and the fly speed (− and +) |

The panels are a little see-through, so the world shows behind them.

## The tree

The Explorer is built from what the job declares, so no job needs editor code of its own:

| Declared as | In the tree |
| --- | --- |
| `settings.shape.positions({...})` (a `list` of `coords`) | one list |
| a single `coords` setting | one spot (a pin that can be moved, never two) |
| a list of rows with position columns (`settings.column.positions`, a `coords` column) | the list, then a branch per value of its first `row_fields` enum (else its first enum column), then each row, then the row's columns. Boosting's places: Places > Car Theft > 1 · Rockford Hills > Spot / Points |
| a list of rows with a list of rows inside each row (a route's stops) | the same, with the inner list as one of the row's columns: one point per inner row. See "Lists inside rows" |
| `edit_mode = "polygon"` (zones), `view = "map"`, `server_only` | not shown: zones keep the Studio's own outline tools |

A row is named by its `label`, `name` or `title`, else by its number in its branch and the GTA area of its first
point ("2 · Mirror Park").

A list of 12 points or more that spans more than one area is grouped by GTA's regions and then their areas (a long
list of doors: Doors > East Los Santos > Mirror Park > #11). A list of 12 rows or more with no branch of its own is
grouped by region too, each row under the region most of its points are in, A to Z: Go Postal's Delivery Areas >
South Los Santos > Rancho > Houses / Businesses. Every point carries its area (`gg.places.area`,
GTA's own 86 districts in 9 regions; see `places.md`), shown in Properties and searchable in the Explorer.

Clicking a branch focuses it: its pins light up in its colour (the rest dim), the camera frames them, and Add puts new
points in it (a branch of several lists asks for one first). Each mission, row or list gets its own colour; a long
list is coloured by region, the same colours as the place map.

## Lists inside rows

A route often keeps its stops as a list of rows inside its own row: Garbage's routes have Areas (a Center each) and
Stops (a Position, a Stage and a Trash prop each), Bus's routes have Stops (a Bus Stop spot and Waiting Spots each).
Marking the outer list is enough:

```lua
settings.define("settings.routes.list", settings.shape.rows({
    group  = "routes",
    label  = "Routes",
    editor = "Edit Routes",
    item   = ROUTE_COLUMNS,   -- its `areas` and `stops` columns are lists of rows with a `coords` column
    ...
}))
```

| In each outer row | In the editor |
| --- | --- |
| the inner list's main spot (the `coords` column its `add_place` names, else its first) | one list per outer row, a point per inner row: Routes > Location Cleanup > Davis Pickup > Stops > #1, #2 |
| each inner row's other positions (a second `coords`, a points column) | a group of their own per inner row: Downtown Loop > Stops #3 · Waiting Spots |

- **Move** a point: that inner row's position (and heading) changes, nothing else of it.
- **Add** a point: a new inner row from the inner list's `item_default` (each column's own `default` where it has
  none), with a fresh key (`auto_key`, `unique_key`: the highest number + 1, as the Studio's Add) and its name
  numbered when another row has it ("New Stop 2"). Past `max_items` it is refused and says so.
- **Delete** a point: that inner row goes and the rest close up in order. Under `min_items` it is refused.
- **Ctrl+Z** on a delete brings the row back whole (Stage, prop and all), in its place.
- An inner list its `when` hides for a row (Garbage's Areas on a Location Cleanup) is not shown for that row.
- `editor = false` on the inner list, or on one of its columns, keeps it out. With the main spot kept out, no other
  spot takes its place: the rows can then only be added or removed in `/ggsettings`.
- The inner rows' other fields (Stage, Trash, Radius) stay in `/ggsettings`, which is refused while an admin holds the
  list here, as for any list. The hold, the backups, Too close, the areas and the live redraw are the same as for
  every other list.

A point is numbered by its place in the list (#3 is the third inner row with a position).

### Each point its own model (`point_model`)

An inner list can name one of its enum columns as each inner row's model (12-19, Sag on Garbage's stops: a stop is a bag,
a bin or a dumpster): `point_model = "prop"` on the inner list. Then:

- each point's ghost is its own model (the picked point, and the one being added), not the list's one `preview_object`;
- the picked point has a picker on the page, named by the column's label ("Trash"), with the column's options and a
  filter for long lists; picking saves that row's column, and Ctrl+Z takes it back;
- Add takes the picked point's model in that list (else the one last picked there, else `item_default`'s), and Ctrl+D
  copies it, so a run of dumpsters is one pick and a few clicks;
- a save writes only models the column allows (`allow_unlisted` lets any model name through).

The column must be an enum whose values are model names. Without `point_model` nothing changes.

## Camera (Roblox Studio's)

| Input | Does |
| --- | --- |
| Right mouse held | look around; with a point picked, orbit round it |
| Middle mouse held | pan |
| Wheel | zoom towards the cursor (or the picked point) |
| W A S D, Q / E | fly, down / up |
| Shift | slow |
| - / + (or the − + by the speed) | fly speed down / up (6 steps) |
| Right mouse + wheel | fly speed too |
| F | frame the picked point or the clicked branch |
| Tab / Shift+Tab | next / last point of the branch, with the camera gliding to it |

## Tools and keys

| Key | Does |
| --- | --- |
| 1 Select, 2 Move, 3 Add, 4 Rotate | the tool. Move and Rotate show handles (arrows, a ring) on the picked point |
| Left click | pick a pin; with Add, place a point (hold and drag to set its heading) |
| Ctrl+D | duplicate the picked point beside it |
| Ctrl+R / Ctrl+Shift+R | turn it 90° / back |
| G | put it on the ground |
| Delete, or the bin on the picked point's row | remove it; the rest of its list close up and renumber (a spot the job needs is moved, never emptied) |
| Ctrl+Z / Ctrl+Y | undo / redo, 100 steps across the session's lists |
| Snap | moves in 0.25 m steps and turns in 15° steps |
| Esc | stop adding, let go of the point, leave the branch, then leave the editor |

## Options a list can carry

| Option | Effect |
| --- | --- |
| `preview_model` (or `preview_object.model`) | what each point stands for, shown on the cursor while adding and on the picked point: a ped (a stand spot), a vehicle or a prop. No model: a plain ped |
| `preview` (a scene) | what is really at the point, instead of a stand-in ped (Sag 12-12: "for this one we just want to pass like a box ... Sometimes it might be like a whole scene ... a ped holding, or like a ped interacting, doing an animation while looking at a box"). See below |
| `editor = "Edit Routes"` / `true` (on the setting) | puts the list in the editor, those words on its button in /ggsettings (`true`: "Edit in World"). Unmarked lists are never in it |
| `editor = false` (on a column) | keeps that column of a marked list out (a list inside its rows too, or one of that list's columns) |
| `min_gap` | metres two shown points may come to each other (else 0.75). Closer points draw red, say **Too close** in the tree (a list: how many), and the picked one names the point it is near ("1.2 m from Houses 7: keep points 3 m apart"); a new one there is refused |
| `heading = false` | plain points (vector3): saved with heading 0, never turned |
| `nullable = true` (a single spot) | the spot may be removed |
| `editor_icon` | the pin's face (`dot`, `house`, `store`, `car`, `person`, `box`); else read from the list's words |

## A scene at the point (`preview`)

A list (`settings.define`) or a position column (`settings.column.positions(key, label, { preview = ... })`) can say
what stands at each of its points. Every field is optional but one of `model` or `ped`:

```lua
preview = {
    model    = "gg_gopostal_pkg_box_s_vinewood", -- the thing at the point: a prop, a vehicle or a ped
    fallback = "prop_cs_cardbox_01",              -- a stock model when `model` is not streamed on this server
    offset   = { x = 0.0, y = 0.0, z = 0.0 },     -- metres from the point: x to its right, y ahead, z up
    heading  = 0.0,                               -- turned from the point's heading
    ground   = true,                              -- set on the ground found under it (within 1 m); false: at the point's own height
    ped = {                                       -- someone beside it
        model = "s_m_m_postal_01", offset = { x = 0.0, y = -0.9 }, heading = 180.0,
        anim = { dict = "anim@heists@box_carry@", clip = "idle", flag = 49 }, -- or scenario = "WORLD_HUMAN_CLIPBOARD"
        hold = { model = "prop_cs_cardbox_01", bone = 28422, offset = { x = 0.0, y = 0.0, z = 0.0 }, rotation = { x = 0.0, y = 0.0, z = 0.0 } },
    },
}
```

A stand spot's floor is 1 m under the point (the ped root), so a box at a doorstep sits on the step. The thing is
outlined green, or red where the point is too close to another. A scene whose models cannot load is not tried again:
the points are drawn without it. Go Postal's Delivery Areas: a small parcel box at each house, a big one at each
business, with the stock boxes standing in when its props pack is not on the server.

## What stands at a point (`shows`, 12-24)

Sag: "when I hit on spot, it's spawning a ped instead of the car that would be there ... if we're gonna make this editor
work for all of them, it's gonna have to be like that". A list or a position column says what the job really puts there.
Everything in the clicked branch within 70 m of the camera stands there as itself, and so does what belongs with the
picked point (the customer beside a picked car). `shows` is a table, or a function read each time the editor asks, so it
follows the job's own settings (the server's own contract cars, its own riders).

```lua
shows = { models = { "sultan", "asea" }, root = false, lift = 0.5 }              -- cars, taking turns along the list
shows = { model = "v_corp_banktrolley", root = true, with = { { model = "xm_prop_x17_bag_01b", offset = { x = 0, y = 0, z = 0.2 }, heading = 90 } } }
shows = { by = "contract", looks = { flat_tire = {...}, military = {...} }, default = {...} }   -- each row its own (by = { "a", "b" }: "a/b")
shows = { area = { radius = 100, radius_key = "radius" } }                        -- a ring, no stand-in; the row's own radius
shows = { root = true, area = { radius = 3, find = { label = "ATM", models = { "prop_atm_01" } } } }  -- takes a prop of the map's
```

| Field | Means |
| --- | --- |
| `models` / `model`, `fallback` | vehicles, peds or props; several take turns, the same one at the same point |
| `scenarios` | what its peds do |
| `with` | props fixed on the thing, as the job fixes them |
| `root` | true: points are kept a metre over the floor (a ped's root), whatever stands there. Left out: only peds' are |
| `lift` | metres over the ground a new point is kept (cars the job saves by their middle: 0.5) |
| `area` | a ring on the ground. With `find`, a line to the prop it reaches, red and a warning when there is none |

A nested list with `nest = "Stop"` is a branch per inner row (Bus: Route > Stop 3 > Bus Stop, Waiting Spots). A column
named `ped_...` or `blip_...` never sorts the rows. Check: `tools/editorlooks.test.lua`.

## How points are saved

- A stand spot (a ped list) is the ped's root, 1 m over the ground under the cursor, as every job reads it.
- A vehicle or prop spot is the ground point itself (the ghost is lifted by the model's own height to show it).
- A moved point keeps its own height over the ground.
- Points kept as tables or as FiveM vectors are read alike.
- Every change is saved at once through the job's own `ggSettingsApply`, as the admin, and applied live.

## Backups

The first change a session makes to a list keeps that list as it was, in the session's backup (gg_lib's resource KVP,
`gg_editor_backups:<job>`, the last 15 per job). **Revert** puts the whole session back; **Restore** puts back any
older backup. A restore first keeps what is there now as a backup of its own, so it can be undone too, and waits while
another admin holds one of its lists. Admins who may only view a job see its backups but cannot restore them.

## One admin per list

Picking a list to edit holds it: anyone else sees who is editing it and cannot change it, in the editor or in
`/ggsettings` (a Studio save to a held list is refused with the holder's name). The hold goes when he picks another
list, leaves the editor, drops, or does nothing for 15 minutes.

## Live between admins

Sag, 2026-12-12: "whenever things are being edited, it syncs with all clients that are admins that could be on there.
Just so like two admins can't break it or change the same thing." Every save or reset of a script's settings, from
anywhere (this editor, `/ggsettings`, a restore), reaches at once every admin with `/ggsettings` open who may see
that script and every World Editor open on that job (`core/server/settings_live.lua`, told by the script's own store):

- an editor redraws those lists;
- the Studio page takes the new values. A setting the admin has an unsaved edit of keeps his edit on screen, marked
  with who saved it, and his Save is refused until he undoes his edit and sees theirs; his other changes save as usual.

The admin who made the change is left out (his page has it). A page older than the script's revision is still refused
by the store itself.

## From a script

```lua
-- server: open the editor for a player on one of this script's lists (row and column for a row's positions)
exports.gg_lib:ggOpenWorldEditor(source, { resource = GetCurrentResourceName(), path = "settings.depot.van_bays" })

-- client
exports.gg_lib:ggOpenWorldEditor({ resource = GetCurrentResourceName(), path = "settings.routes.areas", row = 2, column = "doors" })
```

It opens with every list the script marked, on the one named. A list that is not marked (`editor`) never opens.

The editor runs in gg_lib's editor routing bucket, with its traffic and peds on or off for everyone in it (Editor
Settings).
