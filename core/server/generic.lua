
GenericSettings = {}
GenericSettings.resource = "gg_studio"

local PSEUDO = GenericSettings.resource

local groups = {
    { id = "job_panel", label = "Job Panel", icon = "fa-briefcase", help = "Shared placement for every script that uses the job panel." },
    { id = "job_blips",  label = "Job Blips",  icon = "fa-location-dot", help = "The Jobs heading in the pause map legend. Each GG job puts its places under it from its own General settings; other scripts can join with exports.gg_lib:jobBlip(blip, name)." },
    { id = "appearance", label = "Appearance", icon = "fa-palette" },
    { id = "general",    label = "General",    icon = "fa-sliders" },
    { id = "popup",      label = "Popups",     icon = "fa-comment",   help = "gg.popup, shared by every script that shows one" },
    { id = "reset",      label = "Daily Reset", icon = "fa-clock",    help = "When daily progress rolls over, for every script that has any" },
    { id = "screenshot", label = "Screenshots", icon = "fa-camera",    help = "Where vehicle images are captured and where they are stored" },
    { id = "developer",  label = "Developer",  icon = "fa-bug",       help = "Console output from gg_lib itself. Each script has a switch of its own on its own page." },
}

local VERSION = GetResourceMetadata("gg_lib", "version", 0) or "0.0.0"

local UPDATES = {
    {
        version   = VERSION,
        at        = 1787767200,  -- 2026-08-26
        kind      = "major",
        important = true,
        title     = "Home page, live settings, debug zones",
        changes   = {
            "Home page: what is on, what there is to buy, and every installed script's releases in one rail",
            "Update log on every script, on a page of its own, marking anything newer than what is running",
            "Restart required is gone -- every setting in every GG script applies live",
            "Debug mode draws every box, poly and sphere zone the library owns",
            "Cleanup: everything a script spawns is tracked and removed when it stops",
        },
    },
}

local UPDATES_GROUP = { id = "__updates__", label = "Update Log", icon = "fa-clock-rotate-left", updates = true }

