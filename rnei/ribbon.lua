-- RNEI's panel in the game's plugins window (plugin.json "hasRibbonIcon").
-- Clicking RNEI's ribbon button fires Event.ContentLayerReady with an empty
-- layer (cleared before every call) for us to fill.

local Owned = require("rnei/owned")
local Window = require("rnei/window")
local Nav = require("rnei/nav")
local FloatButton = require("rnei/floatbutton")

local Ribbon = {}

local LABEL_H = 40   -- checkbox row height: room for two lines of label

local panel = nil    -- the PrettyUI SimpleView in the layer

-- PrettyUI 1.3.3 fixes checkbox labels to one 22 px line (maxLines is a
-- 1.4.0 option), so let this label wrap onto two lines by hand.
local function letLabelWrap(checkbox, width)
    pcall(function()
        local item = checkbox.items[1]
        checkbox.root:SetSize(width, LABEL_H)
        item.row:SetSize(0, LABEL_H, 1.0)
        item.label.maxLines = 2
        item.label:SetSize(-22, LABEL_H, 1.0)
        item.box:SetPos(0, math.floor((LABEL_H - 14) / 2))
    end)
end

function Ribbon.OnContentLayerReady(event)
    local layer = event and event.component
    if layer == nil then return end

    if panel then pcall(function() panel:Destroy() end) end
    panel = Owned.Track(prettyui.SimpleView.new(layer, {
        categoryID = "auto", x = 8, y = 8, width = -16, height = -16,
        widthAnchor = 1, heightAnchor = 1, scrollable = false,
    }), "ribbon view")

    panel:AddTitle("RNEI - item search")
    panel:AddFancyButton("Open RNEI", function()
        Nav.Home()
        Window.Show()
    end, { variant = "positive" })
    local checkbox = panel:AddCheckboxButton({
        { text = "Show floating RNEI button", value = "float", selected = FloatButton.IsEnabled() },
    }, {
        width = panel.contentWidth,   -- the panel's width, not the text's
        onChange = function(_, _, _, selected) FloatButton.SetEnabled(selected == true) end,
    })
    letLabelWrap(checkbox, panel.contentWidth)
end

return Ribbon
