gg.inventory = gg.inventory or {}

-- CodeM's Inventory AIO, installed as codem-inventoryv2. It answers to ox_inventory's name and takes ox_inventory's
-- calls with the same arguments, so this is the ox_inventory bridge pointed at its own resource. What differs is where
-- the item pictures live: CodeM keeps them in a resource of their own (codem-inventory-images by default).
local resource = "codem-inventoryv2"
local inv = exports[resource]

local DEFAULT_IMAGES = "nui://codem-inventory-images/images"

local function toNuiUrl(path)
    return (path:gsub("^nui://", "https://cfx-nui-"))
end

-- Config.imagePath, or the images folder of Config.imageResource when the owner left the path empty.
local function imageRoot()
    local ok, path = pcall(function() return inv:imagePath() end)

    if not ok or type(path) ~= "string" then return DEFAULT_IMAGES end

    path = path:gsub("/+$", "")

    if path == "" then return DEFAULT_IMAGES end

    return path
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

gg.inventory.canCarryitem = function(src, data)
    return inv:CanCarryItem(src, data.item, data.count, data.metadata)
end

gg.inventory.canCarryWeight = function(src, weight)
    return inv:CanCarryWeight(src, weight)
end

gg.inventory.hasItem = function(src, data)
    local item = inv:GetItem(src, data.item, nil, false)
    return item and item.count >= data.count
end

gg.inventory.addItem = function(src, data)
    data.count = data.count or 1

    if not gg.inventory.canCarryitem(src, data) then return false end

    local result = inv:AddItem(src, data.item, data.count, data.metadata, data.slot)

    if result == false then return false end

    return true
end

gg.inventory.removeItem = function(src, data)
    data.count = data.count or 1

    local has, why = gg.inventory.hasItem(src, data)

    if not has then return false, why end

    -- strict = false: metadata matches the way Search counts it (every key asked for), not the whole table.
    local result = inv:RemoveItem(src, data.item, data.count, data.metadata, data.slot, true, false)

    if result == false then return false end

    return true
end

gg.inventory.getItems = function(src)
    return inv:GetInventoryItems(src)
end

gg.inventory.getSlot = function(src, slot)
    return inv:GetSlot(src, slot)
end

-- Search matches metadata the way the rest of gg.inventory does: every key asked for has to be there, the item may
-- carry more.
gg.inventory.getCount = function(src, item, metadata)
    return inv:Search(src, 'count', item, metadata)
end

gg.inventory.setMetadata = function(src, slot, metadata)
    if not inv:GetSlot(src, slot) then return false end

    inv:SetMetadata(src, slot, metadata)

    return true
end

gg.inventory.onSwap = function(cb, options)
    return inv:registerHook('swapItems', cb, options)
end

gg.inventory.removeHook = function(id)
    inv:removeHooks(id)

    return true
end

gg.inventory.getItemTable = function(item)
    if not item then return inv:Items() end
    return inv:Items(item) or nil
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
