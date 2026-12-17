gg.inventory = gg.inventory or {}

-- CodeM's Inventory AIO (codem-inventoryv2) takes ox_inventory's client calls and events with the same arguments. Its
-- item pictures live in a resource of their own (codem-inventory-images by default).
local resource = "codem-inventoryv2"
local inv = exports[resource]

local DEFAULT_IMAGES = "nui://codem-inventory-images/images"

local function toNuiUrl(path)
    return (path:gsub("^nui://", "https://cfx-nui-"))
end

-- Config.imagePath / Config.imageResource in shared/config.lua, when the file can be read; CodeM's defaults otherwise.
local function configured(key)
    local config = LoadResourceFile(resource, "shared/config.lua")

    if type(config) ~= "string" then return nil end

    for line in config:gmatch("[^\r\n]+") do
        if not line:match("^%s*%-%-") then
            local value = line:match("^%s*[%w_%.]*" .. key .. "%s*=%s*['\"]([^'\"]*)['\"]")

            if value then return value end
        end
    end

    return nil
end

local function imageRoot()
    local ok, path = pcall(function() return inv:imagePath() end)

    if not ok or type(path) ~= "string" then path = configured("imagePath") end

    if type(path) ~= "string" then return DEFAULT_IMAGES end

    path = path:gsub("/+$", "")

    if path ~= "" then return path end

    local owner = configured("imageResource")

    return (type(owner) == "string" and owner ~= "") and ("nui://%s/images"):format(owner) or DEFAULT_IMAGES
end

local root

local function imagesAt()
    if not root then root = imageRoot() end

    return root
end

-- A picture is the item's name with .png, else .webp, the order CodeM looks in. Only a folder inside a resource can
-- be looked into; a web address keeps .png.
local picked = {}

local function fileOf(item)
    if picked[item] then return picked[item] end

    local base = imagesAt()
    local owner, folder = base:match("^nui://([^/]+)/?(.*)$")

    if not owner then return item .. ".png" end

    local prefix = folder ~= "" and (folder .. "/") or ""

    for _, ext in ipairs({ ".png", ".webp" }) do
        if LoadResourceFile(owner, prefix .. item .. ext) then
            picked[item] = item .. ext

            return picked[item]
        end
    end

    return item .. ".png"
end

-- The item's own picture (client.image) when it names one, else its name in CodeM's image folder.
gg.inventory.getImageUrl = function(item)
    local ok, record = pcall(function() return inv:Items(item) end)
    local image = ok and type(record) == "table" and type(record.client) == "table" and record.client.image or nil

    if type(image) == "string" and image ~= "" then
        if image:match("^https?://") or image:match("^nui://") then return toNuiUrl(image) end
        if not image:match("%.%w+$") then image = image .. ".png" end

        return toNuiUrl(imagesAt()) .. "/" .. image
    end

    return toNuiUrl(imagesAt()) .. "/" .. fileOf(item)
end

gg.inventory.getImageDirectory = function()
    return toNuiUrl(imagesAt()) .. "/"
end

gg.inventory.getItemTable = function(item)
    if not item then return inv:Items() end
    return inv:Items(item) or nil
end

gg.inventory.getItems = function()
    return inv:GetPlayerItems()
end

gg.inventory.getCount = function(item, metadata)
    return inv:Search('count', item, metadata)
end

-- The item's client export runs first; useItem plays the progress bar, takes the item and calls back once it went
-- through.
gg.inventory.useItem = function(data, cb)
    inv:useItem(data, cb)
end

-- The weapon the inventory put in the player's hand. Like ox_inventory it takes its own disarm event (true: no
-- holster animation, the script plays one), and useSlot draws it again.
gg.inventory.currentWeapon = function()
    return inv:getCurrentWeapon()
end

gg.inventory.disarm = function()
    TriggerEvent('ox_inventory:disarm', true)
end

gg.inventory.useSlot = function(slot)
    inv:useSlot(slot)
end
