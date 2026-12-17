-- gg.menu: side menus, input dialogs and confirm cards on gg_lib's own page (GG UI).
-- GG UI is always the default. The Bridges page can hand them to ox, lation or qb-menu
-- instead; one that is not running falls back to GG UI. qb-menu draws the menus and
-- qb-input the input dialogs; confirm cards stay GG UI there, as qb-menu has none.
--
--   gg.menu.show({ id, title, accent, items, parent, onExit, onBack, canClose })
--   gg.menu.show(id)                    a menu registered before
--   gg.menu.register(def)               returns a handle: handle:show(), handle:remove()
--   gg.menu.close(runExit)   gg.menu.current()   gg.menu.isOpen()   gg.menu.remove(id)
--   gg.menu.input(title, fields, { accent })      values list, or nil when closed
--   gg.menu.confirm({ title, text, amount, account, accent, labels, cancel, danger })
--                                       true, or false when cancelled or closed
--
-- Older shapes still work: open(data, options), inputMenu(data), alertDialog(data),
-- getOpenContextMenu(). input and confirm wait, so call them from a thread.
--
-- The menus and their callbacks stay in this script. gg_lib only gets what to draw and
-- sends back what the player picked (an event named for this script). One menu is on
-- screen at a time: another script's menu takes the screen, and whatever was waiting
-- here gets nil (input) or false (confirm).

gg.menu = gg.menu or {}

local RESOURCE = GetCurrentResourceName()
local LIB      = "gg_lib"
local EVENT    = ("gg_lib:menu:%s"):format(RESOURCE)

-- How long the menu stays up while a picked item's onSelect runs, so a follow-up menu
-- replaces it in place. A slower onSelect gets the screen back after this.
local HOLD_MS = 300

local menus  = {}    -- id -> registered menu
local trail  = {}    -- id -> the menu it was opened from, for Back without a declared parent
local screen = nil   -- what this script has on screen: { token, kind, id, waiter, fields, choices, payload }
local suspended = false
local warned = {}

-- MARK: Helpers

local function warnOnce(key, message)
    if warned[key] then return end

    warned[key] = true
    print(("^3[gg.menu] %s: %s^7"):format(RESOURCE, message))
end

local function failed(err)
    return debug.traceback(tostring(err), 2)
end

local function run(fn, ...)
    if fn == nil then return end

    local ok, err = xpcall(fn, failed, ...)

    if not ok then print(("^1[gg.menu] %s: %s^7"):format(RESOURCE, err)) end
end

local function setting(path)
    local generic = settings and settings.generic

    if generic and generic.get then
        local ok, value = pcall(generic.get, path)

        if ok and value ~= nil then return value end
    end

    if GetResourceState(LIB) ~= "started" then return nil end

    local ok, value = pcall(function() return exports[LIB]:ggMenuStyle() end)

    return ok and value or nil
end

-- The other menu styles by the resource each needs. Only a server that picked one on the
-- Bridges page ever reaches it.
local OTHER = { ox = "ox_lib", lation = "lation_ui", qb = "qb-menu" }
local QB_INPUT = "qb-input"

local function style()
    local choice = setting("interface.contextmenu")
    local resource = OTHER[choice]

    if resource then
        if GetResourceState(resource) == "started" then return choice end

        warnOnce(choice, ("menus are set to %s, which is not running; GG UI draws them"):format(resource))
    end

    return "gg"
end

local function ox(name, ...)
    if GetResourceState("ox_lib") ~= "started" then return false end

    return pcall(exports.ox_lib[name], nil, ...)
end

local function lation(name, ...)
    if GetResourceState("lation_ui") ~= "started" then return false end

    return pcall(exports.lation_ui[name], nil, ...)
end

-- qb-menu or qb-input, named through the table above.
local function qb(resource, name, ...)
    if GetResourceState(resource) ~= "started" then return false end

    return pcall(exports[resource][name], nil, ...)
end

