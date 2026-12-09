-- The item page: name, examine text and prices, then where the item comes
-- from (crafting recipes, shops, drops) and what it's used in.

local Settings = require("rnei/settings")
local Log = require("rnei/log")
local Widgets = require("rnei/widgets")
local Layout = require("rnei/layout")
local Text = require("rnei/text")
local TwoColumn = require("rnei/twocolumn")
local Rows = require("rnei/rows")
local Nav = require("rnei/nav")
local RecipeDB = require("rnei/recipedb")
local SourceDB = require("rnei/sourcedb")
local ItemDB = require("rnei/itemdb")

local ItemPage = {}

local LOW_ALCH, HIGH_ALCH = 0.4, 0.6   -- share of the item's value

local page          -- TwoColumn page; page.lines[1] is the examine text
local priceCells    -- { ge, lowAlch, highAlch } on the second header line

-- The API has no examine text: it comes from the wiki (items.lua).
local function examineText(item)
    return ItemDB.Examine(item.id) or "(no examine text known)"
end

-- GE price from the wiki (prices.lua); the API only says if the item is on the GE.
local function gePrice(item, onGE)
    if onGE == false then return "not tradeable" end
    local price = ItemDB.Price(item.name)
    return price and Text.FormatGp(price) or "-"
end

local function showPrices(item, obj)
    local cost, onGE
    if obj then
        pcall(function() cost = obj.cost end)
        pcall(function() onGE = obj.isStockmarket end)
    end
    local hasValue = type(cost) == "number" and cost > 0
    priceCells[1].content = Text.Label("GE", gePrice(item, onGE))
    priceCells[2].content = Text.Label("Low alch", hasValue and Text.FormatGp(cost * LOW_ALCH) or "-")
    priceCells[3].content = Text.Label("High alch", hasValue and Text.FormatGp(cost * HIGH_ALCH) or "-")
end

local function sourceRows(item, crafting, shops, drops, lineChars)
    local rows = {}
    local function section(title, sectionRows)
        if #sectionRows == 0 then return end
        rows[#rows + 1] = Rows.Header(formatStr("{} ({})", title, #sectionRows))
        for _, row in ipairs(sectionRows) do rows[#rows + 1] = row end
    end
    section("Crafting", Rows.Recipes(crafting, lineChars, item.name))
    section("Shops", Rows.Shops(shops, lineChars))
    section("Drops", Rows.Drops(drops, lineChars))
    if #rows > 0 then return rows end
    if RecipeDB.Error() or SourceDB.Error() then return Rows.Message("Data failed to load (see console)") end
    return Rows.Message("No known source")
end

local function useRows(uses, lineChars)
    if RecipeDB.Error() then return Rows.Message("Recipe data failed to load") end
    if #uses == 0 then return Rows.Message("Not used in any recipe") end
    return Rows.Recipes(uses, lineChars)
end

local function open(item)
    local okObj, obj = pcall(config.Obj.FromID, item.id)
    if not okObj then obj = nil end
    local lineChars = page.geometry.lineChars

    page.title.content = item.name .. " " .. Text.Colour(Text.YELLOW, "[" .. item.id .. "]")
    page.lines[1].content = examineText(item)
    Widgets.SetItemIcon(page.icon, item.id)
    showPrices(item, obj)

    -- the data files are loaded on the first item page opened
    local crafting, uses = RecipeDB.Sources(item.name), RecipeDB.Uses(item.name)
    local shops, drops = SourceDB.Shops(item.name), SourceDB.Drops(item.name)
    page.leftTitle.content = formatStr("Sources ({})", #crafting + #shops + #drops)
    page.rightTitle.content = formatStr("Uses ({})", #uses)
    page.left:Set(sourceRows(item, crafting, shops, drops, lineChars))
    page.right:Set(useRows(uses, lineChars))
end

-- Prints the item's properties and the copies the variant filter hid.
local function addDebugButton()
    prettyui.SimpleButton.new(page.view, "Debug", function()
        local Diagnostics = require("rnei/diagnostics")
        local current = Nav.Current()
        if current and current.page == "item" then Log.Try("debug item", Diagnostics.Item, current.arg) end
        Log.Try("icon diagnostics", Diagnostics.Icons)
    end, { x = Layout.PAD + 34, y = Layout.TOOLBAR_Y, height = 28 })
end

function ItemPage.Build(parent)
    page = TwoColumn.New(parent, "Sources", "Uses", 1)
    priceCells = { Widgets.NewText(page.view), Widgets.NewText(page.view), Widgets.NewText(page.view) }
    if Settings.DEBUG then addDebugButton() end
    Nav.Register("item", { view = page.view, Open = open })
end

function ItemPage.Layout(w, h)
    page:Layout(w, h)
    local g = page.geometry
    local cellW = math.floor(g.textW / #priceCells)
    local y = g.top + 2 * Layout.LINE_H
    for i, cell in ipairs(priceCells) do
        Widgets.Place(cell, g.textX + (i - 1) * cellW, y, cellW, Layout.LINE_H)
    end
end

return ItemPage
