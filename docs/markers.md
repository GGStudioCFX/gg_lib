# Markers

The dot, circle and pin over a job's things: its work vehicle, a dumpster, a keycard reader.

[← back to the README](../README.md)

---

## Three priorities

| Priority | At rest | Looked at | Off screen |
| --- | --- | --- | --- |
| `low` | a small dot | a hairline and the words beside it | nothing |
| `mid` (the default) | a circle with its icon | the circle grows into the pin, the words under its tip | nothing |
| `high` | the same circle | the same, plus the distance | parked on the screen edge as the circle, with an arrow and the distance |

Words show only while the player looks at it (its point near the middle of the screen); standing next to it is
not looking. Behind a wall it dims (or hides, with `walls` off). It shows within 25 m, fading over the last 4.
Three opt-in options change that for one marker (12-21, the electrician): `pin = true` (the pin at rest),
`walls = "through"` (full strength behind things) and `fade = false` (no fading); every other marker is as before.

```lua
local id = gg.markers.add({
    coords   = vector3(441.2, -981.9, 30.7),
    priority = "low",
    label    = "Swipe keycard",
    icon     = "fa-credit-card",
    accent   = "#3fa3d1",
})

gg.markers.remove(id)
```

## The work vehicle

A job puts a marker on the vehicle it spawned for the shift. It hides while the player drives it, sits at `mid`
the rest of the time, and goes `high` when the player presses the job's Find (or Mark) key, so it parks on the
screen edge pointing the way until they get there; then it goes back to `mid` by itself.

```lua
-- the shift's van is out
local vanMark = gg.markers.add({
    entity     = van,
    priority   = "mid",            -- the circle; looked at, the pin and "Your van"
    label      = "Your van",
    icon       = "fa-van-shuttle",
    accent     = Config.accent,
    hideInside = true,             -- gone while they sit in it, back when they get out
})

-- Find / Mark: high until they are within 6 m of it or get in it
local function findVan()
    gg.markers.update(vanMark, { priority = "high", untilNear = 6.0 })
end

-- optional: told when it went back to mid (they got there)
gg.markers.onReached(function(id)
    if id == vanMark then --[[ e.g. let Find be pressed again ]] end
end)

-- the van is returned, or the shift ends
gg.markers.remove(vanMark)
```

`gg.markers.update(vanMark, { priority = "mid" })` ends a Find early. `low` is the plain dot, for a job that
wants only that on its vehicle.

### Getting them to it the first time

`gg.markers.workVehicle` shows the way to a vehicle that was just brought out, and is gone for good once it has been
boarded: the pin with its words while it is on screen, the screen edge with an arrow and the distance while it is not.

```lua
local mark = gg.markers.workVehicle({
    netid  = net,                -- or entity
    label  = "Your van",
    icon   = "fa-van-shuttle",
    accent = Config.accent,
    style  = "pin",              -- "pin" | "circle" | "dot" | "off", or a function giving one
    crew   = true,               -- the first one in ends it for the whole crew
})

mark:raise()    -- Find / Mark: back until they are 6 m from it or in it
mark:remove()   -- the vehicle is returned, or the shift ends
```

## Calls

| Call | What it does |
| --- | --- |
| `add(opts)` | Place one and get its id back; with `opts.id` of one it has, change that one |
| `update(id, fields)` | Change only the keys given; `false` takes one away |
| `remove(id)` / `clear()` | Take one away, or all of this script's |
| `has(id)` | Whether it is placed |
| `set(key, value)` / `get(key)` | This script's settings (below) |
| `onReached(fn)` | `fn(id)` when a marker given `untilNear` has gone back to its own priority |

Ids are scoped to the script that placed them, and a script's markers go when it stops.

