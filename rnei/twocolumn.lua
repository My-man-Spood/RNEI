-- The frame shared by the item and recipe pages:
--
--   [<]
--   [icon]  Title
--           header lines           (page-specific, page.lines)
--   ---------------------------------------------
--   Left title             |  Right title
--   ----------             |  ----------
--   row list               |  row list
--   credit line
--
-- TwoColumn.New creates the components; page:Layout(w, h) positions them for
-- a content size, so the same code serves the first layout and resizes.

local Widgets = require("rnei/widgets")
local RowList = require("rnei/rowlist")
local Layout = require("rnei/layout")
local Fonts = require("rnei/fonts")
local Text = require("rnei/text")
local Nav = require("rnei/nav")

local TwoColumn = {}
TwoColumn.__index = TwoColumn

local PAD, LINE_H = Layout.PAD, Layout.LINE_H
local ICON_W, ICON_H = 72, 64
local COLUMN_GAP     = 12
local CREDIT = "Recipe data: RuneScape Wiki (CC BY-NC-SA 3.0)"

local ICON_BG      = Vector4.new(0, 0, 0, 0.35)
local DIVIDER      = Vector4.new(1, 1, 1, 0.25)
local COLUMN_LINE  = Vector4.new(1, 1, 1, 0.15)

-- Positions and sizes for a content area of w x h, with headerRows rows
-- under the title (text lines plus any page-specific rows).
local function geometry(w, h, headerRows)
    local g = {}
    g.innerW    = w - 2 * PAD
    g.top       = Layout.BODY_TOP
    g.textX     = PAD + ICON_W + 12
    g.textW     = w - g.textX - PAD
    g.dividerY  = g.top + math.max(ICON_H, (headerRows + 1) * LINE_H) + 12
    g.colTop    = g.dividerY + 10
    g.colBottom = h - PAD - 24          -- room below for the credit line
    g.colW      = math.floor((g.innerW - COLUMN_GAP) / 2)
    g.rightX    = PAD + g.colW + COLUMN_GAP
    g.listTop   = g.colTop + 30
    g.listH     = g.colBottom - g.listTop
    -- characters that fit on one row next to an icon
    g.lineChars = math.max(10, math.floor((g.colW - RowList.ICON - 10) / Layout.CHAR_W))
    return g
end

-- headerLines: how many text lines under the title (page.lines[i]).
-- extraRows: rows the page places itself below those lines (see RowY).
function TwoColumn.New(parent, leftTitle, rightTitle, headerLines, extraRows)
    local page = setmetatable({}, TwoColumn)
    page.headerRows = headerLines + (extraRows or 0)
    page.view = Widgets.NewFullLayer(parent)
    page.view.hidden = true
    -- PrettyUI's native back arrow; it never moves
    prettyui.SpriteButton.new(page.view, "BACK", function() Nav.Back() end,
        { x = PAD, y = Layout.TOOLBAR_Y + 2, size = 24 })

    page.iconBox = Widgets.NewRect(page.view, ICON_BG)
    page.icon = Widgets.NewItemSprite(page.view)
    page.title = Widgets.NewText(page.view, "", Fonts.BOLD)
    page.lines = {}
    for i = 1, headerLines do page.lines[i] = Widgets.NewText(page.view) end
    page.divider = Widgets.NewRect(page.view, DIVIDER)

    page.leftTitle = Widgets.NewText(page.view, leftTitle, Fonts.BOLD)
    page.rightTitle = Widgets.NewText(page.view, rightTitle, Fonts.BOLD)
    page.leftLine = Widgets.NewRect(page.view, COLUMN_LINE)
    page.rightLine = Widgets.NewRect(page.view, COLUMN_LINE)
    page.columnDivider = Widgets.NewRect(page.view, DIVIDER)
    page.left = RowList.New(page.view, Nav.Open)
    page.right = RowList.New(page.view, Nav.Open)
    page.credit = Widgets.NewText(page.view, Text.Colour(Text.GREY, CREDIT))
    return page
end

function TwoColumn:Layout(w, h)
    local g = geometry(w, h, self.headerRows)
    self.geometry = g

    Widgets.Place(self.iconBox, PAD, g.top, ICON_W, ICON_H)
    Widgets.Place(self.icon, PAD + 4, g.top + 4, ICON_W - 8, ICON_H - 8)
    Widgets.Place(self.title, g.textX, g.top, g.textW, LINE_H)
    for i, line in ipairs(self.lines) do
        Widgets.Place(line, g.textX, g.top + i * LINE_H, g.textW, LINE_H)
    end
    Widgets.Place(self.divider, PAD, g.dividerY, g.innerW, 2)

    Widgets.Place(self.leftTitle, PAD, g.colTop, g.colW, LINE_H)
    Widgets.Place(self.rightTitle, g.rightX, g.colTop, g.colW, LINE_H)
    Widgets.Place(self.leftLine, PAD, g.colTop + 24, g.colW, 1)
    Widgets.Place(self.rightLine, g.rightX, g.colTop + 24, g.colW, 1)
    Widgets.Place(self.columnDivider, PAD + g.colW + math.floor(COLUMN_GAP / 2) - 1, g.colTop,
        2, g.colBottom - g.colTop)
    self.left:Place(PAD, g.listTop, g.colW, g.listH)
    self.right:Place(g.rightX, g.listTop, g.colW, g.listH)
    Widgets.Place(self.credit, PAD, g.colBottom + 2, g.innerW, LINE_H)
end

-- Changes how many header rows there are under the title (call Layout after).
function TwoColumn:SetHeaderRows(rows)
    self.headerRows = rows
end

-- Top of header row i (1 = the first line under the title), after Layout.
function TwoColumn:RowY(i)
    return self.geometry.top + i * LINE_H
end

return TwoColumn
