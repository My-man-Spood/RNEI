-- The item catalogue: every listed item, found by a background scan.
--
-- The API has no "list all items" call. If objlist.lua holds the output of
-- the `pan Obj` console command, those ids are looked up; otherwise ids are
-- probed in increasing order until a long run of missing ones. The scan is
-- a background task (tasks.lua), so it only uses a few ms per logic tick.
--
-- While scanning, Catalog.Items() grows. Then the variant filter's last pass
-- (Variants.NewFinalizer, phase "filtering") replaces it with the final list
-- and Catalog.IsDone() turns true.

local Log = require("rnei/log")
local Store = require("rnei/store")
local Text = require("rnei/text")
local Tasks = require("rnei/tasks")
local Safe = require("rnei/safe")
local Variants = require("rnei/variants")

local Catalog = {}

local MAX_MISSES   = 5000     -- probing stops after this many missing ids in a row
local MAX_ID       = 250000   -- hard safety cap for probing

-- Progress while probing: the end isn't known, so it's estimated from the
-- last id the previous scan probed (saved), or this guess the first time.
local KEY_LAST_PROBED   = "RNEI_scan_last_id"
local GUESS_LAST_PROBED = 75000
local SCAN_SHARE = 0.75  -- share of the progress bar for the scan; the rest is filtering

local items = {}    -- { {id=, name=, lname=}, ... } in id order
local byName = {}   -- lowercased name -> the item that name opens

local phase = "scanning"   -- scanning | filtering | done
local progress = 0         -- 0..1, see Catalog.Progress

function Catalog.Items() return items end
function Catalog.Count() return #items end
function Catalog.IsDone() return phase == "done" end

-- "scanning", then "filtering" (the variant filter's last pass), then "done".
function Catalog.Phase() return phase end

-- How far the whole scan is, from 0 to 1 (an estimate while probing).
function Catalog.Progress() return progress end

function Catalog.ByName(name)
    if not name then return nil end
    return byName[name:lower()]
end

-- "Hammer", "Needle, Thread", "Knife or Hatchet" -> the first that's an item.
function Catalog.FindTool(toolText)
    if Text.IsBlank(toolText) then return nil end
    for name in (toolText:gsub(" or ", ",")):gmatch("[^,]+") do
        local item = Catalog.ByName(Text.Trim(name))
        if item then return item end
    end
    return nil
end

-- The ids in objlist.lua (the first number on each line), sorted, or nil.
local function loadIdList()
    local ok, text = pcall(require, "objlist")
    if not ok then
        Log.Info("objlist.lua not loaded: {}", tostring(text))
        return nil
    end
    if type(text) ~= "string" then return nil end
    local ids, seen = {}, {}
    for line in text:gmatch("[^\r\n]+") do
        local id = tonumber(line:match("^%s*(%d+)") or line:match("(%d+)"))
        if id and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    if #ids == 0 then return nil end
    table.sort(ids)
    return ids
end

local function lookup(objId)
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then return nil end
    local name = Safe.Read(obj, "name")
    if type(name) ~= "string" or name == "" or name == "null" then
        return nil
    end
    return { id = objId, name = name, lname = name:lower() }, obj
end

-- Looks the id up and lists the item unless it's a hidden variant.
-- Returns true if the id is an item at all.
local function consider(objId)
    local item, obj = lookup(objId)
    if item == nil then return false end
    if Variants.Accept(item, obj, byName) then
        items[#items + 1] = item
        byName[item.lname] = byName[item.lname] or item
    end
    return true
end

---------------------------------------------------------------------------
-- The background scan, one id per step (see tasks.lua)
---------------------------------------------------------------------------
local scan = {
    ids = nil,          -- ids from objlist.lua, or nil to probe
    pos = 0,            -- index into scan.ids of the last id looked up
    nextId = 0,         -- next id to probe
    misses = 0,         -- missing ids in a row while probing
    expectedLast = nil, -- estimated last id, for progress while probing
    lastId = nil,       -- last id looked up, once the scan loop is over
    filter = nil,       -- the variant filter's last pass, once started
}

-- While filtering: what the variant filter's last pass is doing, for the
-- status text. nil otherwise.
function Catalog.Activity()
    if phase ~= "filtering" or scan.filter == nil then return nil end
    return scan.filter:Describe()
end

-- Looks up the next id from objlist.lua. Returns true after the last one.
local function scanListedStep()
    scan.pos = scan.pos + 1
    consider(scan.ids[scan.pos])
    progress = SCAN_SHARE * scan.pos / #scan.ids
    if scan.pos < #scan.ids then return false end
    scan.lastId = scan.ids[#scan.ids]
    return true
end

-- Probes the next id. Returns true once probing should stop.
local function probeStep()
    scan.misses = consider(scan.nextId) and 0 or scan.misses + 1
    scan.nextId = scan.nextId + 1
    progress = SCAN_SHARE * math.min(1, scan.nextId / scan.expectedLast)
    if scan.misses < MAX_MISSES and scan.nextId < MAX_ID then return false end
    scan.lastId = scan.nextId - 1
    Store.Set(KEY_LAST_PROBED, scan.lastId)   -- the estimate for next time
    return true
end

local function finishScan(keptItems)
    items = keptItems
    phase, progress = "done", 1
    Log.Info("Item scan complete: {} items (last id {}), hidden: {}",
        #items, scan.lastId, Variants.Summary())
end

-- One step of the whole job: scan one id, or, once the scan loop is over,
-- one step of the variant filter's last pass. Returns true when all is done.
local function scanStep()
    if phase == "scanning" then
        local loopOver = (scan.ids and scanListedStep or probeStep)()
        if loopOver then
            phase, progress = "filtering", SCAN_SHARE
            scan.filter = Variants.NewFinalizer(items, byName)
        end
        return false
    end
    local finished, keptItems = scan.filter:Step()
    progress = SCAN_SHARE + (1 - SCAN_SHARE) * scan.filter:Progress()
    if finished then finishScan(keptItems) end
    return finished
end

-- Starts the background scan.
function Catalog.Start()
    scan.ids = loadIdList()
    if scan.ids then
        Log.Info("Loading {} item ids from objlist.lua", #scan.ids)
    else
        Log.Info("objlist.lua is empty - scanning item ids instead "
            .. "(run 'pan Obj' and paste into objlist.lua for an exact list)")
        scan.expectedLast = Store.GetNumber(KEY_LAST_PROBED) or GUESS_LAST_PROBED
    end
    Tasks.Start("item scan", scanStep)
end

return Catalog
