-- The search page: a search bar over a grid of item tiles (icon + name).
--
-- The grid is virtual: a fixed pool of tiles is created once, and paging
-- only changes which items they show. This avoids component-count limits
-- and the undocumented scroll containers. The grid moves a whole page at a
-- time (mouse wheel, pager arrows or dots).

local Log = require("rnei/log")
local Widgets = require("rnei/widgets")
local Layout = require("rnei/layout")
local Fonts = require("rnei/fonts")
local Text = require("rnei/text")
local Pager = require("rnei/pager")
local Catalog = require("rnei/catalog")
local Nav = require("rnei/nav")
local SearchFilters = require("rnei/searchfilters")
local SettingsPage = require("rnei/settingspage")
local Prefs = require("rnei/prefs")

local ListPage = {}

local PAD = Layout.PAD
local TILE_W, TILE_H = 88, 108     -- minimum tile size; tall enough for 3 lines of name
local GAP            = 6
local ICON_W, ICON_H = 36, 32
local MAX_COLS, MAX_ROWS = 10, 8   -- tile pool size (largest grid)
local DEFAULT_COLS, DEFAULT_ROWS = 5, 4
local SEARCH_H = 30
local CLEAR_W  = 60
local GEAR     = 24                -- settings button, right of Clear
local TOOLBAR_GAP = 4
local PAGER_W  = 20
local STATUS_H = 32                -- room under the grid for the status line
local TILE_BG  = Vector4.new(0, 0, 0, 0.35)

-- The client wraps names at spaces and adds its own "..." when the last
-- line is full, which hid endings like "(g)" with 2 lines. 3 lines fit
-- nearly every name; Text.FitMiddle (which keeps "(...)" endings) only
-- shortens very long names. Falls back to 1 line if maxLines is refused.
local nameLines = 3

local view, search, hint, status, pager
local tiles = {}
local cols, rows, tileW = DEFAULT_COLS, DEFAULT_ROWS, TILE_W

local query = ""      -- lowercased, trimmed search text
local results = {}    -- items matching the query: exact matches first, then catalogue order
local page = 0        -- current grid page, 0-based

local function gridWidth(columns) return columns * TILE_W + (columns - 1) * GAP end
local function gridHeight(rowCount) return rowCount * TILE_H + (rowCount - 1) * GAP end

-- Content size that fits the default grid, for a first start.
function ListPage.DefaultSize()
    return 2 * PAD + gridWidth(DEFAULT_COLS), Layout.BODY_TOP + gridHeight(DEFAULT_ROWS) + STATUS_H
end

