-- One-off search for an alchemy multiplier among the game's item params,
-- run at startup when Settings.PARAM_SCAN is on.
--
-- The wiki gives some items their own alchemy multiplier (runes: 0.2
-- instead of 0.6; also the Death Lotus, Seasinger and Tetsu sets). ObjType
-- has no alch field, so if the game stores it, it's a param. There is no
-- list of params, so like the quest lookup (requirements.lua) ids are
-- probed one by one with config.Param.FromID, in the background.
--
-- Reported (console, and RNEI_paramscan for tools/read_errlog.py):
--   * params whose name mentions alch / value / price / cost / mult
--   * params a rune with a multiplier has but an ordinary item doesn't,
--     with each test item's value

local Store = require("rnei/store")
local Log = require("rnei/log")
local Tasks = require("rnei/tasks")
local Safe = require("rnei/safe")

local ParamScan = {}

local RESULT_KEY = "RNEI_paramscan"
local MAX_ID, MAX_MISSES = 30000, 3000
local NAME_HINTS = { "alch", "value", "price", "cost", "mult" }

-- Items with a wiki alchemy multiplier, and ordinary ones to compare with.
local SPECIAL = { { 556, "Air rune" }, { 554, "Fire rune" }, { 561, "Nature rune" } }
local ORDINARY = { { 314, "Feather" }, { 4151, "Abyssal whip" } }

local lines = {}

local function report(message, ...)
    local text = select("#", ...) > 0 and formatStr(message, ...) or message
    lines[#lines + 1] = text
    Log.Info("paramscan: " .. text)
    Store.Set(RESULT_KEY, table.concat(lines, "\n"):sub(-120000))   -- one value holds up to 127 KB
end

local function objs(list)
    local out = {}
    for _, entry in ipairs(list) do
        local ok, obj = pcall(config.Obj.FromID, entry[1])
        if ok and obj then out[#out + 1] = { obj = obj, name = entry[2] } end
    end
    return out
end

-- "Air rune=20, Feather=-" for the test items.
local function values(param, items)
    local parts = {}
    for _, item in ipairs(items) do
        local value = "-"
        if Safe.Call(item.obj, "HasParam", param) == true then
            value = tostring(Safe.Call(item.obj, "GetParamValue", param))
        end
        parts[#parts + 1] = item.name .. "=" .. value
    end
    return table.concat(parts, ", ")
end

local function hasAny(param, items)
    for _, item in ipairs(items) do
        if Safe.Call(item.obj, "HasParam", param) == true then return true end
    end
    return false
end

local function nameHint(name)
    local lower = name:lower()
    for _, hint in ipairs(NAME_HINTS) do
        if lower:find(hint, 1, true) then return true end
    end
    return false
end

function ParamScan.Start()
    lines = {}
    local special, ordinary = objs(SPECIAL), objs(ORDINARY)
    local all = {}
    for _, item in ipairs(special) do all[#all + 1] = item end
    for _, item in ipairs(ordinary) do all[#all + 1] = item end
    report("started: test items {} special, {} ordinary", #special, #ordinary)

    local id, misses, found = 0, 0, 0
    Tasks.Start("param scan", function()
        local ok, param = pcall(config.Param.FromID, id)
        local name = ok and param ~= nil and Safe.Read(param, "configName")
        if type(name) == "string" and name ~= "" then
            misses, found = 0, found + 1
            local onlySpecial = hasAny(param, special) and not hasAny(param, ordinary)
            if nameHint(name) or onlySpecial then
                report("{} ({}){}: {}  [default {}]", name, id, onlySpecial and " ONLY ON SPECIAL ITEMS" or "",
                    values(param, all), tostring(Safe.Read(param, "defaultValue")))
            end
        else
            misses = misses + 1
        end
        id = id + 1
        if misses < MAX_MISSES and id < MAX_ID then return false end
        report("done: {} params found, last id tried {}", found, id - 1)
        return true
    end)
end

return ParamScan
