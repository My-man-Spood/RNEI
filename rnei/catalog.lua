-- The item catalogue: every listed item, found by a background scan.
--
-- The API has no "list all items" call. If objlist.lua holds the output of
-- the `pan Obj` console command, those ids are looked up; otherwise ids are
-- probed in increasing order until a long run of missing ones. Either way
-- one batch is done per logic tick (Catalog.Step), so the game never freezes.

local Log = require("rnei/log")
local Text = require("rnei/text")
local Variants = require("rnei/variants")

local Catalog = {}

local IDS_PER_TICK = 1500     -- 50 logic ticks per second
local MAX_MISSES   = 5000     -- probing stops after this many missing ids in a row
local MAX_ID       = 250000   -- hard safety cap for probing

local items = {}    -- { {id=, name=, lname=}, ... } in id order
local byName = {}   -- lowercased name -> the item that name opens

local scan = {
    ids = nil,     -- ids from objlist.lua, or nil to probe
    pos = 1,       -- next index into scan.ids
    nextId = 0,    -- next id to probe
    misses = 0,    -- missing ids in a row while probing
    done = false,
}

function Catalog.Items() return items end
function Catalog.Count() return #items end
function Catalog.IsDone() return scan.done end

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
    local okName, name = pcall(function() return obj.name end)
    if not okName or type(name) ~= "string" or name == "" or name == "null" then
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

local function scanListedIds()
    local last = math.min(scan.pos + IDS_PER_TICK - 1, #scan.ids)
    for i = scan.pos, last do consider(scan.ids[i]) end
    scan.pos = last + 1
    scan.nextId = (scan.ids[last] or 0) + 1
    scan.done = scan.pos > #scan.ids
end

local function probeIds()
    local stop = scan.nextId + IDS_PER_TICK
    while scan.nextId < stop do
        local found = consider(scan.nextId)
        scan.nextId = scan.nextId + 1
        scan.misses = found and 0 or scan.misses + 1
        if scan.misses >= MAX_MISSES or scan.nextId > MAX_ID then
            scan.done = true
            return
        end
    end
end

local function finish()
    items = Variants.Finalize(items, byName)
    Log.Info("Item scan complete: {} items (last id {}), hidden: {}",
        #items, scan.nextId - 1, Variants.Summary())
end

function Catalog.Start()
    scan.ids = loadIdList()
    if scan.ids then
        Log.Info("Loading {} item ids from objlist.lua", #scan.ids)
    else
        Log.Info("objlist.lua is empty - scanning item ids instead "
            .. "(run 'pan Obj' and paste into objlist.lua for an exact list)")
    end
end

-- Scans one batch. Returns the index in Catalog.Items() of the first item
-- added, or nil if the scan was already done. When this batch finishes the
-- scan, the list is rebuilt without variants (see Variants.Finalize).
function Catalog.Step()
    if scan.done then return nil end
    local firstNew = #items + 1
    if scan.ids then scanListedIds() else probeIds() end
    if scan.done then finish() end
    return firstNew
end

return Catalog
