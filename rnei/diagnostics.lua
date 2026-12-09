-- Debug output for the item page's Debug button (shown with Settings.DEBUG).
-- Loaded only when the button is clicked.

local Log = require("rnei/log")
local Icons = require("rnei/icons")
local Variants = require("rnei/variants")

local Diagnostics = {}

-- Item fields that tell normal / noted / lent copies apart, plus
-- undocumented guesses (none existed for the whip; kept in case).
local ITEM_FIELDS = {
    "name", "stackType", "isTradeable", "isStockmarket", "cost",
    "category", "isMembers", "teamID", "stockmarketBuyLimit",
    "certLink", "certTemplate", "isCert", "isNoted", "noteLink",
    "lentLink", "lentTemplate", "isLent", "isBorrowed", "lendLink",
    "placeholderLink", "placeholderTemplate", "dummyItem", "boughtLink",
}

local function read(object, field)
    local ok, value = pcall(function() return object[field] end)
    if ok then return value end
    return nil
end

-- "a/b/c" from a list of values (op names, param types...).
local function joined(list, toText)
    local parts = {}
    pcall(function()
        for _, value in pairs(list) do parts[#parts + 1] = toText(value) end
    end)
    return table.concat(parts, "/"), #parts
end

local function describeItem(objId, tag)
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then
        Log.Info("obj {} {}: not found", objId, tag)
        return
    end
    local parts = {}
    for _, field in ipairs(ITEM_FIELDS) do
        local value = read(obj, field)
        if value ~= nil then parts[#parts + 1] = field .. "=" .. tostring(value) end
    end
    local ops = read(obj, "interfaceOpNames")
    if type(ops) == "table" then parts[#parts + 1] = "ops=[" .. joined(ops, tostring) .. "]" end
    local groundOps = read(obj, "groundOpNames")
    if type(groundOps) == "table" then parts[#parts + 1] = "groundOps=[" .. joined(groundOps, tostring) .. "]" end
    local params = read(obj, "params")
    if type(params) == "table" then
        local names, count = joined(params, function(param) return tostring(read(param, "configName") or "?") end)
        parts[#parts + 1] = "params(" .. count .. ")=[" .. names .. "]"
    end
    Log.Info("obj {} {}: {}", objId, tag, table.concat(parts, " "))
end

-- The item shown, then every same-named copy the variant filter hid.
function Diagnostics.Item(item)
    Log.Info("---- debug: {} ----", item.name)
    describeItem(item.id, "(shown)")
    for _, hidden in ipairs(Variants.HiddenFor(item.lname)) do
        describeItem(hidden.id, "(hidden: " .. hidden.reason .. ")")
    end
end

-- What the icon lookups can see: plugin resources and map icon names.
function Diagnostics.Icons()
    Log.Info("---- icon diagnostics ----")
    for _, folder in ipairs({ "skills", "processes" }) do
        local names = {}
        pcall(function()
            for name in pairs(Plugin.resources[folder]) do names[#names + 1] = tostring(name) end
        end)
        Log.Info("resources.{}: {} files", folder, #names)
    end

    local all = Icons.MapIconNames()
    local facilities = {}
    for _, name in ipairs(all) do
        for _, word in ipairs({ "anvil", "furnace", "range", "loom", "spinning", "workbench", "altar" }) do
            if name:find(word, 1, true) then
                facilities[#facilities + 1] = name
                break
            end
        end
    end
    Log.Info("map icon names: {} total; facility-like: [{}]", #all,
        table.concat(facilities, ", ", 1, math.min(#facilities, 25)))
end

return Diagnostics