local function describedGroups()
    local out = {}

    for index = 1, #groups do out[#out + 1] = groups[index] end

    out[#out + 1] = UPDATES_GROUP

    return out
end

local timezone_options = {}
for zone in pairs(settings.timezones) do timezone_options[#timezone_options + 1] = zone end
table.sort(timezone_options)

local order  = {}
local schema = {}

local function define(path, def)
    def.path = path
    def.type = def.type or "string"

    schema[path] = def
    order[#order + 1] = path
end

local function isSecret(path)
    local def = schema[path]

    return def ~= nil and def.server_only == true
end

-- The colour first: it is the one thing on this page anybody comes looking for.
define("theme.primary_color", {
    group   = "appearance",
    label   = "Interface Accent Color",
    help    = "The studio's accent color, and every other script's too once the toggle below is on.",
    type    = "color",
    default = "rgb(198, 148, 255)",
})

-- Off to begin with: a script that shipped with its own colours keeps them
-- until somebody decides everything should match.
define("theme.apply_to_all", {
    group   = "appearance",
    label   = "Apply Theme to All UIs",
    help    = "On, every GG script paints its UI in the accent color above. Off, each script offers an accent color of its own and uses that instead.",
    type    = "boolean",
    default = false,
})

define("theme.fade_on_hover_out", {
    group   = "appearance",
    label   = "Fade When Not Hovered",
    help    = "Panels fade back when the pointer leaves them, so the world behind can be checked without closing anything.",
    type    = "boolean",
    default = true,
})

define("theme.fade_opacity", {
    group   = "appearance",
    label   = "Faded Opacity",
    help    = "How visible a panel stays once it fades. 100 is no fade at all.",
    type    = "integer",
    depends = { path = "theme.fade_on_hover_out", equals = true },
    min     = 10,
    max     = 100,
    step    = 5,
    suffix  = "%",
    default = 90,
})

local CURRENCIES = [[
AED=UAE Dirham
AFN=Afghan Afghani
ALL=Albanian Lek
AMD=Armenian Dram
ANG=Netherlands Antillean Guilder
AOA=Angolan Kwanza
ARS=Argentine Peso
AUD=Australian Dollar
AWG=Aruban Florin
AZN=Azerbaijani Manat
BAM=Bosnia-Herzegovina Convertible Mark
BBD=Barbadian Dollar
BDT=Bangladeshi Taka
BGN=Bulgarian Lev
BHD=Bahraini Dinar
BIF=Burundian Franc
BMD=Bermudan Dollar
BND=Brunei Dollar
BOB=Bolivian Boliviano
BRL=Brazilian Real
BSD=Bahamian Dollar
BTN=Bhutanese Ngultrum
BWP=Botswanan Pula
BYN=Belarusian Ruble
BZD=Belize Dollar
CAD=Canadian Dollar
CDF=Congolese Franc
CHF=Swiss Franc
CLP=Chilean Peso
CNY=Chinese Yuan
COP=Colombian Peso
CRC=Costa Rican Colon
CUP=Cuban Peso
CVE=Cape Verdean Escudo
CZK=Czech Koruna
DJF=Djiboutian Franc
DKK=Danish Krone
DOP=Dominican Peso
DZD=Algerian Dinar
EGP=Egyptian Pound
ERN=Eritrean Nakfa
ETB=Ethiopian Birr
EUR=Euro
FJD=Fijian Dollar
FKP=Falkland Islands Pound
GBP=British Pound
GEL=Georgian Lari
GHS=Ghanaian Cedi
GIP=Gibraltar Pound
GMD=Gambian Dalasi
GNF=Guinean Franc
GTQ=Guatemalan Quetzal
GYD=Guyanaese Dollar
HKD=Hong Kong Dollar
HNL=Honduran Lempira
HTG=Haitian Gourde
HUF=Hungarian Forint
IDR=Indonesian Rupiah
ILS=Israeli New Shekel
INR=Indian Rupee
IQD=Iraqi Dinar
IRR=Iranian Rial
ISK=Icelandic Krona
JMD=Jamaican Dollar
JOD=Jordanian Dinar
JPY=Japanese Yen
KES=Kenyan Shilling
KGS=Kyrgystani Som
KHR=Cambodian Riel
KMF=Comorian Franc
KPW=North Korean Won
KRW=South Korean Won
KWD=Kuwaiti Dinar
KYD=Cayman Islands Dollar
KZT=Kazakhstani Tenge
LAK=Laotian Kip
LBP=Lebanese Pound
LKR=Sri Lankan Rupee
LRD=Liberian Dollar
LSL=Lesotho Loti
LYD=Libyan Dinar
MAD=Moroccan Dirham
MDL=Moldovan Leu
MGA=Malagasy Ariary
MKD=Macedonian Denar
MMK=Myanmar Kyat
MNT=Mongolian Tugrik
MOP=Macanese Pataca
MRU=Mauritanian Ouguiya
MUR=Mauritian Rupee
MVR=Maldivian Rufiyaa
MWK=Malawian Kwacha
MXN=Mexican Peso
MYR=Malaysian Ringgit
MZN=Mozambican Metical
NAD=Namibian Dollar
NGN=Nigerian Naira
NIO=Nicaraguan Cordoba
NOK=Norwegian Krone
NPR=Nepalese Rupee
NZD=New Zealand Dollar
OMR=Omani Rial
PAB=Panamanian Balboa
PEN=Peruvian Sol
PGK=Papua New Guinean Kina
PHP=Philippine Peso
PKR=Pakistani Rupee
PLN=Polish Zloty
PYG=Paraguayan Guarani
QAR=Qatari Riyal
RON=Romanian Leu
RSD=Serbian Dinar
RUB=Russian Ruble
RWF=Rwandan Franc
SAR=Saudi Riyal
SBD=Solomon Islands Dollar
SCR=Seychellois Rupee
SDG=Sudanese Pound
SEK=Swedish Krona
SGD=Singapore Dollar
SHP=Saint Helena Pound
SLE=Sierra Leonean Leone
SOS=Somali Shilling
SRD=Surinamese Dollar
SSP=South Sudanese Pound
STN=Sao Tome and Principe Dobra
SVC=Salvadoran Colon
SYP=Syrian Pound
SZL=Swazi Lilangeni
THB=Thai Baht
TJS=Tajikistani Somoni
TMT=Turkmenistani Manat
TND=Tunisian Dinar
TOP=Tongan Paanga
TRY=Turkish Lira
TTD=Trinidad and Tobago Dollar
TWD=New Taiwan Dollar
TZS=Tanzanian Shilling
UAH=Ukrainian Hryvnia
UGX=Ugandan Shilling
USD=US Dollar
UYU=Uruguayan Peso
UZS=Uzbekistani Som
VES=Venezuelan Bolivar
VND=Vietnamese Dong
VUV=Vanuatu Vatu
WST=Samoan Tala
XAF=Central African CFA Franc
XCD=East Caribbean Dollar
XOF=West African CFA Franc
XPF=CFP Franc
YER=Yemeni Rial
ZAR=South African Rand
ZMW=Zambian Kwacha
ZWL=Zimbabwean Dollar
]]

local currency_options = {}

for code, name in CURRENCIES:gmatch("(%u+)=([^\n]+)") do
    currency_options[#currency_options + 1] = { value = code, label = ("%s (%s)"):format(name, code) }
end

-- Alphabetical, but the default sits at the top where somebody accepting it
-- does not have to go looking for it first.
table.sort(currency_options, function(left, right)
    if left.value ~= right.value then
        if left.value == "USD" then return true end
        if right.value == "USD" then return false end
    end

    return left.label < right.label
end)

define("general.language", {
    group   = "general",
    label   = "Language",
    help    = "What language Script Studio and every GG script speak. Anything a translation has not covered stays in English.",
    type    = "enum",
    default = "en",
    options = LocaleNames.options(),
})

define("general.currency_type", {
    group   = "general",
    label   = "Currency",
    help    = "Default currency for every GG script.",
    type    = "enum",
    default = "USD",
    options = currency_options,
})

-- Money only: dirty money is an item on most servers, so a script hands it out
-- as one. A script can still send its own payouts somewhere else.
define("general.money_account", {
    group   = "general",
    label   = "Money Goes To",
    help    = "Where money a GG script pays out lands: in the pocket (Cash) or straight in the Bank. A script can pick its own.",
    type    = "enum",
    default = "cash",
    options = {
        { value = "cash", label = "Cash" },
        { value = "bank", label = "Bank" },
    },
})

-- Never listed. It only records that the first-run questions were answered,
-- so accepting every default still counts as having been asked.
define("general.setup_done", {
    group    = "general",
    label    = "Setup Complete",
    type     = "boolean",
    internal = true,
    default  = false,
})

define("general.unit_system", {
    group   = "general",
    label   = "Unit System",
    help    = "Which units every GG script shows distances and speeds in.",
    type    = "enum",
    default = "metric",
    options = {
        { value = "metric",   label = "Metric (m, km, km/h)" },
        { value = "imperial", label = "Imperial (yd, mi, mph)" },
    },
})

define("general.number_format", {
    group   = "general",
    label   = "Number Format",
    help    = "How gg.util.formatNumber and formatMoney group digits in every GG script.",
    type    = "enum",
    default = "1,234.56",
    options = {
        { value = "1,234.56", label = "1,234.56" },
        { value = "1.234,56", label = "1.234,56" },
        { value = "1 234,56", label = "1 234,56" },
        { value = "1234.56",  label = "1234.56 (no grouping)" },
    },
})

-- Read once a session by gg_lib (core/client/servermap.lua) for every GG map that shows it.
define("general.server_map", {
    group   = "general",
    label   = "Server's Own Map",
    help    = "GG maps show the map your server streams for the pause menu, a map pack's too, read once a session. Off: they show Rockstar's own map.",
    type    = "boolean",
    default = true,
})

-- For a HUD with no bridge: modules/hud sends it when no bridged HUD is running.
define("general.hud_event", {
    group      = "general",
    label      = "Custom HUD Event",
    help       = "Only for a HUD gg_lib does not support: GG scripts send this client event with false to hide it and true to show it again. Leave empty to send nothing.",
    type       = "string",
    max_length = 128,
    default    = "hud:client:ToggleHud",
})

local bridgeManifest do
    local raw = LoadResourceFile(GetCurrentResourceName(), "bridge/manifest.lua")
    local chunk = raw and load(raw, "@bridge/manifest.lua", "t")
    local ok, value = pcall(chunk or function() end)

    bridgeManifest = ok and type(value) == "table" and value or { categories = {}, category_order = {} }
end

for _, category in ipairs(bridgeManifest.category_order or {}) do
    local options = { { value = "", label = "Auto detect" } }

    for _, candidate in ipairs(bridgeManifest.categories[category] or {}) do
        options[#options + 1] = { value = candidate, label = candidate }
    end

    define(("bridge.%s"):format(category), {
        group   = "bridge",
        label   = category:sub(1, 1):upper() .. category:sub(2),
        type    = "enum",
        options = options,
        default = "",
    })
end

local NOTIFY_OPTIONS = {
    { value = "gg",         label = "GG Studio" },
    { value = "ox",         label = "ox_lib" },
    { value = "qb",         label = "qb-core" },
    { value = "esx",        label = "es_extended" },
    { value = "mythic",     label = "mythic_notify" },
    { value = "old_mythic", label = "mythic_notify (legacy)" },
    { value = "pNotify",    label = "pNotify" },
    { value = "brutal",     label = "brutal_notify" },
    { value = "okok",       label = "okokNotify" },
    { value = "stNotify",   label = "stNotify" },
    { value = "sd",         label = "sd-notify" },
    { value = "wasabi",     label = "wasabi_notify" },
    { value = "custom",     label = "Custom (wired in gg.display)" },
}

local BAR_OPTIONS = {
    { value = "gg",  label = "GG Studio" },
    { value = "ox",  label = "ox_lib" },
    { value = "qb",  label = "qb-core" },
    { value = "esx", label = "es_extended" },
}

define("interface.notifications", {
    group   = "interface",
    label   = "Notifications",
    help    = "Who draws gg.display.notify. Every GG script uses this one.",
    type    = "enum",
    options = NOTIFY_OPTIONS,
    default = "gg",
})

define("interface.progressbar", {
    group   = "interface",
    label   = "Progress Bars",
    help    = "Who draws gg.display.progress (and the older ProgressBar).",
    type    = "enum",
    options = BAR_OPTIONS,
    default = "gg",
})

-- "auto" stays valid for servers that saved it; it means GG UI now and is not offered.
define("interface.contextmenu", {
    group   = "interface",
    label   = "Menus",
    help    = "Who draws gg.menu: side menus, input dialogs and confirm cards.",
    type    = "enum",
    options = {
        { value = "gg",     label = "GG UI" },
        { value = "ox",     label = "ox_lib" },
        { value = "lation", label = "lation_ui" },
        { value = "qb",     label = "qb-menu" },
        { value = "auto",   label = "Auto detect" },
    },
    default = "gg",
})

define("interface.textui", {
    group   = "interface",
    label   = "Text UI",
    help    = "Who draws gg.display.textUI, the prompt shown near an interaction.",
    type    = "enum",
    options = BAR_OPTIONS,
    default = "gg",
})

define("interface.ox_progress_style", {
    group   = "interface",
    label   = "ox_lib Style",
    help    = "Which of ox_lib's two progress widgets to draw.",
    type    = "enum",
    options = {
        { value = "circle", label = "Circle" },
        { value = "bar",    label = "Bar" },
    },
    default = "circle",
    depends = { path = "interface.progressbar", equals = "ox" },
})

define("interface.ox_progress_position", {
    group   = "interface",
    label   = "ox_lib Position",
    help    = "Where the circle sits. The bar is always along the bottom.",
    type    = "enum",
    options = {
        { value = "bottom", label = "Bottom" },
        { value = "middle", label = "Middle" },
    },
    default = "bottom",
    depends = { path = "interface.progressbar", equals = "ox" },
})

define("interface.ox_textui_position", {
    group   = "interface",
    label   = "ox_lib Position",
    help    = "Which edge ox_lib anchors the prompt to.",
    type    = "enum",
    options = {
        { value = "right-center", label = "Right" },
        { value = "left-center",  label = "Left" },
        { value = "top-center",   label = "Top" },
    },
    default = "right-center",
})

-- Sag 12-23: "It'll be random. It'll be like 2 to 5 mini games. I can like select how many."
define("general.npc_intro", {
    group   = "general",
    label   = "NPC Intro",
    help    = "Job NPCs keep busy, turn around and greet a player who walks in, and say goodbye. Off, they just stand still.",
    type    = "boolean",
    default = true,
})

define("interface.skillcheck_least", {
    group   = "general",
    label   = "Skill Check Rounds, Fewest",
    help    = "Every skill check picks a random number of rounds between this and the most. Set both the same for a fixed number.",
    type    = "integer",
    min     = 1,
    max     = 10,
    step    = 1,
    default = 2,
})

define("interface.skillcheck_most", {
    group   = "general",
    label   = "Skill Check Rounds, Most",
    help    = "The most rounds a skill check can ask for.",
    type    = "integer",
    min     = 1,
    max     = 10,
    step    = 1,
    default = 5,
})

define("popup.position", {
    group   = "popup",
    label   = "Popup Anchor",
    help    = "Where popups sit on screen.",
    type    = "enum",
    default = "bottom-middle",
    options = {
        "bottom-middle", "right-middle", "left-middle", "top-middle",
        "top-left", "top-right", "bottom-left", "bottom-right",
    },
})

define("popup.panel_side", {
    group   = "job_panel",
    label   = "Job Panel Side",
    help    = "Which edge of the screen the job panel sits against.",
    type    = "enum",
    default = "right",
    options = {
        { value = "right", label = "Right" },
        { value = "left",  label = "Left" },
    },
})

define("popup.panel_height", {
    group   = "job_panel",
    label   = "Job Panel Position",
    position_editor = { mode = "edge", preview = "web/dist/position-preview.html", preview_resource = "gg_lib", side_path = "popup.panel_side" },
    help    = "Where every job panel starts. Players can move their own by holding the panel's key.",
    type    = "number",
    default = 50,
    min     = 5,
    max     = 95,
    step    = 1,
    suffix  = "%",
})

-- Read live by gg.blip.job (modules/blip/client.lua) in every GG job, and by exports.gg_lib:jobBlip
-- (core/client/jobblips.lua) for other scripts. Each job's own General settings say whether its
-- blips go under the heading.
define("job_blips.heading", {
    group      = "job_blips",
    label      = "Heading Name",
    help       = "The heading job blips sit under in the pause map legend: Jobs, then Bus Driver, Garbage Collector and the rest.",
    type       = "string",
    max_length = 24,
    default    = "Jobs",
})

define("job_blips.slot", {
    group   = "job_blips",
    label   = "Legend Slot",
    help    = "The legend slot the heading uses (12 to 133). Change it only if another script already shows a different heading in this slot.",
    type    = "number",
    default = 121,
    min     = 12,
    max     = 133,
    step    = 1,
})

define("job_blips.prefix", {
    group   = "job_blips",
    label   = "Name Prefix",
    help    = "For a job whose blips are not under the heading: start their names with the text below so they still sort together (Job: Bus Driver).",
    type    = "boolean",
    default = false,
})

define("job_blips.prefix_text", {
    group      = "job_blips",
    label      = "Prefix Text",
    help       = "Goes in front of the job's name, followed by a space.",
    type       = "string",
    max_length = 16,
    default    = "Job:",
    depends    = { path = "job_blips.prefix", equals = true },
})

define("debug.enabled", {
    group   = "developer",
    label   = "Debug Mode",
    help    = "Print what gg_lib is doing to the server console, and to F8 on the client. Takes effect immediately. Off on a live server.",
    type    = "boolean",
    default = false,
})

define("reset.daily_time", {
    group   = "reset",
    label   = "Daily Reset Time",
    help    = "Time of day daily progress rolls over, on a 24 hour clock, in the Time Zone under General.",
    type    = "time",
    default = "00:00",
})

-- Under General: the daily reset reads it, and so does any script that follows
-- real time (Weather System's Real Time), so it is the server's zone, not the reset's.
define("reset.timezone", {
    group   = "general",
    label   = "Time Zone",
    help    = "Your server's time zone, for the daily reset and any script that follows real time.",
    type    = "enum",
    default = "CST",
    options = timezone_options,
})

define("waypoints.race", {
    group  = "waypoints",
    label  = "Race Checkpoint",
    help   = "The big countdown face, for checkpoints and finish lines.",
    type   = "object",
    fields = {
        { key = "label",           label = "Default Label", type = "string", max_length = 24, help = "Shown when a script does not pass one of its own." },
        { key = "render_distance", label = "Show Within",   type = "integer", min = 50, max = 20000, suffix = "m" },
        { key = "ground_line",     label = "Ground Line",   type = "boolean", help = "The thread down to the spot it marks." },
    },
    default = { label = "CHECKPOINT", render_distance = 10000, ground_line = true },
})

define("waypoints.taxi", {
    group  = "waypoints",
    label  = "Drop Off",
    help   = "The destination plate, for drop-offs, deliveries and pickups.",
    type   = "object",
    fields = {
        { key = "label",           label = "Default Label", type = "string", max_length = 24, help = "Shown when a script does not pass one of its own." },
        { key = "render_distance", label = "Show Within",   type = "integer", min = 50, max = 20000, suffix = "m" },
        { key = "ground_line",     label = "Ground Line",   type = "boolean", help = "The thread down to the spot it marks." },
    },
    default = { label = "DROP OFF", render_distance = 10000, ground_line = true },
})

define("items.image_url", {
    group   = "items",
    label   = "Item Image Path",
    help    = "Where item icons are served from, when the running inventory is not one gg_lib bridges. Put %s where the file name goes. Empty means use the detected inventory's own path.",
    type    = "string",
    default = "",
})

define("logs.retention_days", {
    group   = "logs",
    label   = "Keep History For",
    help    = "Entries older than this are removed automatically.",
    type    = "enum",
    options = {
        { value = 7,   label = "7 days" },
        { value = 14,  label = "14 days" },
        { value = 30,  label = "30 days" },
        { value = 90,  label = "90 days" },
        { value = 365, label = "1 year" },
    },
    default = 14,
})

define("actions.retention_days", {
    group   = "actions",
    label   = "Keep Action History For",
    help    = "Recorded actions older than this are removed automatically.",
    type    = "enum",
    options = {
        { value = 7,   label = "7 days" },
        { value = 14,  label = "14 days" },
        { value = 30,  label = "30 days" },
        { value = 90,  label = "90 days" },
        { value = 365, label = "1 year" },
    },
    default = 14,
})

define("actions.webhook_name", {
    group   = "actions",
    label   = "Webhook Name",
    help    = "The name every action webhook posts under.",
    type    = "string",
    default = "GG Studio",
})

define("actions.webhook_avatar", {
    group   = "actions",
    label   = "Webhook Avatar",
    help    = "Image the webhook posts with. Leave empty for none.",
    type    = "string",
    default = "",
})

define("screenshot.storage", {
    group   = "screenshot",
    label   = "Image Storage",
    help    = "Choose where new screenshots are saved. Automatic uses FiveManage when an API key is set, otherwise the script's web folder.",
    type    = "enum",
    options = {
        { value = "auto", label = "Automatic" },
        { value = "local", label = "Local web folder" },
        { value = "fivemanage", label = "FiveManage" },
    },
    default = "auto",
})

define("screenshot.upload_key", {
    group       = "screenshot",
    label       = "FiveManage API Key",
    help        = "Server-only key for FiveManage uploads. Once saved, it can be replaced but never read back. Leave empty for local storage in Automatic mode.",
    type        = "string",
    server_only = true,
    default     = "",
})

define("screenshot.greenscreen", {
    group   = "screenshot",
    label   = "Green Screen Cutout",
    help    = "On, the vehicle is cut out onto a see-through background, glass and green paint included. Off, the picture keeps what the camera sees around the Capture Spot.",
    type    = "boolean",
    default = true,
})

define("screenshot.location", {
    group   = "screenshot",
    label   = "Capture Spot",
    help    = "Where vehicles are spawned to be photographed. Somewhere flat, empty and far from players.",
    type    = "coords",
    default = { x = -1324.13, y = -2257.61, z = 48.77, heading = 260.0 },
})

local function encode(value)
    return json.encode({ v = value })
end

-- Rows and revision stay in memory once read. Every write below updates
-- them too, so reads never go back to the database.
local stored = { overrides = nil, revision = nil, generation = 0 }

-- The tables are made by core/server/database.lua; a read before that fails on a new database.
local function waitForTables()
    while not Database.isReady() do Wait(0) end
end

local function loadOverrides()
    if stored.overrides then return stored.overrides end

    waitForTables()

    local generation = stored.generation

    local rows = MySQL.query.await(
        "SELECT path, value FROM gg_studio_settings WHERE resource = ?",
        { PSEUDO }
    )

    local loaded = {}

    for _, row in ipairs(rows or {}) do
        local ok, wrapper = pcall(json.decode, row.value)
        if ok and type(wrapper) == "table" and wrapper.v ~= nil then
            loaded[row.path] = wrapper.v
        end
    end

    -- A write that landed while this read was in flight wins.
    if rows and generation == stored.generation then stored.overrides = loaded end

    return loaded
end

local function loadRevision()
    if stored.revision then return stored.revision end

    waitForTables()

    local generation = stored.generation

    local rows = MySQL.query.await(
        "SELECT revision FROM gg_studio_settings_meta WHERE resource = ?",
        { PSEUDO }
    )

    local revision = 0

    if rows and rows[1] then
        revision = tonumber(rows[1].revision) or 0
    elseif rows then
        MySQL.insert.await(
            "INSERT IGNORE INTO gg_studio_settings_meta (resource, revision) VALUES (?, 0)",
            { PSEUDO }
        )
    end

    if rows and generation == stored.generation then stored.revision = revision end

    return revision
end

local function bumpRevision()
    stored.generation = stored.generation + 1

    if stored.revision then stored.revision = stored.revision + 1 end

    MySQL.query.await(
        "UPDATE gg_studio_settings_meta SET revision = revision + 1 WHERE resource = ?",
        { PSEUDO }
    )
end

local function storeWritten(set, removed)
    stored.generation = stored.generation + 1

    local overrides = stored.overrides
    if not overrides then return end

    for path, value in pairs(set or {}) do overrides[path] = settings.deepCopy(value) end
    for _, path in ipairs(removed or {}) do overrides[path] = nil end
end

--- Drops what is held, for rows written somewhere else.
function GenericSettings.invalidate()
    stored.overrides = nil
    stored.revision = nil
    stored.generation = stored.generation + 1
end

function GenericSettings.revision()
    return loadRevision()
end

local function copyOf(value)
    return type(value) == "table" and settings.deepCopy(value) or value
end

function GenericSettings.get(path)
    local def = schema[path]
    if not def then return nil end

    local overrides = loadOverrides()
    local value = overrides[path]

    if value ~= nil then
        local ok, result = settings.validate(def, value)
        if ok then return copyOf(result) end
    end

    return settings.deepCopy(def.default)
end

function GenericSettings.options(path)
    local def = schema[path]

    return def and def.options or nil
end

--- Whether the first-run questions still need asking. It is one stored mark
--- rather than "are there any rows yet": somebody who answers by accepting
--- every default changes nothing, and would otherwise be asked again forever.
function GenericSettings.needsSetup()
    return GenericSettings.get("general.setup_done") ~= true
end

function GenericSettings.describe()
    local overrides = loadOverrides()
    local entries = {}

    for index = 1, #order do
        local path = order[index]
        local def  = schema[path]

        local value = overrides[path]

        if value ~= nil then
            local ok, result = settings.validate(def, value)
            if ok then value = result else value = nil end
        end

        if value == nil then
            value = settings.deepCopy(def.default)
        end

        ---- Kept out of the list: it is a mark saying the first-run questions
        --- have been answered, not a setting anybody sets.
        if def.internal then goto continue end

        local entry = {
            path    = path,
            label   = def.label,
            help    = def.help,
            type    = def.type,
            group   = def.group,
            fields  = def.fields,
            position_editor = def.position_editor,
            options    = def.options,
            min        = def.min,
            max        = def.max,
            max_length = def.max_length,
            step       = def.step,
            suffix  = def.suffix,
            depends = def.depends,
            live    = true,
        }

        if def.server_only then
            entry.server_only = true
            entry.stored      = value ~= nil and value ~= ""
        else
            entry.default = def.default
            entry.value   = value
        end

        entries[#entries + 1] = entry

        ::continue::
    end

    return {
        resource = PSEUDO,
        label    = "Shared Settings",
        setup    = GenericSettings.needsSetup(),
        icon     = "fa-layer-group",
        order    = 1000,
        generic  = true,
        version  = VERSION,
        revision = loadRevision(),
        groups   = describedGroups(),
        updates  = settings.updates(UPDATES),
        entries  = entries,
    }
end

local subscribers = {}

local function resolvedValues(paths)
    local overrides = loadOverrides()
    local values = {}

    for _, path in ipairs(paths) do
        local def = schema[path]
        local value = overrides[path]

        if value ~= nil then
            local ok, result = settings.validate(def, value)
            if ok then value = result else value = nil end
        end

        if value == nil then
            value = settings.deepCopy(def.default)
        end

        values[path] = value
    end

    return values
end

function GenericSettings.snapshot(paths)
    return {
        revision = loadRevision(),
        values   = resolvedValues(paths or order),
    }
end

local function forClients(snapshot)
    local values = {}

    for path, value in pairs(snapshot.values) do
        if not isSecret(path) then values[path] = value end
    end

    return { revision = snapshot.revision, values = values }
end

local HIDDEN = "<server only>"

local function loggable(path, value)
    if isSecret(path) then return HIDDEN end

    return value
end

local function pushGeneric(changed)
    if #changed == 0 then return end

    local payload = GenericSettings.snapshot(changed)

    for resource in pairs(subscribers) do
        if GetResourceState(resource) == "started" then
            pcall(function()
                exports[resource]:ggGenericSync(payload)
            end)
        end
    end

    GenericSettings.publishGlobals()

    TriggerClientEvent("gg_lib:generic:sync", -1, forClients(payload))
end

function GenericSettings.publishGlobals()
    GlobalState.gg_debug = GenericSettings.get("debug.enabled") == true
    GlobalState.gg_units = GenericSettings.get("general.unit_system") or "metric"
end

exports("ggGenericFetch", function()
    local invoker = GetInvokingResource()

    if invoker and invoker ~= "gg_lib" then
        subscribers[invoker] = true
    end

    return GenericSettings.snapshot()
end)

-- Every joining player asks for this; it is built once per write.
local clientCopy = { generation = -1, payload = nil }

GGCallback.register("gg_lib:generic:snapshot", function()
    if clientCopy.payload and clientCopy.generation == stored.generation then
        return true, clientCopy.payload
    end

    local generation = stored.generation
    local payload = forClients(GenericSettings.snapshot())

    -- Only kept when both parts came from memory, not a failed read.
    if stored.overrides and stored.revision and generation == stored.generation then
        clientCopy = { generation = generation, payload = payload }
    end

    return true, payload
end)

AddEventHandler("onResourceStop", function(resource)
    subscribers[resource] = nil
end)

local function validateAll(changes)
    local accepted = {}
    local errors   = {}

    for path, value in pairs(changes) do
        local def = schema[path]

        if not def then
            errors[path] = "is not a known setting"
        else
            local ok, result = settings.validate(def, value)

            if ok then
                accepted[path] = result
            else
                errors[path] = result
            end
        end
    end

    return accepted, errors
end

function GenericSettings.check(changes)
    if type(changes) ~= "table" then return { ok = false, errors = { _ = "malformed payload" } } end

    local accepted, errors = validateAll(changes)

    return { ok = next(errors) == nil, errors = errors, accepted = accepted, renamed = {}, revision = loadRevision() }
end

function GenericSettings.apply(changes, actor, expectedRevision)
    if type(changes) ~= "table" then return false, { _ = "malformed payload" } end

    if expectedRevision ~= nil and tonumber(expectedRevision) ~= loadRevision() then
        return false, { _ = "settings changed since this page was opened -- refresh and try again" }
    end

    local changed = {}
    local accepted, errors = validateAll(changes)

    if next(errors) then return false, errors end

    local held = loadOverrides()
    local previous = {}

    for path in pairs(accepted) do previous[path] = held[path] end

    local queries = {}

    for path, value in pairs(accepted) do
        changed[#changed + 1] = path
        queries[#queries + 1] = {
            query = [[
                INSERT INTO gg_studio_settings (resource, path, value, updated_by)
                VALUES (?, ?, ?, ?)
                ON DUPLICATE KEY UPDATE value = VALUES(value), updated_by = VALUES(updated_by)
            ]],
            values = { PSEUDO, path, encode(value), actor },
        }
    end

    if #changed == 0 then return true, {} end

    local ok, err = pcall(function()
        MySQL.transaction.await(queries)
    end)

    if not ok then
        print(("^1[gg_lib] failed to persist generic settings: %s^0"):format(err))
        return false, { _ = "database write failed" }
    end

    storeWritten(accepted)

    local history = {}
    for path, value in pairs(accepted) do
        history[#history + 1] = { resource = PSEUDO, path = path, action = "change", old = loggable(path, previous[path]), new = loggable(path, value) }
    end

    if Logs then Logs.write(history, actor) end

    bumpRevision()

    pushGeneric(changed)
    TriggerEvent("gg_lib:generic:changed", changed)

    return true, changed
end

function GenericSettings.reset(paths, actor)
    if type(paths) ~= "table" then return false, { _ = "malformed payload" } end

    local targets = {}

    for _, path in ipairs(paths) do
        if schema[path] then
            targets[#targets + 1] = path
        end
    end

    if #targets == 0 then return true, {} end

    local held = loadOverrides()
    local previous = {}

    for index = 1, #targets do previous[targets[index]] = held[targets[index]] end

    local placeholders = string.rep("?", #targets, ",")
    local values = { PSEUDO }

    for index = 1, #targets do
        values[#values + 1] = targets[index]
    end

    local ok, err = pcall(function()
        MySQL.query.await(
            ("DELETE FROM gg_studio_settings WHERE resource = ? AND path IN (%s)"):format(placeholders),
            values
        )
    end)

    if not ok then
        print(("^1[gg_lib] failed to reset generic settings: %s^0"):format(err))
        return false, { _ = "database write failed" }
    end

    storeWritten(nil, targets)

    local history = {}
    for index = 1, #targets do
        local path = targets[index]
        history[#history + 1] = {
            resource = PSEUDO, path = path, action = "reset",
            old = loggable(path, previous[path]), new = loggable(path, settings.deepCopy(schema[path].default)),
        }
    end

    if Logs then Logs.write(history, actor) end

    bumpRevision()

    pushGeneric(targets)
    TriggerEvent("gg_lib:generic:changed", targets)

    if actor and GlobalState.gg_debug == true then
        print(("[gg_lib] [DEBUG] %s reset %d generic setting(s)"):format(actor, #targets))
    end

    return true, targets
end

local orphanedGeneric = {}

local function reconcileStoredRows()
    local loaded = loadOverrides()

    for path, def in pairs(schema) do
        local sources = type(def.renamed_from) == "string" and { def.renamed_from } or def.renamed_from

        if type(sources) == "table" and loaded[path] == nil then
            for _, old in ipairs(sources) do
                if loaded[old] ~= nil then
                    local ok = pcall(MySQL.query.await,
                        "UPDATE gg_studio_settings SET path = ? WHERE resource = ? AND path = ?",
                        { path, PSEUDO, old })

                    if ok then
                        local moved = loaded[old]

                        storeWritten({ [path] = moved }, { old })
                        loaded[path] = moved
                        loaded[old] = nil
                        if loaded["debug.enabled"] == true then
                            print(("[gg_lib] [DEBUG] generic settings: migrated stored override '%s' -> '%s'"):format(old, path))
                        end
                    end

                    break
                end
            end
        end
    end

    local names = {}

    for path in pairs(loaded) do
        if not schema[path] then
            orphanedGeneric[path] = true
            names[#names + 1] = path
        end
    end

    if #names > 0 and loaded["debug.enabled"] == true then
        table.sort(names)
        print(("[gg_lib] [DEBUG] generic settings: %d stored override(s) no longer match a declared setting (kept; prune via gg_settings_prune): %s")
            :format(#names, table.concat(names, ", ")))
    end
end

function GenericSettings.prune(actor)
    local targets = {}
    for path in pairs(orphanedGeneric) do targets[#targets + 1] = path end
    table.sort(targets)

    if #targets == 0 then return true, {} end

    local placeholders = string.rep("?", #targets, ",")
    local values = { PSEUDO }

    for index = 1, #targets do
        values[#values + 1] = targets[index]
    end

    local ok, err = pcall(function()
        MySQL.query.await(
            ("DELETE FROM gg_studio_settings WHERE resource = ? AND path IN (%s)"):format(placeholders),
            values
        )
    end)

    if not ok then
        print(("^1[gg_lib] failed to prune generic settings: %s^0"):format(err))
        return false, { _ = "database write failed" }
    end

    storeWritten(nil, targets)
    orphanedGeneric = {}
    print(("[gg_lib] %s pruned %d orphaned generic override(s)"):format(actor or "console", #targets))

    return true, targets
end

AddEventHandler("gg_lib:database:ready", function()
    -- Migrations may have changed rows read before the tables were ready.
    GenericSettings.invalidate()
    loadRevision()
    reconcileStoredRows()

    GenericSettings.publishGlobals()
end)
