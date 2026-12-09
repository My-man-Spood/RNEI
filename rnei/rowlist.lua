-- A scrollable list of rows (icon + text) for the item and recipe pages.
--
-- Like the item grid, it is virtual: a fixed pool of row components shows a
-- window onto the list of entries, and the mouse wheel moves that window one
-- row at a time. Text doesn't wrap, so callers shorten it to fit.
--
-- Entry fields (all optional except text):
--   text     the row's text (colour markup allowed)
--   icon     { item = objId } or { sprite = sprite id or plugin resource }
--   noIcon   true: no room is kept for an icon, the text starts at the left
--   label    a label in front of the icon ("Tools:"); or
--   indent   true: line the row up under a labelled one
--   link     { page =, arg = }: clicking the row calls onClick(link);
--            rows with a link get a background box

local Widgets = require("rnei/widgets")
local Text = require("rnei/text")

local RowList = {}
RowList.__index = RowList

RowList.ROW_H = 30
RowList.ICON  = 26

local ROW_H, ICON = RowList.ROW_H, RowList.ICON
local MAX_ROWS    = 24   -- row pool size (tallest window)
local LABEL_W     = 72
local TEXT_H      = 22
local ROW_BG      = Vector4.new(0, 0, 0, 0.25)

local function newRow(list, index, onWheel, onClick)
    local row = {}
    row.layer = Widgets.NewLayer(list.layer)
    row.layer:SetPos(0, (index - 1) * ROW_H)
    row.bg = Widgets.NewRect(row.layer, ROW_BG)
    row.bg:SetPos(0, 0)
    row.item = Widgets.NewItemSprite(row.layer)
    row.item:SetSize(ICON, ICON)
    row.sprite = Widgets.NewSprite(row.layer)
    row.sprite:SetSize(ICON, ICON)
    row.label = Widgets.NewText(row.layer)
    Widgets.Place(row.label, 4, 4, LABEL_W - 4, TEXT_H)
    row.text = Widgets.NewText(row.layer)

    local function onRowClick()
        if row.entry and row.entry.link and onClick then onClick(row.entry.link) end
    end
    for _, component in ipairs({ row.layer, row.bg, row.item, row.sprite, row.text, row.label }) do
        Widgets.Hook(component, ui.Hook.ONSCROLLWHEEL, onWheel)
        Widgets.Hook(component, ui.Hook.ONCLICK, onRowClick)
    end
    return row
end

-- onClick(link) is called when a row with a link is clicked.
function RowList.New(parent, onClick)
    local list = setmetatable({ entries = {}, offset = 0, visible = 0, width = 0, rows = {} }, RowList)
    list.layer = Widgets.NewLayer(parent)
    local function onWheel(_, delta) list:Scroll(delta) end
    Widgets.Hook(list.layer, ui.Hook.ONSCROLLWHEEL, onWheel)
    for i = 1, MAX_ROWS do
        list.rows[i] = newRow(list, i, onWheel, onClick)
    end
    return list
end

local function showIcon(row, icon)
    local hasItem = icon ~= nil and icon.item ~= nil
    local hasSprite = icon ~= nil and icon.sprite ~= nil
    row.item.hidden = not hasItem
    row.sprite.hidden = not hasSprite
    if hasItem then
        Widgets.SetItemIcon(row.item, icon.item)
    elseif hasSprite then
        -- `sprite` takes a sprite id or a plugin resource; neither is documented
        pcall(function() row.sprite.sprite = icon.sprite end)
    end
end

local function renderRow(list, row, entry)
    row.entry = entry
    row.layer.hidden = entry == nil
    if entry == nil then return end

    row.bg.hidden = entry.link == nil
    showIcon(row, entry.icon)

    local iconX = 2
    row.label.hidden = not (entry.label or entry.indent)
    if entry.label or entry.indent then
        iconX = LABEL_W
        row.label.content = entry.label and Text.Colour(Text.ORANGE, entry.label .. ":") or ""
    end
    row.item:SetPos(iconX, 1)
    row.sprite:SetPos(iconX, 1)

    local textX = entry.noIcon and (iconX + 2) or (iconX + ICON + 6)
    Widgets.Place(row.text, textX, 4, math.max(10, list.width - textX - 2), TEXT_H)
    row.text.content = entry.text or ""
end

function RowList:Render()
    for i, row in ipairs(self.rows) do
        local entry = (i <= self.visible) and self.entries[self.offset + i] or nil
        renderRow(self, row, entry)
    end
end

function RowList:Set(entries)
    self.entries = entries
    self.offset = 0
    self:Render()
end

function RowList:Scroll(delta)
    if delta == nil or delta == 0 then return end
    local maxOffset = math.max(0, #self.entries - self.visible)
    local step = delta > 0 and 1 or -1
    self.offset = math.max(0, math.min(maxOffset, self.offset + step))
    self:Render()
end

function RowList:Place(x, y, w, h)
    Widgets.Place(self.layer, x, y, w, h)
    self.width = w
    self.visible = math.min(MAX_ROWS, math.floor(h / ROW_H))
    for _, row in ipairs(self.rows) do
        row.layer:SetSize(w, ROW_H - 2)
        row.bg:SetSize(w, ROW_H - 2)
    end
    self.offset = math.max(0, math.min(self.offset, #self.entries - self.visible))
    self:Render()
end

return RowList