-- UTF-8 safe cut.
local function cut(value, limit)
    local kind = type(value)

    if kind == "number" then
        value = tostring(value)
    elseif kind ~= "string" then
        return nil
    end

    if #value <= limit then return value end

    local stop = limit

    while stop > 0 do
        local byte = value:byte(stop + 1)

        if not byte or byte < 0x80 or byte >= 0xC0 then break end

        stop = stop - 1
    end

    return value:sub(1, stop)
end

local function colour(value)
    if type(value) ~= "string" or #value > 40 then return nil end

    value = value:match("^%s*(.-)%s*$")

    if value:match("^#%x%x%x%x?$") or value:match("^#%x%x%x%x%x%x$") or value:match("^#%x%x%x%x%x%x%x%x$") then
        return value
    end

    if value:match("^rgba?%([%d%s%.,%%/]+%)$") or value:match("^hsla?%([%d%s%.,%%/deg]+%)$") then return value end

    if value:match("^%a+$") then return value:lower() end

    return nil
end

local function url(value)
    if type(value) ~= "string" then return nil end

    if value:match("^https?://") or value:match("^nui://") then return cut(value, 500) end

    return nil
end

-- A Font Awesome name ("hand", "fa-hand", "fas fa-hand"), or an image link.
local function icon(value)
    if type(value) ~= "string" then return nil end

    local link = url(value)

    if link then return nil, link end

    local name = value:lower():match("([%w%-]+)%s*$")

    if not name then return nil end

    name = name:gsub("^fa%-", "")

    if #name < 1 or #name > 40 or not name:match("^[a-z0-9%-]+$") then return nil end

    return name
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

