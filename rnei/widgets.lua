-- Helpers for creating and placing native UI components.
-- Everything is created through Owned.NewComponent (see owned.lua).

local Settings = require("rnei/settings")
local Log = require("rnei/log")
local Store = require("rnei/store")
local Owned = require("rnei/owned")
local Fonts = require("rnei/fonts")

local Widgets = {}

-- Stops clicks on the component from also reaching the game world behind it.
-- `clickthrough`'s default and whether children inherit it are undocumented,
-- so it is set on every component.
function Widgets.Block(component)
    pcall(function() component.clickthrough = false end)
    return component
end

-- component:Subscribe with errors logged (switch: FEATURES.uiHooks).
function Widgets.Hook(component, hookId, handler)
    if not Settings.FEATURES.uiHooks then return end
    component:Subscribe(hookId, Log.Guard("ui hook", handler))
end

local function new(constructor, parent)
    return Widgets.Block(Owned.NewComponent(constructor, parent))
end

function Widgets.NewLayer(parent)
    return new(ui.Layer, parent)
end

-- A layer covering its whole parent.
function Widgets.NewFullLayer(parent)
    local layer = new(ui.Layer, parent)
    layer:SetPos(0, 0)
    layer:SetSize(0, 0, 1.0, 1.0)
    return layer
end

function Widgets.NewText(parent, content, font)
    local text = new(ui.Text, parent)
    text.font = font or Fonts.REGULAR
    text.content = content or ""
    return text
end

function Widgets.NewRect(parent, colour)
    local rect = new(ui.Rectangle, parent)
    rect.colour = colour
    rect.fill = true
    return rect
end

function Widgets.NewSprite(parent)
    return new(ui.Sprite, parent)
end

-- A sprite for item icons, without the quantity number.
function Widgets.NewItemSprite(parent)
    local sprite = new(ui.Sprite, parent)
    pcall(function() sprite.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.NEVER end)
    return sprite
end

function Widgets.Place(component, x, y, w, h)
    component:SetPos(x, y)
    component:SetSize(w, h)
end

---------------------------------------------------------------------------
-- Item icons
-- SetAssociatedObject(objectID, quantity?) is called with the id only:
-- passing a quantity was rejected ("no matching function call"). The first
-- call is crash-guarded (see Store.CrashedLastTime).
---------------------------------------------------------------------------
local ICON_GUARD = "RNEI_guard_icon"
local iconState = "untested"   -- untested | ok | off

local function testItemIcons(sprite, objId)
    if Store.CrashedLastTime(ICON_GUARD) then
        Log.Info("Setting item icons crashed the game last time - disabled. "
            .. "Run this in Lua to retry: PersistentDB:Delete('{}')", ICON_GUARD)
        return "off"
    end
    Store.Set(ICON_GUARD, "pending")
    local ok, err = pcall(function() sprite:SetAssociatedObject(objId) end)
    Store.Set(ICON_GUARD, ok and "ok" or "error")
    if not ok then Log.Info("Could not set item icons: {}", tostring(err)) end
    return ok and "ok" or "off"
end

function Widgets.SetItemIcon(sprite, objId)
    if iconState == "off" or not Settings.FEATURES.icons then return end
    if iconState == "untested" then
        iconState = testItemIcons(sprite, objId)
        return
    end
    pcall(function() sprite:SetAssociatedObject(objId) end)
end

---------------------------------------------------------------------------
-- Centred text
-- ui.Text has an `alignHorizontal` property, but the docs don't say which
-- enum it takes. The first value the client accepts is remembered.
---------------------------------------------------------------------------
local LIKELY_ALIGN_ENUMS = {
    "TextAlignHorizontal", "HorizontalAlignment", "AlignHorizontal",
    "TextHorizontalAlignment", "HorizontalAlign", "AlignMode",
}
local CENTRE_NAMES = { "CENTRE", "CENTER", "MIDDLE" }

local centreValue = nil   -- nil = not found yet, false = nothing worked

-- The likely enum names first, then any other ui.*Align* enum.
local function alignEnumNames()
    local names, seen = {}, {}
    for _, name in ipairs(LIKELY_ALIGN_ENUMS) do
        names[#names + 1], seen[name] = name, true
    end
    local found = {}
    pcall(function()
        for key in pairs(ui) do
            local name = tostring(key)
            if name:find("Align") and not seen[name] then found[#found + 1] = name end
        end
    end)
    table.sort(found)
    for _, name in ipairs(found) do names[#names + 1] = name end
    return names
end

local function findCentreValue(text)
    for _, enumName in ipairs(alignEnumNames()) do
        for _, member in ipairs(CENTRE_NAMES) do
            local ok, value = pcall(function() return ui[enumName][member] end)
            if ok and value ~= nil and pcall(function() text.alignHorizontal = value end) then
                Log.Debug("text centring: alignHorizontal = ui.{}.{}", enumName, member)
                return value
            end
        end
    end
    Log.Debug("text centring: no value accepted for alignHorizontal")
    return false
end

function Widgets.CentreText(text)
    if centreValue == nil then
        centreValue = findCentreValue(text)   -- also centres `text`
    elseif centreValue then
        pcall(function() text.alignHorizontal = centreValue end)
    end
end

return Widgets
