-- Right-click "Search on RNEI" on items.
--
-- MiniMenu:Add(label, action, ...) is only allowed inside
-- Event.MiniMenuReady, which fires every logic tick while the menu is
-- closed. One entry is added per distinct item name in the menu: backpack /
-- bank items expose entry.componentData.objConfig, ground items
-- entry.objData.config.
--
-- Choosing it opens that exact item's page, with the list searched for its
-- name underneath: Back from the item page shows those search results.

local Log = require("rnei/log")
local Safe = require("rnei/safe")
local Window = require("rnei/window")
local Nav = require("rnei/nav")
local Catalog = require("rnei/catalog")
local ListPage = require("rnei/listpage")

local MiniMenu = {}

local LABEL = "Search on RNEI"

-- ObjType has no documented id field; these are tried in order, and a field
-- only counts once config.Obj.FromID(value) gives back the same name. After
-- that, the field is just read (this runs every logic tick).
local ID_FIELDS = { "id", "objID", "objId", "ID", "configID" }
local idField = nil   -- the field that held the id, once one did

local function isIdOf(value, name)
    if type(value) ~= "number" then return false end
    local ok, found = pcall(config.Obj.FromID, value)
    return ok and found ~= nil and Safe.Read(found, "name") == name
end

local function exactId(obj, name)
    if idField then
        local value = Safe.Read(obj, idField)
        return type(value) == "number" and value or nil
    end
    for _, field in ipairs(ID_FIELDS) do
        local value = Safe.Read(obj, field)
        if isIdOf(value, name) then
            idField = field
            Log.Info("right-click: item ids are read from obj.{}", field)
            return value
        end
    end
    return nil
end

-- The page to open: the right-clicked item itself if its id can be read,
-- else the item listed under its name, else nil (only the search is shown).
local function itemToOpen(objId, name)
    if objId then return { id = objId, name = name, lname = name:lower() } end
    return Catalog.ByName(name)
end

local function openFromMenu(name, objId)
    if not Window.IsBuilt() then return end
    Window.Show()
    Nav.Home()                -- the list, with an empty history...
    ListPage.Search(name)     -- ...searched for the name: what Back returns to
    local item = itemToOpen(objId, name)
    if item then Nav.Open({ page = "item", arg = item }) end
end

local function itemOf(entry)
    local obj
    pcall(function()
        if entry.componentData ~= nil and entry.componentData.objConfig ~= nil then
            obj = entry.componentData.objConfig
        elseif entry.objData ~= nil and entry.objData.config ~= nil then
            obj = entry.objData.config
        end
    end)
    return obj
end

local function itemName(obj)
    local ok, name = pcall(function() return obj.name end)
    if ok and type(name) == "string" and name ~= "" then return name end
    return nil
end

function MiniMenu.OnMiniMenuReady(event)
    local menu = event and event.miniMenu
    if menu == nil then return end
    local added = {}
    for i = 1, menu.entryCount do
        local entry = menu.entries[i]
        local okVerb, verb = pcall(function() return entry.verbText end)
        if okVerb and verb == LABEL then return end   -- already added this time
        local obj = itemOf(entry)
        local name = obj and itemName(obj)
        if name and not added[name] then
            added[name] = true
            menu:Add(LABEL, openFromMenu, name, exactId(obj, name))
        end
    end
end

return MiniMenu
