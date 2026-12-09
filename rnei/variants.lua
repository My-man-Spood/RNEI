-- Hiding copies of items from the search results.
--
-- Many items exist several times under one name: noted, lent, degraded,
-- quest-prop and pre-rework copies. The API has no flag for any of them, so
-- they are recognised by what in-game inspection showed.
--
-- While scanning (Variants.Accept), from the item itself:
--   old stats  old-style stab/slash/crush params; current items use the
--              COMBATV2_* params (house storage copies, pre-combat-update items)
--   broken     "(broken)" in the name or ITEM_DEGRADE_BROKEN_ITEM
--              (Broken elder rune longsword 45552)
--   degraded   ITEM_DEGRADE_USED (Elder rune longsword 45551 vs the fresh 45549)
-- and by comparing it with the first item found with the same name:
--   noted      stackable without params, the other isn't stackable
--              (Abyssal whip 4151 normal / 4152 noted)
--   special    quest / tutorial / minigame props: untradeable, only params
--              DESTROYONDROP / NONBANKABLE, no Discard (Abyssal whip 4178, 14661)
--   lent       untradeable with a Discard option, the other is tradeable (13444)
--
-- After the scan (Variants.Finalize), per group of same-named items, for
-- untradeable copies that only the whole group reveals:
--   obsolete       a "Convert" option (Rune platebody 1127 vs 45543, which has
--                  a *higher* id so the scan-time rules miss it)
--   house storage  POH_REAL_ITEM param (Rune platebody (g) 10798)
--   special        as above

local Settings = require("rnei/settings")
local Log = require("rnei/log")

local Variants = {}

local OLD_STAT_PARAMS = { "STABATTACK", "SLASHATTACK", "CRUSHATTACK",
                          "STABDEFENCE", "SLASHDEFENCE", "CRUSHDEFENCE" }

local hiddenByName = {}   -- lowercased name -> { {id=, reason=}, ... }
local hiddenBase = {}     -- lowercased name -> first item hidden for what it is
local hiddenCounts = {}   -- reason -> number of items hidden for it

local function hide(item, reason)
    hiddenCounts[reason] = (hiddenCounts[reason] or 0) + 1
    hiddenByName[item.lname] = hiddenByName[item.lname] or {}
    table.insert(hiddenByName[item.lname], { id = item.id, reason = reason })
end

-- Hidden for what it is: its own noted / lent copies are still compared with
-- it (noted Broken elder rune longsword 45553).
local function hideAsBase(item, reason)
    hiddenBase[item.lname] = hiddenBase[item.lname] or item
    hide(item, reason)
end

---------------------------------------------------------------------------
-- Item properties
---------------------------------------------------------------------------
local paramTypes = {}   -- param name -> ParamType, or false if the client lacks it

local function paramType(name)
    if paramTypes[name] == nil then
        local ok, found = pcall(function() return config.Param[name] end)
        paramTypes[name] = (ok and found) or false
        Log.Debug("variant filter: param {} {}", name, paramTypes[name] and "found" or "NOT found")
    end
    return paramTypes[name]
end

local function hasParam(obj, name)
    local param = paramType(name)
    if not param then return false end
    local ok, has = pcall(function() return obj:HasParam(param) end)
    return ok and has == true
end

local function hasAnyParam(obj, names)
    for _, name in ipairs(names) do
        if hasParam(obj, name) then return true end
    end
    return false
end

-- What the variant rules look at. A field stays nil if it can't be read.
local function factsOf(obj)
    local facts = {}
    pcall(function() facts.stackable = obj.stackType == 1 end)
    pcall(function() facts.tradeable = obj.isTradeable end)
    pcall(function() facts.onGE = obj.isStockmarket end)
    pcall(function()
        local names, count = {}, 0
        for _, param in pairs(obj.params) do
            count = count + 1
            local ok, name = pcall(function() return param.configName end)
            if ok and name then names[name] = true end
        end
        facts.paramNames, facts.paramCount = names, count
    end)
    pcall(function()
        for _, option in pairs(obj.interfaceOpNames) do
            local name = tostring(option):lower()
            if name == "discard" then facts.hasDiscard = true end
            if name == "convert" then facts.hasConvert = true end
        end
    end)
    return facts
end