local function pageSize() return cols * rows end
local function pageCount() return math.max(1, math.ceil(#results / pageSize())) end
local function clampPage(p) return math.max(0, math.min(p, pageCount() - 1)) end

local function matches(item)
    if query == "" then return false end   -- empty search: the hint is shown instead
    local found = item.lname:find(query, 1, true) or tostring(item.id) == query   -- a number also matches the id
    if not found then return false end
    -- an exact name (or id) always shows, even if a search filter hides it:
    -- typing "games necklace (6)" means that item
    if item.lname == query or tostring(item.id) == query then return true end
    return not SearchFilters.Hides(item)
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------
local function updateStatus()
    hint.hidden = query ~= ""
    local text
    if query == "" then
        text = formatStr("{} items", Catalog.Count())
    elseif #results == 0 then
        text = "No matches"
    else
        local first = page * pageSize() + 1
        local last = math.min(#results, first + pageSize() - 1)
        text = formatStr("{}-{} of {}", first, last, #results)
    end
    if Catalog.Phase() == "scanning" then
        text = text .. formatStr("   (scanning... {} items found)", Catalog.Count())
    elseif Catalog.Phase() == "filtering" then
        text = text .. "   (filtering: " .. (Catalog.Activity() or "starting") .. ")"
    end
    status.content = text
    pager:Update(pageCount(), page, query ~= "")
end

local function tileName(item)
    -- word wrapping wastes some room per line, hence the margin
    local charsPerLine = math.floor(Fonts.TILE_CHARS_PER_LINE * tileW / TILE_W)
    return Text.FitMiddle(item.name, charsPerLine * nameLines - 8)
end

local function render()
    local firstIndex = page * pageSize()
    for i, tile in ipairs(tiles) do
        local item = (i <= pageSize()) and results[firstIndex + i] or nil
        tile.item = item
        tile.layer.hidden = item == nil
        if item then
            tile.name.content = tileName(item)
            Widgets.SetItemIcon(tile.icon, item.id)
        end
    end
    updateStatus()
end

local function goToPage(p)
    p = clampPage(p)
    if p ~= page then
        page = p
        render()
    end
end

local function onWheel(_, delta)
    if view.hidden or delta == nil or delta == 0 then return end
    goToPage(page + (delta > 0 and 1 or -1))
end

-- Whether the item's whole name (or its id) is the query.
local function exactMatch(item)
    return item.lname == query or tostring(item.id) == query
end

-- Exact matches come first, then the rest; each group keeps catalogue order.
local function refilter(keepPage)
    local exact, partial = {}, {}
    for _, item in ipairs(Catalog.Items()) do
        if matches(item) then
            local group = exactMatch(item) and exact or partial
            group[#group + 1] = item
        end
    end
    results = exact
    for _, item in ipairs(partial) do results[#results + 1] = item end
    page = keepPage and clampPage(page) or 0
    render()
end

local function setQuery(text)
    local newQuery = Text.Trim((text or ""):lower())
    if newQuery ~= query then
        query = newQuery
        refilter(false)
    end
end

---------------------------------------------------------------------------
-- Tiles
---------------------------------------------------------------------------
local function buildTile()
    local tile = {}
    tile.layer = Widgets.NewLayer(view)
    tile.layer.hidden = true
    tile.bg = Widgets.NewRect(tile.layer, TILE_BG)
    tile.bg:SetPos(0, 0)
    tile.bg:SetSize(0, 0, 1.0, 1.0)
    tile.icon = Widgets.NewItemSprite(tile.layer)
    tile.icon:SetSize(ICON_W, ICON_H)
    tile.name = Widgets.NewText(tile.layer, "", Fonts.TILE)
    Widgets.CentreText(tile.name)
    if not pcall(function() tile.name.maxLines = nameLines end) then nameLines = 1 end

    Widgets.Hook(tile.layer, ui.Hook.ONSCROLLWHEEL, onWheel)
    Widgets.Hook(tile.layer, ui.Hook.ONCLICK, function()
        if tile.item then Nav.Open({ page = "item", arg = tile.item }) end
    end)
    return tile
end

local function placeTile(tile, index)
    local col = (index - 1) % cols
    local row = math.floor((index - 1) / cols)
    tile.layer:SetPos(PAD + col * (tileW + GAP), Layout.BODY_TOP + row * (TILE_H + GAP))
    if tile.width ~= tileW then   -- only resize when the width changed
        tile.width = tileW
        tile.layer:SetSize(tileW, TILE_H)
        tile.icon:SetPos(math.floor((tileW - ICON_W) / 2), 8)
        Widgets.Place(tile.name, 3, ICON_H + 10, tileW - 6, TILE_H - ICON_H - 12)
    end
end

---------------------------------------------------------------------------
-- Building and layout
---------------------------------------------------------------------------
local function buildSearchBar()
    search = prettyui.TextField.new(view, {
        x = PAD, y = Layout.TOOLBAR_Y, width = 200, height = SEARCH_H,
        placeholder = "Search items...",
        maxLength = 50,
        onChange = function(_, _, text) setQuery(text) end,
    })
    -- anchored to the right edge, so it never needs moving
    prettyui.SimpleButton.new(view, "Clear", function()
        search:SetText("", false)
        setQuery("")
    end, { x = -(PAD + GEAR + TOOLBAR_GAP + CLEAR_W), xAnchor = 1.0, y = Layout.TOOLBAR_Y, width = CLEAR_W, height = SEARCH_H })
    -- PrettyUI has no title bar buttons, so the settings gear lives here.
    -- No tooltip: PrettyUI refuses tooltips on a raw layer like this view.
    local ok, err = pcall(prettyui.SpriteButton.new, view, "SETTINGS", SettingsPage.Open, {
        x = -(PAD + GEAR), xAnchor = 1.0,
        y = Layout.TOOLBAR_Y + math.floor((SEARCH_H - GEAR) / 2), size = GEAR,
    })
    if not ok then Log.Error("settings gear", tostring(err)) end
end

function ListPage.Build(parent)
    view = Widgets.NewFullLayer(parent)
    Widgets.Hook(view, ui.Hook.ONSCROLLWHEEL, onWheel)
    buildSearchBar()

    hint = Widgets.NewText(view, Text.Colour(Text.GREY, "Start typing to search items"))
    Widgets.CentreText(hint)

    pager = Pager.New(view, PAGER_W, {
        onStep = function(delta) goToPage(page + delta) end,
        onPage = goToPage,
        onWheel = onWheel,
    })
    for i = 1, MAX_COLS * MAX_ROWS do tiles[i] = buildTile() end
    status = Widgets.NewText(view)

    Nav.Register("list", { view = view })
    -- a settings change (search filters) redoes the search
    Prefs.OnChange(function() refilter(true) end)
end

function ListPage.Layout(w, h)
    local firstShown = page * pageSize()   -- kept in view across the change

    local gridW = w - 2 * PAD - PAGER_W - 6
    local gridH = h - Layout.BODY_TOP - STATUS_H
    cols = math.max(1, math.min(MAX_COLS, math.floor((gridW + GAP) / (TILE_W + GAP))))
    rows = math.max(1, math.min(MAX_ROWS, math.floor((gridH + GAP) / (TILE_H + GAP))))
    tileW = math.max(TILE_W, math.floor((gridW + GAP) / cols) - GAP)   -- tiles stretch to fill
    for i = 1, pageSize() do placeTile(tiles[i], i) end

    search.root:SetSize(w - 2 * PAD - CLEAR_W - GEAR - 3 * TOOLBAR_GAP, SEARCH_H)
    Widgets.Place(hint, PAD, Layout.BODY_TOP + math.floor(gridH / 2) - 30, w - 2 * PAD, 30)
    Widgets.Place(status, PAD, h - 30, w - 2 * PAD, Layout.LINE_H)
    pager:Layout(w - PAD - PAGER_W, Layout.BODY_TOP, gridHeight(rows))

    page = clampPage(math.floor(firstShown / pageSize()))
    render()
end

---------------------------------------------------------------------------
-- Search and scan updates
---------------------------------------------------------------------------
-- Shows `text` in the search bar and searches for it.
function ListPage.Search(text)
    pcall(function() search:SetText(text or "", false) end)
    setQuery(text)
end

-- New catalogue items from index firstNew on: add the matches without
-- moving the grid, and redraw only if one lands on the current page.
function ListPage.OnItemsAdded(firstNew)
    local items = Catalog.Items()
    local lastShown = (page + 1) * pageSize()
    local onThisPage = false
    for i = firstNew, #items do
        if matches(items[i]) then
            results[#results + 1] = items[i]
            if #results <= lastShown then onThisPage = true end
        end
    end
    if onThisPage then render() else updateStatus() end
end

-- The scan moved to its next phase (see Catalog.Phase), or, while
-- filtering, got further along (see Catalog.Activity).
function ListPage.OnScanPhaseChanged()
    updateStatus()
end

-- The scan finished and the catalogue was rebuilt without variants.
function ListPage.OnScanFinished()
    refilter(true)
end

return ListPage
