return {
    id             = "gg_cityhall",
    version        = "1.0.0",
    gg_lib_version = "1.3.0",

    shared = { "shared/lang.lua", "schema/shared.lua", "schema/general.lua", "schema/clerks.lua", "schema/listings.lua", "schema/wiring.lua" },
    server = { "server/players.lua", "server/jobs.lua", "server/directory.lua", "server/group.lua", "server/main.lua" },
    client = { "client/main.lua", "client/clerk.lua", "client/app.lua" },
}
