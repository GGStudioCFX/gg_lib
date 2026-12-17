gg.places = gg.places or {}

-- MARK: GTA's own places, ready for job configs
--
-- gg.places is a library of the spots GTA's map already holds, read from the game's own map files
-- (the PMCP tool scripts/places): house mailboxes, street post boxes, shop, bank and service doorways,
-- ATMs, dumpsters, skips, bus shelters, fuel pumps, electrical boxes, parking spaces, truck bays and
-- loading/container yards. Each place carries:
--   coords   vector4  the object itself (prop origin) or the doorway (bottom centre), GTA heading
--   stand    vector4  where a ped stands to use it, facing it. z is the ped's root (ground + 1.0), as
--                     GetEntityCoords(PlayerPedId()) reads. GTA's own use point when the model has one
--                     (ATMs, bus seats, doorways: exact = true), else worked out from the road side.
--   curb     vector4  where a vehicle stops for it: the nearest drivable lane on its side, heading the
--                     way that lane drives. nil when no road is near.
--   area     the area its spot is in ("Rockford Hills"; gg.places.area), zone its GTA zone code (ROCKF)
--   street, model, label (business), type (doorways: shop, bank, service, bar, house...)
--
-- Positions are exact from the map files. Stand and curb spots are derived and are checked in game by
-- the job's own validator before they ship as defaults. Data: data/places/<kind>.json (server only).
-- Server API: modules/places/server.lua. Docs: docs/places.md.