local function factsOfItem(item)
    if item.facts == nil then
        local ok, obj = pcall(config.Obj.FromID, item.id)
        item.facts = (ok and obj ~= nil) and factsOf(obj) or {}
    end
    return item.facts
end

local function isPropOnly(facts)
    local params = facts.paramNames or {}
    return (params.DESTROYONDROP or params.NONBANKABLE) and not facts.hasDiscard
end

---------------------------------------------------------------------------
-- During the scan
---------------------------------------------------------------------------
local function ownReason(item, obj)
    if hasAnyParam(obj, OLD_STAT_PARAMS) then return "old stats" end
    if item.lname:find("(broken)", 1, true) then return "broken" end
    if hasParam(obj, "ITEM_DEGRADE_BROKEN_ITEM") then return "broken" end
    if hasParam(obj, "ITEM_DEGRADE_USED") then return "degraded" end
    return nil
end

local function copyReason(facts, first)
    if facts.stackable and facts.paramCount == 0 and first.stackable == false then
        return "noted"
    end
    if facts.tradeable == false and first.tradeable == true then
        if facts.paramNames and isPropOnly(facts) then return "special" end
        if facts.hasDiscard then return "lent" end
    end
    return nil
end

-- True if the item should be listed. `listedByName` maps lowercased names to
-- the items listed so far.
function Variants.Accept(item, obj, listedByName)
    if not Settings.FILTER_VARIANTS then return true end

    local reason = ownReason(item, obj)
    if reason then
        hideAsBase(item, reason)
        return false
    end

    local first = listedByName[item.lname] or hiddenBase[item.lname]
    if first == nil then return true end
    reason = copyReason(factsOf(obj), factsOfItem(first))
    if reason then
        hide(item, reason)
        return false
    end
    return true
end

---------------------------------------------------------------------------
-- After the scan
---------------------------------------------------------------------------
local function groupReason(facts)
    if facts.tradeable ~= false then return nil end
    if facts.hasConvert then return "obsolete" end
    if (facts.paramNames or {}).POH_REAL_ITEM then return "house storage" end
    if isPropOnly(facts) then return "special" end
    return nil
end

local function any(items, test)
    for _, item in ipairs(items) do
        if test(item) then return true end
    end
    return false
end

-- The version a name should open: tradeable > on the GE > most params.
local function score(item)
    local facts = item.facts or {}
    return (facts.tradeable and 1000 or 0) + (facts.onGE and 500 or 0) + (facts.paramCount or 0)
end

local function groupByName(items)
    local groups = {}
    for _, item in ipairs(items) do
        local group = groups[item.lname]
        if group then group[#group + 1] = item else groups[item.lname] = { item } end
    end
    return groups
end

-- Hides obsolete copies in each group of same-named items and points
-- listedByName at the best remaining one. Returns the items still listed.
function Variants.Finalize(items, listedByName)
    if not Settings.FILTER_VARIANTS then return items end

    local removed = {}
    for lname, group in pairs(groupByName(items)) do
        if #group > 1 then
            for _, item in ipairs(group) do factsOfItem(item) end
            local hasCurrent = any(group, function(it) return not it.facts.hasConvert end)
            local hasTradeable = any(group, function(it) return it.facts.tradeable == true end)
            if hasCurrent and hasTradeable then
                for _, item in ipairs(group) do
                    local reason = groupReason(item.facts)
                    if reason then
                        removed[item] = true
                        hide(item, reason)
                    end
                end
            end

            local best
            for _, item in ipairs(group) do
                if not removed[item] and (best == nil or score(item) > score(best)) then best = item end
            end
            if best then listedByName[lname] = best end
        end
    end

    if next(removed) == nil then return items end
    local kept = {}
    for _, item in ipairs(items) do
        if not removed[item] then kept[#kept + 1] = item end
    end
    return kept
end

-- { {id=, reason=}, ... } hidden under this lowercased name.
function Variants.HiddenFor(lname)
    return hiddenByName[lname] or {}
end

-- "12 noted, 3 lent, ..." (or "none")
function Variants.Summary()
    local reasons = {}
    for reason in pairs(hiddenCounts) do reasons[#reasons + 1] = reason end
    table.sort(reasons)
    local parts = {}
    for _, reason in ipairs(reasons) do
        parts[#parts + 1] = hiddenCounts[reason] .. " " .. reason
    end
    return #parts > 0 and table.concat(parts, ", ") or "none"
end

return Variants
