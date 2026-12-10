-- The item page: name, examine text and prices, then where the item comes
-- from (crafting recipes, shops, drops) and what it's used in.
--
-- The examine text takes as many lines as it needs (each wiki examine line
-- word-wrapped to the page width, up to MAX_EXAMINE_LINES); the header grows
-- with it and pushes the columns down.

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
local Properties = require("rnei/properties")

local ItemPage = {}

local LOW_ALCH, HIGH_ALCH = 0.4, 0.6   -- usual share of the item's value (see alchValue)
local MAX_EXAMINE_LINES = 8

local page          -- TwoColumn page (no text lines of its own: see examineTexts)
local examineTexts  -- MAX_EXAMINE_LINES text components, the unused ones empty
local priceCells    -- { ge, lowAlch, highAlch } on the row under the examine text
local properties    -- the property icon row (properties.lua), right of the title
local examine = ""  -- the shown item's examine text, lines split by "\n"
local size          -- { w, h } of the last layout, to lay out again on open

-- The API has no examine text: it comes from the wiki (items.lua).
local function examineText(item)
    return ItemDB.Examine(item.id) or "(no examine text known)"
end

-- The examine text's lines, each wrapped to maxChars, at most
-- MAX_EXAMINE_LINES (the last one ends in ".." if some didn't fit).
local function examineLines(text, maxChars)
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        for _, wrapped in ipairs(Text.Wrap(line, maxChars)) do out[#out + 1] = wrapped end
    end
    if #out > MAX_EXAMINE_LINES then
        local last = out[MAX_EXAMINE_LINES]
        for i = #out, MAX_EXAMINE_LINES, -1 do out[i] = nil end
        out[MAX_EXAMINE_LINES] = Text.Fit(last .. " ..", maxChars)
    end
    return out
end

-- GE price from the wiki (prices.lua); the API only says if the item is on the GE.
local function gePrice(item, onGE)
    if onGE == false then return "not tradeable" end
    local price = ItemDB.Price(item.name)
    return price and Text.FormatGp(price) or "-"
end

-- The wiki's alch value (field "ha" / "la" of items.lua) when it has one:
-- some items don't follow the usual rule (runes: value 17, high alch 3).
-- Otherwise the rule: share of the value, rounded down, at least 1 gp
-- (Wine of Zamorak, value 1, alchs for 1).
local function alchValue(item, cost, share, field)
    local info = ItemDB.Info(item.id)
    if info and type(info[field]) == "number" then return info[field] end
    if type(cost) ~= "number" or cost <= 0 then return nil end
    return math.max(1, math.floor(cost * share))
end

local function showPrices(item, obj)
    local cost, onGE
    if obj then
        pcall(function() cost = obj.cost end)
        pcall(function() onGE = obj.isStockmarket end)
    end
    local low = alchValue(item, cost, LOW_ALCH, "la")
    local high = alchValue(item, cost, HIGH_ALCH, "ha")
    priceCells[1].content = Text.Label("GE", gePrice(item, onGE))
    priceCells[2].content = Text.Label("Low alch", low and Text.FormatGp(low) or "-")
    priceCells[3].content = Text.Label("High alch", high and Text.FormatGp(high) or "-")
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

    page.title.content = item.name
        .. (Settings.DEBUG and (" " .. Text.Colour(Text.YELLOW, "[" .. item.id .. "]")) or "")   -- id only when debugging
    examine = examineText(item)
    if size then ItemPage.Layout(size.w, size.h) end   -- the header height follows the examine text
    Widgets.SetItemIcon(page.icon, item.id)
    showPrices(item, obj)
    properties:Show(item, obj)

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
    page = TwoColumn.New(parent, "Sources", "Uses", 0, 2)   -- examine + prices rows; Layout sets the count
    examineTexts = {}
    for i = 1, MAX_EXAMINE_LINES do examineTexts[i] = Widgets.NewText(page.view) end
    priceCells = { Widgets.NewText(page.view), Widgets.NewText(page.view), Widgets.NewText(page.view) }
    properties = Properties.New(page.view, parent)   -- parent (window.content) hosts the tooltips
    if Settings.DEBUG then addDebugButton() end
    Nav.Register("item", { view = page.view, Open = open })
end

function ItemPage.Layout(w, h)
    size = { w = w, h = h }
    page:Layout(w, h)   -- first pass: the text width, for wrapping
    -- a small margin: CHAR_W is an average and the client must not clip
    local maxChars = math.max(10, math.floor(page.geometry.textW / Layout.CHAR_W) - 2)
    local lines = examineLines(examine, maxChars)
    page:SetHeaderRows(#lines + 1)
    page:Layout(w, h)   -- second pass: header height for that many lines
    local g = page.geometry

    for i, text in ipairs(examineTexts) do
        text.content = lines[i] or ""
        Widgets.Place(text, g.textX, page:RowY(i), g.textW, Layout.LINE_H)
    end
    local cellW = math.floor(g.textW / #priceCells)
    local y = page:RowY(#lines + 1)
    for i, cell in ipairs(priceCells) do
        Widgets.Place(cell, g.textX + (i - 1) * cellW, y, cellW, Layout.LINE_H)
    end
    -- the icons sit at the right end of the title line; the title gets the rest
    local iconsX = g.textX + g.textW - Properties.WIDTH
    Widgets.Place(page.title, g.textX, g.top, iconsX - g.textX - 8, Layout.LINE_H)
    properties:Place(iconsX, g.top - math.floor((Properties.HEIGHT - Layout.LINE_H) / 2))
end

return ItemPage
