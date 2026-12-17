# Places: GTA's own spots, ready for job configs

`gg.places` is a library of about 26,600 places that GTA's map already holds, read from the game's own map files:
house mailboxes, street post boxes, newspaper stands, shop, bank and service doorways, ATMs, dumpsters, skips,
street bins, bus shelters, fuel pumps, vending machines, electrical boxes, parking spaces, truck bays, loading yards
and container yards. A job picks its stops from it instead of someone walking the map with a coordinate command.

Server only. The data is `data/places/<kind>.json` (read with `LoadResourceFile`, never sent to clients); `index.json`
lists the kinds and counts.

## A place

| field | what |
|---|---|
| `id` | `<kind>_<x>_<y>` (`_b`, `_c`... when two round to the same metre) |
| `kind` | `mailbox`, `postbox`, `news_stand`, `entrance`, `front_door`, `utility_door`, `atm`, `dumpster`, `skip`, `bin`, `bus_shelter`, `fuel_pump`, `vending`, `elecbox`, `parking`, `truck_bay`, `loading_yard`, `container_yard` |
| `coords` | `vector4`: the object (prop origin) or the doorway (bottom centre), GTA heading |
| `stand` | `vector4`: where a ped stands to use it, facing it. z is the ped's root (ground + 1.0), as `GetEntityCoords(PlayerPedId())` reads |
| `exact` | `true` when `stand` is GTA's own use point (ATMs, bus seats, doorways); otherwise worked out from the road side |
| `curb` | `vector4` or nil: where a vehicle stops for it, on the nearest drivable lane on its side, heading the way that lane drives |
| `curbDist` | metres from `curb` to the place |
| `area`, `zone`, `street` | the area its spot is in ("Mirror Park", see Areas below), GTA's zone code ("MIRR"), the street of the curb lane |
| `model` | the prop model, for objects |
| `label`, `type` | doorways: the business ("24/7", "Fleeca bank", "Ammu-Nation") and its type (`shop`, `bank`, `service`, `bar`, `garage`, `industrial`, `office`, `house`, `other`) |
| `extra` | per kind: `len`/`width` (bays), `count` (yards), `interior`, `vehicleDoor`, `dlc` |

Positions are exact. `stand` and `curb` are derived: a job's validator checks them in game before they become shipped
defaults.

## Server API

```lua
gg.places.kinds()                 -- { { kind, label, jobs, count }, ... }
gg.places.areas("mailbox")        -- { ["Mirror Park"] = 64, ... }
gg.places.get("atm_-204_-861")    -- one place
gg.places.find(opts)              -- a list of places
gg.places.toRows(list, "curb")    -- { { x, y, z, heading }, ... } for settings.shape.positions defaults
```

`find` options:

| option | |
|---|---|
| `kind` | `"mailbox"` or a list. `"entrance:shop"`, `"entrance:24/7"`, `"entrance:bank"` filter doorways by type or business |
| `area` | an area name or zone code, or a list |
| `region` | a region id (`"north"`, `"south"`...), or a list |
| `near`, `radius` | a `vector3` or `{ x, y }`, metres (default 500) |
| `curb` | `false` keeps places with no vehicle stop (default: only places a vehicle reaches) |
| `curbMax` | the vehicle stop at most this far away |
| `spread` | results at least this many metres apart |
| `count` | at most this many |
| `order` | `"random"` (default), `"near"` (closest to `near`/`start` first), `"route"` (nearest-next drive order from `start`) |
| `seed` | a number: the same seed gives the same pick |
| `filter` | `function(place) return bool end` |

```lua
-- Go Postal: 8 houses in Mirror Park, 60 m apart, in drive order from the depot
local stops = gg.places.find({ kind = "mailbox", area = "Mirror Park", count = 8, spread = 60,
    order = "route", start = vector3(59.76, 126.46, 79.6) })
for _, s in ipairs(stops) do
    print(s.street, s.stand, s.curb)   -- walk to s.stand, park at s.curb
end

-- Gruppe 6: every ATM downtown, nearest first
local atms = gg.places.find({ kind = "atm", area = { "Pillbox Hill", "Mission Row", "Legion Square" }, order = "near",
    near = vector3(-5.45, -670.41, 32.34) })

-- Garbage: a 12-dumpster route in Strawberry
local route = gg.places.find({ kind = "dumpster", area = "Strawberry", count = 12, spread = 40, order = "route",
    start = vector3(-349.7, -1569.83, 25.22) })
```

## Areas

The map in named pieces, for routes and for what a job tells the player ("Deliver 8 parcels in Rockford Hills").
An area is one of GTA's own 86 districts: the name the game shows at the bottom right when you drive there, with the
game's own borders, cut to the coast of the game's radar map. The areas are grouped in 9 regions:

| region id | name | some of its areas |
|---|---|---|
| `downtown` | Downtown Los Santos | Pillbox Hill, Mission Row, Textile City, Legion Square |
| `vinewood` | Vinewood | Vinewood Hills, West Vinewood, Mirror Park, Hawick, Alta, Burton |
| `west` | West Los Santos | Rockford Hills, Little Seoul, Del Perro, Vespucci Canals, Richman |
| `south` | South Los Santos | La Mesa, Strawberry, La Puerta, Rancho, Davis, Cypress Flats |
| `port` | Port & Airport | Los Santos International Airport, Elysian Island, Terminal, Banning |
| `hills` | Chumash & the West Hills | Chumash, Banham Canyon, Fort Zancudo, Tongva Hills |
| `east` | Tataviam & the East | Tataviam Mountains, Palomino Highlands, the wind farm, the power station |
| `senora` | Sandy Shores & Grand Senora | Sandy Shores, Grapeseed, Harmony, Grand Senora Desert, Bolingbroke |
| `north` | Paleto & the North | Paleto Bay, Mount Chiliad, Paleto Forest, Mount Gordo |

```lua
gg.places.area(GetEntityCoords(GetPlayerPed(source)))
-- { code = "ROCKF", name = "Rockford Hills", region = "west", regionName = "West Los Santos",
--   km2 = 0.55, places = 1445, center = vector2(...), label = vector2(...) }   nil out at sea
gg.places.areaInfo("Sandy Shores")   -- the same, by name or zone code ("SANDY")
gg.places.areaList("north")          -- the region's areas, most places first (no region: every area)
gg.places.regions()                  -- { { id = "north", name = "Paleto & the North", areas = { "PALETO", ... } }, ... }

-- a route somewhere in the north, its name for the player
local area = gg.places.areaList("north")[1]
local stops = gg.places.find({ kind = "mailbox", area = area.code, count = 8, spread = 60, order = "route" })
```

A point on a pier or a boat ramp (off the radar's land) takes the nearest land's area within about 60 m. The data is
`data/places/areas.json` (the area of each 4.4 m cell of the radar picture, as runs per row; server only). The
PMCP "GG place library" page draws the areas and regions over the radar map.

## Where it comes from

PMCP's `scripts/places` reads every YMAP, YTYP and YND in the installed GTA V (CodeWalker), keeps the job props,
GTA's car generators, the doorways of every interior that opens to the street and the road network, then works out
stand and curb spots and street names. `build-areas.mjs` cuts the map into the areas (GTA's zone boxes on the land of
the radar picture) and gives every place its area. `node export-gglib.mjs` writes `data/places`. A map of the whole library
is the PMCP "GG place library" page.
