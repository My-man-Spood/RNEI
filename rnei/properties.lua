-- The item page's row of property icons: equipable, tradeable, disassembly,
-- noteable, stackable, quest item. Each icon is full colour when the property applies
-- and greyed out when it doesn't (or isn't known); hovering shows it in words
-- (PrettyUI tooltips).
--
-- Icons: resources/properties/<name>.png and <name>_off.png
-- (tools/fetch_property_icons.py). Facts come from the game's API where it
-- has them (equip options, tradeable, stack type) and from the wiki
-- (items.lua, via ItemDB) for disassembly and noting.

local Log = require("rnei/log")
local Widgets = require("rnei/widgets")
local ItemDB = require("rnei/itemdb")
local Text = require("rnei/text")

local Properties = {}

local ICON = 24      -- drawn size (the files are 32x32)
local GAP = 6
local COUNT = 6
local ROW_W = COUNT * ICON + (COUNT - 1) * GAP
Properties.WIDTH, Properties.HEIGHT = ROW_W, ICON

local STACK_ALWAYS = 1   -- ObjStackType.ALWAYS; variants.lua compares stackType with 1 too

-- A loaded image from resources/properties/, or nil.
local function image(name)
    local ok, res = pcall(function()
        local res = Plugin.resources.properties[name]
        if res and not res.loaded then res:Load() end
        return res
    end)
    if not ok or res == nil then
        -- the client lists a plugin's resources when it scans plugin folders:
        -- new files need "prf" before "prl"
        local folders = {}
        pcall(function() for key in pairs(Plugin.resources) do folders[#folders + 1] = tostring(key) end end)
        Log.Info("no property icon {} ({}) - resource folders seen: {}; new files need prf, then prl",
            name, ok and "missing" or tostring(res), table.concat(folders, ", "))
        return nil
    end
    return res
end

local function safeRead(obj, field)
    if obj == nil then return nil end
    local ok, value = pcall(function() return obj[field] end)
    if not ok then return nil end
    return value   -- not "ok and value or nil": that turns false into nil
end

---------------------------------------------------------------------------
-- Facts. Each returns on (true / false / nil = unknown) and the tooltip.
---------------------------------------------------------------------------
local EQUIP_OPTIONS = { wear = true, wield = true, equip = true }

local function equipable(_, obj)
    local options = safeRead(obj, "interfaceOpNames")
    if type(options) ~= "table" and type(options) ~= "userdata" then return nil, "Equipable: unknown" end
    local found = false
    pcall(function()
        for _, option in pairs(options) do
            if EQUIP_OPTIONS[tostring(option):lower()] then found = true end
        end
    end)
    return found, found and "Equipable" or "Not equipable"
end

local function tradeable(_, obj)
    local trade, onGE = safeRead(obj, "isTradeable"), safeRead(obj, "isStockmarket")
    if onGE == true then return true, "Tradeable on the Grand Exchange" end
    if trade == true then return true, "Tradeable (not on the Grand Exchange)" end
    if trade == false then return false, "Not tradeable" end
    return nil, "Tradeable: unknown"
end

local DISASSEMBLY = {
    ["true"]       = { true, "Can be disassembled" },
    ["false"]      = { false, "Can't be disassembled" },
    ["restricted"] = { false, "Can't be disassembled (restricted)" },
}

local function disassemble(item)
    local info = ItemDB.Info(item.id)
    local known = info and DISASSEMBLY[tostring(info.di):lower()]
    if known then return known[1], known[2] end
    return nil, "Disassembly: unknown"
end

local function noteable(item)
    local info = ItemDB.Info(item.id)
    if info == nil then return nil, "Noteable: unknown" end   -- items.lua only writes no=true
    return info.no == true, info.no and "Noteable" or "Not noteable"
end

local function stackable(_, obj)
    local stackType = safeRead(obj, "stackType")
    if stackType == nil then return nil, "Stackable: unknown" end
    local stacks = stackType == STACK_ALWAYS
    return stacks, stacks and "Stackable" or "Not stackable"
end

-- ObjType.quests: "a list of all quests related to this config".
local function quest(_, obj)
    local list = safeRead(obj, "quests")
    if list == nil then return nil, "Quest item: unknown" end
    local names = {}
    pcall(function()
        for _, q in pairs(list) do
            local name = safeRead(q, "name")
            if type(name) == "string" and name ~= "" then names[#names + 1] = Text.StripTags(name) end
        end
    end)
    if #names == 0 then return false, "Not a quest item" end
    return true, "Quest item: " .. table.concat(names, ", ")
end

local PROPERTIES = {
    { name = "equipable",   fact = equipable },
    { name = "tradeable",   fact = tradeable },
    { name = "disassemble", fact = disassemble },
    { name = "noteable",    fact = noteable },
    { name = "stackable",   fact = stackable },
    { name = "quest",       fact = quest },
}

---------------------------------------------------------------------------
-- The row
---------------------------------------------------------------------------
-- Creates the icon row on `parent` (hidden until the first Show).
-- overlayParent: where tooltips are drawn. PrettyUI needs a host such as
-- window.content; a plain layer is refused ("this parent cannot host a
-- content container"), so icons are native sprites with Tooltip.attach.
-- Tooltip.attach places the tooltip from the icon's position within its
-- own parent, read as a position in overlayParent: so the icons are direct
-- children of `parent`, which must sit at overlayParent's top-left (the
-- page view does). Inside a row layer, tooltips showed up at the far left.
-- Each step uses plain pcall: a failure inside PrettyUI once reached our
-- xpcall handler as "error in error handling" (no message), and the icon
-- row must never stop the window from being built.
local function step(what, fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok then Log.Error("property icons: " .. what, tostring(result)) end
    return ok and result or nil
end

function Properties.New(parent, overlayParent)
    local row = setmetatable({ icons = {} }, { __index = Properties })
    for i, property in ipairs(PROPERTIES) do
        local icon = {
            on = image(property.name),
            off = image(property.name .. "_off"),
        }
        icon.sprite = step("sprite " .. property.name, Widgets.NewSprite, parent)
        if icon.sprite then
            icon.sprite.hidden = true
            if icon.off then step("image " .. property.name, function() icon.sprite.sprite = icon.off end) end
            icon.tooltip = step("tooltip " .. property.name, prettyui.Tooltip.attach,
                icon.sprite, overlayParent, { text = property.name, placement = "below" })
        end
        row.icons[i] = icon
    end
    return row
end

function Properties:Place(x, y)
    for i, icon in ipairs(self.icons) do
        if icon.sprite then Widgets.Place(icon.sprite, x + (i - 1) * (ICON + GAP), y, ICON, ICON) end
    end
end

-- Shows item's properties. obj: its config.Obj, or nil.
function Properties:Show(item, obj)
    for i, property in ipairs(PROPERTIES) do
        local icon = self.icons[i]
        local ok, on, tooltip = pcall(property.fact, item, obj)
        if not ok then
            Log.Error("item property " .. property.name, on)
            on, tooltip = nil, property.name .. ": unknown"
        end
        local wanted = on and icon.on or icon.off
        if icon.sprite and wanted then
            step("image " .. property.name, function() icon.sprite.sprite = wanted end)
        end
        if icon.tooltip then step("tooltip text " .. property.name, icon.tooltip.SetText, icon.tooltip, tooltip) end
    end
    for _, icon in ipairs(self.icons) do
        if icon.sprite then icon.sprite.hidden = false end
    end
end

return Properties