| Option | |
| --- | --- |
| `entity` or `coords` | What it marks: an entity handle, or a point (`vector3`, marked at the spot itself) |
| `priority` | `low`, `mid` or `high` |
| `label` | The words shown while it is looked at |
| `icon` | One of the [icons](#icons) below, by its name or a Font Awesome name; anything else draws a spot |
| `accent` | `#rrggbb` or `rgb(r, g, b)`; default this script's `accent` setting |
| `range` | Metres it shows within (25) |
| `hideInside` | An entity marker hides while the player sits in that vehicle |
| `untilNear` | With a priority: back to the priority it had once the player is this many metres from it (or in it) |
| `bone`, `offset`, `lift` | Where on the entity: a bone name, a point in its own space, metres above (0.12) |
| `pin` | `true` shows the pin at rest on screen, its tip on the point (the words still only while looked at; parked on the edge it stays the circle) |
| `words` | `true`: the words show at rest too, not only while looked at (`mid` and `high`) |
| `walls` | This marker behind something: `"through"` at full strength, `"dim"` (or `true`) dimmed, `"hide"` (or `false`) gone; without it, the script's `walls` setting |
| `fade` | `false`: no fading. Whole in range, gone past it, no easing in or out |

| Setting | |
| --- | --- |
| `enabled` | `false` hides every marker of this script (the job's own markers setting) |
| `walls` | `true` dims a marker behind something; `false` hides it; `"through"` shows it at full strength |
| `distance` | Show the distance (on `high`) |
| `units` | `m`, `ft` or `yd` |
| `accent` | The colour for markers given none |

## Icons

The icon in the circle and the pin. Give its name, or the Font Awesome name a job already uses
(`fa-truck-pickup`, `fa-solid fa-taxi`, `fas fa-bus` all work).

| Name | Draws | Font Awesome names that find it |
| --- | --- | --- |
| `car` | a car | `fa-car`, `fa-car-side`, `fa-car-rear`, `fa-car-on` |
| `van` | a box van | `fa-truck`, `fa-van-shuttle`, `fa-truck-moving`, `fa-truck-fast` |
| `truck` | a pickup or service truck | `fa-truck-pickup`, `fa-truck-field`, `fa-truck-monster` |
| `tow` | a flatbed with a car on it | `fa-truck-ramp-box`, `fa-trailer` (and `flatbed`, `wrecker`) |
| `taxi` | a taxi | `fa-taxi` (and `cab`) |
| `bus` | a bus | `fa-bus`, `fa-bus-simple` |
| `garbage` | a garbage truck | `garbage-truck` |
| `dumpster` | a dumpster | `fa-dumpster`, `fa-trash`, `fa-trash-can`, `fa-recycle` |
| `box` | a parcel | `fa-box`, `fa-box-open`, `fa-boxes-stacked` |
| `money` | a banknote | `fa-money-bill`, `fa-sack-dollar`, `fa-vault`, `fa-credit-card` |
| `wrench` | a wrench | `fa-wrench`, `fa-screwdriver-wrench`, `fa-toolbox` |
| `pickup` | an arrow up out of a tray | `fa-arrow-up-from-bracket`, `fa-person-arrow-up-from-line`, `fa-hand-holding` |
| `dropoff` | an arrow down into a tray | `fa-download`, `fa-flag-checkered`, `fa-person-arrow-down-to-line` |
| `person` | a rider | `fa-user`, `fa-person-walking` (and `rider`, `passenger`) |
| `keycard` | a keycard on its clip | `fa-id-badge`, `fa-id-card`, `fa-key` |
| `spot` | a map pin (anything else) | `fa-location-dot` |

The icons are solid glyphs in the pin's ink: most from Font Awesome Free (CC BY 4.0), the truck, tow and
garbage truck our own in its style.

## How it draws

The game draws every marker itself, in the frame it works out where the thing is: a world point is drawn at
its own draw origin, so a marker moves with the camera exactly like the thing it marks, with no delay and
nothing catching up. No NUI page and no DUI. One gg_lib thread draws every script's markers, only while one
exists, and sleeps while all of them are out of range or the player sits in the one marked. A marker costs
7 to 9 natives a frame at rest, about 20 while its words show.

Waypoints ([gg.waypoint](waypoints.md)) are the route billboards with a distance far out in the world; markers
are the close, small ones on the things a player works with.
