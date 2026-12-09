-- Right-click "Search on RNEI" on items.
--
-- MiniMenu:Add(label, action, ...) is only allowed inside
-- Event.MiniMenuReady, which fires every logic tick while the menu is
-- closed. One entry is added per distinct item name in the menu: backpack /
-- bank items expose entry.componentData.objConfig, ground items
-- entry.objData.config.

local Window = require("rnei/window")
local Nav = require("rnei/nav")
local ListPage = require("rnei/listpage")

local MiniMenu = {}

local LABEL = "Search on RNEI"

local function searchFor(name)
    if not Window.IsBuilt() then return end
    Window.Show()
    Nav.Home()
    ListPage.Search(name)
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
            menu:Add(LABEL, searchFor, name)
        end
    end
end

return MiniMenu