local function metadata(value)
    if type(value) ~= "table" then return nil end

    local out = {}

    local function add(label, shown, progress)
        if #out >= 12 then return end

        local row = { label = cut(label, 60) or "", value = cut(shown, 80) }

        if tonumber(progress) then row.progress = clamp(tonumber(progress), 0, 100) end

        if row.label ~= "" or row.value then out[#out + 1] = row end
    end

    if #value > 0 then
        for _, entry in ipairs(value) do
            if type(entry) == "table" then add(entry.label, entry.value, entry.progress) else add(entry) end
        end
    else
        local keys = {}

        for key in pairs(value) do
            if type(key) == "string" then keys[#keys + 1] = key end
        end

        table.sort(keys)

        for _, key in ipairs(keys) do add(key, value[key]) end
    end

    return #out > 0 and out or nil
end

-- Items as a list; a table keyed by title is listed by title.
local function listOf(options)
    if type(options) ~= "table" then return {} end
    if #options > 0 or next(options) == nil then return options end

    local keys = {}

    for key, item in pairs(options) do
        if type(item) == "table" then keys[#keys + 1] = key end
    end

    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)

    local out = {}

    for _, key in ipairs(keys) do
        local item = {}

        for field, value in pairs(options[key]) do item[field] = value end

        if item.title == nil then item.title = tostring(key) end

        out[#out + 1] = item
    end

    return out
end

local function actionable(item)
    return item.onSelect ~= nil or type(item.event) == "string" or type(item.serverEvent) == "string"
end

-- Whole dollars in the server's currency; a script's own words ("2,500 Coins") stay as given.
local function money(amount)
    local number = tonumber(amount)

    if not number then return cut(amount, 40) end

    number = math.floor(number + 0.5)

    local util = gg.util

    if util and util.formatMoney then
        local ok, text = pcall(util.formatMoney, number, 0)

        if ok and type(text) == "string" then return text end
    end

    local digits = tostring(math.abs(number)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")

    return (number < 0 and "-$" or "$") .. digits
end

-- MARK: What gets drawn

local function itemData(item)
    local iconName, iconImage = icon(item.icon)

    local data = {
        title       = cut(item.title, 120) or "",
        description = cut(item.description, 400),
        icon        = iconName,
        iconImage   = iconImage,
        iconColor   = colour(item.iconColor),
        image       = url(item.image),
        arrow       = item.arrow == true or nil,
        readOnly    = item.readOnly == true or nil,
        disabled    = item.disabled == true or nil,
        sub         = item.menu ~= nil or nil,
        metadata    = metadata(item.metadata),
        colorScheme = colour(item.colorScheme),
    }

    if tonumber(item.progress) then data.progress = clamp(tonumber(item.progress), 0, 100) end

    if not data.readOnly and not data.disabled and not data.sub and not actionable(item) then data.idle = true end

    return data
end

local function backOf(menu)
    if menu.parent and menus[menu.parent] then return menu.parent end
    if trail[menu.id] and menus[trail[menu.id]] then return trail[menu.id] end

    return nil
end

local function menuPayload(menu)
    local items = {}

    for index, item in ipairs(menu.items) do items[index] = itemData(item) end

    local back = backOf(menu)

    return {
        id       = cut(menu.id, 80),
        title    = cut(menu.title, 80) or "",
        accent   = colour(menu.accent),
        back     = back and { title = cut(menus[back].title, 60) or "" } or nil,
        canClose = menu.canClose ~= false,
        items    = items,
    }
end

local FIELD_TYPES = { number = "number", text = "text", input = "text", textarea = "textarea", select = "select", checkbox = "checkbox" }

local function fieldData(field)
    if type(field) == "string" then field = { type = "text", label = field } end
    if type(field) ~= "table" then return nil end

    local kind = FIELD_TYPES[field.type] or "text"

    local data = {
        type        = kind,
        label       = cut(field.label, 60) or "",
        description = cut(field.description, 200),
        placeholder = cut(field.placeholder, 80),
        required    = field.required == true or nil,
        disabled    = field.disabled == true or nil,
        icon        = (icon(field.icon)),
    }

    local choices = nil

    if kind == "number" then
        data.min       = tonumber(field.min)
        data.max       = tonumber(field.max)
        data.precision = tonumber(field.precision) and clamp(math.floor(tonumber(field.precision)), 0, 4) or nil
        data.default   = tonumber(field.default)
    elseif kind == "text" or kind == "textarea" then
        local limit = kind == "text" and 200 or 2000

        data.maxLength = clamp(math.floor(tonumber(field.maxLength) or tonumber(field.max) or limit), 1, limit)
        data.default   = cut(field.default, data.maxLength)
    elseif kind == "select" then
        data.options = {}
        choices = {}

        for _, option in ipairs(type(field.options) == "table" and field.options or {}) do
            local value, label = option, option

            if type(option) == "table" then value, label = option.value, option.label or option.value end

            if value ~= nil and #data.options < 100 then
                local key = tostring(value)

                choices[key] = value
                data.options[#data.options + 1] = { value = key, label = cut(label, 80) or key }
            end
        end

        if field.default ~= nil and choices[tostring(field.default)] ~= nil then data.default = tostring(field.default) end
    elseif kind == "checkbox" then
        data.default = field.checked == true or field.default == true or nil
    end

    return data, choices
end

-- The values a dialog sent back, checked again here: the page checks as you type, this
-- is what the script gets. Errors are { key, arg } for the page to word.
local function validate(fields, choices, values)
    values = type(values) == "table" and values or {}

    local out, errors = {}, nil

    local function fail(index, key, arg)
        errors = errors or {}
        errors[tostring(index)] = { key = key, arg = arg ~= nil and tostring(arg) or nil }
    end

    for index, field in ipairs(fields) do
        local raw = values[index]
        local value = nil

        if field.type == "checkbox" then
            value = raw == true

            if field.required and not value then fail(index, "menu_required") end
        else
            if raw == "" or raw == false then raw = nil end

            if field.type == "number" and raw ~= nil then
                value = tonumber(raw)

                if not value then
                    fail(index, "menu_number")
                elseif not field.precision and value ~= math.floor(value) then
                    fail(index, "menu_whole")
                    value = nil
                else
                    if field.precision then
                        local scale = 10 ^ field.precision
                        value = math.floor(value * scale + 0.5) / scale
                    end

                    if field.min and value < field.min then
                        fail(index, "menu_min", field.min)
                    elseif field.max and value > field.max then
                        fail(index, "menu_max", field.max)
                    end

                    if not field.precision then value = math.tointeger(value) or value end
                end
            elseif (field.type == "text" or field.type == "textarea") and raw ~= nil then
                value = type(raw) == "string" and raw or tostring(raw)

                if (utf8.len(value) or #value) > field.maxLength then fail(index, "menu_too_long", field.maxLength) end
            elseif field.type == "select" and raw ~= nil then
                local known = choices[index] or {}

                value = known[tostring(raw)]

                if value == nil then fail(index, "menu_option") end
            end

            if field.required and value == nil and not (errors and errors[tostring(index)]) then
                fail(index, "menu_required")
            end
        end

        out[index] = value
    end

    return out, errors
end

-- MARK: The screen

local function settle(state, value)
    if not state or not state.waiter or state.settled then return end

    state.settled = true
    state.waiter:resolve(value)
end

local function giveUp(state)
    settle(state, state.kind == "confirm" and false or nil)
end

local function suspendPanel()
    if suspended then return end

    local panel = rawget(gg, "panel")

    if panel and panel.suspend then
        suspended = true
        pcall(panel.suspend)
    end
end

local function resumePanel()
    if not suspended then return end

    suspended = false

    local nui = rawget(gg, "nui")

    if nui and nui.isBusy and nui.isBusy() then return end

    local panel = rawget(gg, "panel")

    if panel and panel.resume then pcall(panel.resume) end
end

local function draw(kind, payload)
    if GetResourceState(LIB) ~= "started" then return nil end

    local ok, token = pcall(function() return exports[LIB]:ggMenuShow(kind, payload) end)

    if not ok or not token then
        warnOnce("draw", "gg_lib could not draw the menu")
        return nil
    end

    suspendPanel()

    return token
end

local function take(state)
    local before = screen

    screen = state

    if before and before.waiter and before.waiter ~= state.waiter then giveUp(before) end
end

-- The screen went away: the player closed it, another script took it, or it was closed
-- from code. reason "picked" and "code" run no onExit.
local function gone(state, reason)
    if state.kind == "menu" then
        local menu = menus[state.id]

        if menu and menu.onExit and reason ~= "picked" and reason ~= "code" then
            CreateThread(function() run(menu.onExit) end)
        end
    end

    giveUp(state)

    if not screen then resumePanel() end
end

local function closeScreen(state, reason)
    if screen ~= state then return end

    screen = nil

    if GetResourceState(LIB) == "started" then
        pcall(function() return exports[LIB]:ggMenuClose(state.token) end)
    end

    gone(state, reason)
end

-- MARK: qb-menu and qb-input

-- qb-menu runs what a row asks from its own resource, so every row here fires this script's
-- own event with the row's number: the menus and callbacks stay in this script.
local QB_EVENT = ("gg_lib:menu:qb:%s"):format(RESOURCE)

local qbShown = nil   -- { token, id } while this script's menu is up in qb-menu
local qbCount = 0

-- gg_lib's menu words in the server's language, for what qb-menu and qb-input draw.
local function menuWords()
    if GetResourceState(LIB) ~= "started" then return {} end

    local ok, words = pcall(function() return exports[LIB]:ggMenuWords() end)

    return ok and type(words) == "table" and words or {}
end

-- qb-menu says nothing when the player closes it. It holds the cursor while it is up, so the
-- menu counts as closed once the cursor is gone and no row was picked.
local function qbWatch(shown)
    CreateThread(function()
        local started = GetGameTimer()

        while qbShown == shown and not IsNuiFocused() and GetGameTimer() - started < 1000 do Wait(50) end
        while qbShown == shown and IsNuiFocused() do Wait(200) end

        Wait(100)

        if qbShown ~= shown then return end

        qbShown = nil

        local menu = menus[shown.id]

        if menu and menu.onExit then run(menu.onExit) end
    end)
end

-- qb-menu and qb-input write their text into the page as HTML. GG UI shows text as written,
-- so it is escaped here and reads the same.
local ESCAPE = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }

local function plain(value)
    if type(value) ~= "string" then return value end

    return (value:gsub('[&<>"]', ESCAPE))
end

local function qbShow(menu)
    qbCount = qbCount + 1

    local token = qbCount
    local rows = { { header = plain(cut(menu.title, 80)) or "", isMenuHeader = true } }

    if backOf(menu) then
        rows[#rows + 1] = {
            header = plain(menuWords().menu_back) or "Back",
            icon   = "fas fa-arrow-left",
            params = { event = QB_EVENT, args = { token = token, back = true } },
        }
    end

    for index, item in ipairs(menu.items) do
        -- Font Awesome only: qb-menu reads any other icon as an inventory picture name.
        local name = icon(item.icon)

        rows[#rows + 1] = {
            header   = plain(cut(item.title, 120)) or "",
            txt      = plain(cut(item.description, 400)),
            icon     = name and ("fas fa-" .. name) or nil,
            disabled = (item.readOnly == true or item.disabled == true) or nil,
            params   = { event = QB_EVENT, args = { token = token, index = index } },
        }
    end

    local shown = { token = token, id = menu.id }

    qbShown = shown

    if not qb(OTHER.qb, "openMenu", rows) then
        qbShown = nil
        return false
    end

    qbWatch(shown)

    return true
end

local QB_TYPES = { number = "number", text = "text", textarea = "text", select = "select", checkbox = "checkbox" }

local function wording(words, problem)
    local said = words[problem.key] or problem.key

    if problem.arg == nil then return said end

    local ok, text = pcall(string.format, said, problem.arg)

    return ok and text or said
end

-- qb-input has no error line, so a value that fails the checks asks again with the problem
-- beside the field's label and what was typed kept.
local function qbInput(title, fields, opts)
    local clean, choices = {}, {}

    for _, field in ipairs(fields) do
        local data, known = fieldData(field)

        if data then
            clean[#clean + 1] = data
            choices[#clean] = known
        end
    end

    if #clean == 0 then return nil end

    local words = menuWords()
    local entered, errors = {}, nil

    for _ = 1, 10 do
        local inputs = {}

        for index, field in ipairs(clean) do
            local name = tostring(index)
            local problem = errors and errors[name]
            local text = problem and ("%s (%s)"):format(field.label, wording(words, problem)) or field.label
            local value = entered[index]

            if value == nil then value = field.default end

            local input = { text = plain(text), name = name, type = QB_TYPES[field.type] or "text" }

            if field.type == "checkbox" then
                input.options = { { value = name, text = plain(field.label), checked = value == true } }
            elseif field.type == "select" then
                input.options = {}

                for _, option in ipairs(field.options) do
                    input.options[#input.options + 1] = { value = option.value, text = plain(option.label) }
                end

                input.default = value ~= nil and tostring(value) or nil
                input.isRequired = field.required
            else
                input.default = value ~= nil and plain(tostring(value)) or nil
                input.isRequired = field.required
            end

            inputs[index] = input
        end

        local ran, answer = qb(QB_INPUT, "ShowInput", {
            header     = plain(cut(title, 80)) or "",
            submitText = plain(cut(opts.submit, 30) or words.menu_confirm or "Confirm"),
            inputs     = inputs,
        })

        if not ran or type(answer) ~= "table" then return nil end

        local values = {}

        for index, field in ipairs(clean) do
            local raw = answer[tostring(index)]

            if field.type == "checkbox" then
                raw = raw == true or raw == "true" or raw == "on" or raw == tostring(index)
            end

            values[index] = raw
            entered[index] = raw
        end

        local out
        out, errors = validate(clean, choices, values)

        if not errors then return out end
    end

    return nil
end

-- MARK: Menus

local function showOther(mode, menu)
    local data = {
        id       = menu.id,
        title    = menu.title,
        menu     = menu.parent,
        options  = menu.items,
        onExit   = menu.onExit,
        onBack   = menu.onBack,
        canClose = menu.canClose,
    }

    if mode == "lation" then
        if not lation("registerMenu", data) then return false end

        return (lation("showMenu", menu.id))
    end

    if not ox("registerContext", data) then return false end

    return (ox("showContext", menu.id))
end

local function showMenu(id, nav)
    id = tostring(id)

    local menu = menus[id]

    if not menu then return false end

    local mode = style()

    if mode == "qb" then
        if nav ~= "sub" and nav ~= "back" and not (qbShown and qbShown.id == id) then trail[id] = nil end

        return qbShow(menu)
    end

    if mode ~= "gg" then return showOther(mode, menu) end

    local refresh = screen and screen.kind == "menu" and screen.id == id

    if nav ~= "sub" and nav ~= "back" and not refresh then trail[id] = nil end

    local token = draw("menu", menuPayload(menu))

    if not token then return false end

    take({ token = token, kind = "menu", id = id })

    return true
end

local Handle = {}
Handle.__index = Handle

function Handle:show() return showMenu(self.id) end
function Handle:remove() return gg.menu.remove(self.id) end

function gg.menu.register(def)
    if type(def) ~= "table" or def.id == nil then return nil end

    local id = tostring(def.id)
    local parent = def.parent

    if parent == nil then parent = def.menu end

    menus[id] = {
        id       = id,
        title    = def.title,
        parent   = parent ~= nil and tostring(parent) or nil,
        items    = listOf(def.items or def.options),
        accent   = def.accent,
        canClose = def.canClose,
        onExit   = def.onExit,
        onBack   = def.onBack,
    }

    return setmetatable({ id = id }, Handle)
end

function gg.menu.remove(id)
    if id == nil then return false end

    id = tostring(id)
    menus[id], trail[id] = nil, nil

    return true
end

function gg.menu.show(def)
    if type(def) == "table" then
        local handle = gg.menu.register(def)

        if not handle then return false end

        return showMenu(handle.id)
    end

    if def == nil then return false end

    return showMenu(def)
end

function gg.menu.close(runExit)
    local mode = style()

    if mode == "ox" then return (ox("hideContext", runExit == true)) end
    if mode == "lation" then return (lation("hideMenu", runExit == true)) end

    if mode == "qb" then
        local shown = qbShown

        if not shown then return false end

        qbShown = nil
        qb(OTHER.qb, "closeMenu")

        local menu = runExit == true and menus[shown.id]

        if menu and menu.onExit then CreateThread(function() run(menu.onExit) end) end

        return true
    end

    if not screen then return false end

    closeScreen(screen, runExit == true and "closed" or "code")

    return true
end

function gg.menu.current()
    local mode = style()

    if mode == "ox" then return select(2, ox("getOpenContextMenu")) end
    if mode == "lation" then return select(2, lation("getOpenMenu")) end
    if mode == "qb" then return qbShown and qbShown.id or nil end

    return screen and screen.kind == "menu" and screen.id or nil
end

function gg.menu.isOpen()
    if style() ~= "gg" then return gg.menu.current() ~= nil end

    return screen ~= nil
end

-- MARK: Input and confirm

local function await(kind, payload, extra)
    local waiter = promise.new()
    local token = draw(kind, payload)

    if not token then return kind == "confirm" and false or nil end

    local state = { token = token, kind = kind, waiter = waiter, payload = payload }

    for key, value in pairs(extra or {}) do state[key] = value end

    take(state)

    return Citizen.Await(waiter)
end

function gg.menu.input(title, fields, opts)
    if type(title) == "table" and fields == nil then
        opts   = title
        title  = opts.title
        fields = opts.fields or opts.rows
    end

    opts = type(opts) == "table" and opts or {}
    fields = type(fields) == "table" and fields or {}

    local mode = style()

    if mode == "ox" then
        local ran, values = ox("inputDialog", title, fields, opts)

        return ran and values or nil
    end

    if mode == "lation" then
        local options = {}

        for index, field in ipairs(fields) do
            local copy = {}

            if type(field) == "table" then
                for key, value in pairs(field) do copy[key] = value end
            else
                copy = { type = "input", label = tostring(field) }
            end

            copy.placeholder = copy.placeholder or copy.description
            options[index] = copy
        end

        local ran, values = lation("input", { title = title, options = options })

        return ran and values or nil
    end

    if mode == "qb" then
        if GetResourceState(QB_INPUT) == "started" then return qbInput(title, fields, opts) end

        warnOnce(QB_INPUT, "menus are set to qb-menu, but qb-input is not running; GG UI draws input dialogs")
    end

    local clean, choices = {}, {}

    for index, field in ipairs(fields) do
        local data, known = fieldData(field)

        if data then
            clean[#clean + 1] = data
            choices[#clean] = known
        end
    end

    if #clean == 0 then return nil end

    local payload = {
        title    = cut(title, 80) or "",
        accent   = colour(opts.accent),
        fields   = clean,
        canClose = opts.canClose ~= false,
        submit   = cut(opts.submit, 30),
    }

    return await("input", payload, { fields = clean, choices = choices })
end

function gg.menu.confirm(data)
    if type(data) ~= "table" then data = { title = tostring(data or "") } end

    local labels = type(data.labels) == "table" and data.labels or {}
    local amount = money(data.amount)
    local title  = cut(data.title or data.header, 120) or ""
    local text   = cut(data.text or data.content, 800)

    local mode = style()

    -- qb-menu has no confirm card: under qb it stays GG UI.
    if mode == "ox" or mode == "lation" then
        local shown = title:find("%s", 1, true) and title:gsub("%%s", ((amount or ""):gsub("%%", "%%%%"))) or title
        local lines = { text }

        if amount and not title:find("%s", 1, true) then lines[#lines + 1] = amount end
        if data.account then lines[#lines + 1] = tostring(data.account) end

        local alert = {
            header   = shown,
            content  = table.concat(lines, "\n\n"),
            centered = true,
            cancel   = data.cancel ~= false,
            labels   = labels,
        }

        local answer

        if mode == "lation" then
            local _, said = lation("alert", alert)
            answer = said
        else
            local _, said = ox("alertDialog", alert)
            answer = said
        end

        return answer == "confirm"
    end

    if not amount then title = title:gsub("%%s", "") end

    local payload = {
        title    = title,
        text     = text,
        amount   = amount,
        account  = cut(data.account, 60),
        accent   = colour(data.accent),
        icon     = (icon(data.icon)),
        confirm  = cut(labels.confirm, 30),
        cancel   = cut(labels.cancel, 30),
        noCancel = data.cancel == false or nil,
        danger   = data.danger == true or nil,
        canClose = data.canClose ~= false,
    }

    return await("confirm", payload) == true
end

-- MARK: What the player did

local function onPick(state, index)
    if state.kind ~= "menu" or state.picking then return end

    local menu = menus[state.id]
    local item = menu and menu.items[tonumber(index) or 0]

    if type(item) ~= "table" or item.readOnly or item.disabled then return end

    if item.menu ~= nil then
        local target = tostring(item.menu)

        if not menus[target] then return end

        trail[target] = state.id

        return showMenu(target, "sub")
    end

    if not actionable(item) then return end

    state.picking = true

    local done = false

    CreateThread(function()
        run(item.onSelect, item.args)

        if type(item.event) == "string" then TriggerEvent(item.event, item.args) end
        if type(item.serverEvent) == "string" then TriggerServerEvent(item.serverEvent, item.args) end

        done = true
    end)

    CreateThread(function()
        local deadline = GetGameTimer() + HOLD_MS

        while not done and GetGameTimer() < deadline do Wait(0) end

        closeScreen(state, "picked")
    end)
end

local function onBack(state)
    if state.kind ~= "menu" then return end

    local menu = menus[state.id]

    if not menu then return closeScreen(state, "code") end

    local target = backOf(menu)

    if menu.onBack then CreateThread(function() run(menu.onBack) end) end

    if target then return showMenu(target, "back") end

    closeScreen(state, "closed")
end

local function reshow(state, payload)
    local token = draw(state.kind, payload)

    if not token then
        screen = nil
        return gone(state, "code")
    end

    state.token = token
end

local function onSubmit(state, values)
    if state.kind ~= "input" then return end

    local clean, errors = validate(state.fields, state.choices, values)

    if errors then
        state.payload.values = values
        state.payload.errors = errors

        return reshow(state, state.payload)
    end

    if screen ~= state then return end

    screen = nil
    pcall(function() return exports[LIB]:ggMenuClose(state.token) end)
    settle(state, clean)

    if not screen then resumePanel() end
end

local function onAnswer(state, yes)
    if state.kind ~= "confirm" or screen ~= state then return end

    screen = nil
    pcall(function() return exports[LIB]:ggMenuClose(state.token) end)
    settle(state, yes == true)

    if not screen then resumePanel() end
end

AddEventHandler(EVENT, function(token, event, data)
    local state = screen

    if not state or state.token ~= token then return end

    data = type(data) == "table" and data or {}

    if event == "closed" then
        screen = nil
        gone(state, data.reason == "taken" and "taken" or "closed")
    elseif event == "pick" then
        onPick(state, data.index)
    elseif event == "back" then
        onBack(state)
    elseif event == "submit" then
        onSubmit(state, data.values)
    elseif event == "answer" then
        onAnswer(state, data.yes)
    end
end)

-- A row picked in qb-menu. It has closed itself by now.
AddEventHandler(QB_EVENT, function(args)
    local shown = qbShown

    if type(args) ~= "table" or not shown or args.token ~= shown.token then return end

    qbShown = nil

    local menu = menus[shown.id]

    if not menu then return end

    if args.back then
        if menu.onBack then CreateThread(function() run(menu.onBack) end) end

        local target = backOf(menu)

        if target then return showMenu(target, "back") end
        if menu.onExit then CreateThread(function() run(menu.onExit) end) end

        return
    end

    local item = menu.items[tonumber(args.index) or 0]

    if type(item) ~= "table" then return end

    if item.menu ~= nil and menus[tostring(item.menu)] then
        local target = tostring(item.menu)

        trail[target] = shown.id

        return showMenu(target, "sub")
    end

    -- qb-menu closes on any click; a row with nothing to do puts the same menu back.
    if item.readOnly or item.disabled or not actionable(item) then return qbShow(menu) end

    CreateThread(function()
        run(item.onSelect, item.args)

        if type(item.event) == "string" then TriggerEvent(item.event, item.args) end
        if type(item.serverEvent) == "string" then TriggerServerEvent(item.serverEvent, item.args) end
    end)
end)

AddEventHandler("onClientResourceStop", function(resource)
    if resource ~= LIB and resource ~= RESOURCE then return end

    -- This script's menu in qb-menu would fire an event nobody answers any more.
    if resource == RESOURCE and qbShown then
        qbShown = nil
        qb(OTHER.qb, "closeMenu")
    end

    local state = screen

    if not state then return end

    screen = nil

    if resource == RESOURCE and GetResourceState(LIB) == "started" then
        pcall(function() return exports[LIB]:ggMenuClose(state.token) end)
    end

    giveUp(state)
end)

-- MARK: Older shapes

gg.menu.open = function(data, options)
    if type(data) ~= "table" then return false end

    local def = {}

    for key, value in pairs(data) do def[key] = value end

    def.items = options or data.options

    return gg.menu.show(def)
end

gg.menu.inputMenu = function(data)
    if type(data) ~= "table" then return false end

    local quantity = type(data.quantity) == "table" and data.quantity or {}

    local values = gg.menu.input(data.title or "Input", {
        {
            type        = data.type or "number",
            label       = data.label or "Value",
            description = data.description,
            required    = data.required ~= false,
            default     = data.default,
            min         = tonumber(quantity.min) or 0,
            max         = tonumber(quantity.max) or 999999,
        },
    })

    return values or false
end

gg.menu.alertDialog = function(data)
    if type(data) ~= "table" then return "cancel" end

    local labels = type(data.labels) == "table" and data.labels or {}

    local yes = gg.menu.confirm({
        title    = data.header,
        text     = data.content,
        labels   = labels,
        cancel   = data.cancel == true,
    })

    return yes and "confirm" or "cancel"
end

gg.menu.getOpenContextMenu = function()
    return gg.menu.current()
end
