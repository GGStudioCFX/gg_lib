-- gg.cache on the server: the script's name and the game (gg.cache.resource,
-- gg.cache.game). The player keys (ped, vehicle, ...) are
-- client only. gg.cache.set / gg.cache.get (scriptcache) sit on this table too.

local cache = gg.cache or {}

gg.cache = cache

cache.resource = GetCurrentResourceName()
cache.game = type(GetGameName) == "function" and GetGameName() or "fxserver"
