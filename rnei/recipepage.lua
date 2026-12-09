-- The recipe page, modelled on the wiki's recipe box:
--
--   [icon]  Product name
--           Recipe - members
--           at Loom, with Needle
--   ---------------------------------------------
--   Requirements             |  Materials
--   Crafting  lvl 1  2.5 xp  |  [i] 1 x Wool
--   Facility: [map] Loom     |  Output
--   Tools:    [i] Needle     |  [i] 1 x Ball of wool
--   method / notes           |

local Widgets = require("rnei/widgets")
local Layout = require("rnei/layout")
local Text = require("rnei/text")
local TwoColumn = require("rnei/twocolumn")
local Rows = require("rnei/rows")
local Icons = require("rnei/icons")
local Requirements = require("rnei/requirements")
local Catalog = require("rnei/catalog")
local Nav = require("rnei/nav")

local RecipePage = {}

local LABEL_CHARS = 12   -- characters a row label ("Facility:") takes up

local page

-- Sets the row's icon (or none) and noIcon to match.
local function withIcon(row, icon)
    row.icon = icon
    row.noIcon = icon == nil
    return row
end

-- "at Loom, with Needle"
local function whereAndWith(recipe)
    local parts = {}
    if not Text.IsBlank(recipe.f) then parts[#parts + 1] = "at " .. recipe.f end
    if not Text.IsBlank(recipe.t) then parts[#parts + 1] = "with " .. recipe.t end
    return table.concat(parts, ", ")
end

local function questRow(recipe)
    local text, icon, foundQuest = Requirements.QuestText(recipe.q)
    return withIcon({ text = Text.Label(foundQuest and "Quests" or "Requirement", text) },
        icon and { sprite = icon } or nil)
end

local function skillRow(skill)
    local name, level, xp = skill[1], skill[2], skill[3]
    local text = Text.Colour(Text.ORANGE, name)
    if level then text = text .. "  " .. Requirements.LevelText(name, level) end
    if xp and xp ~= 0 then text = text .. Text.Colour(Text.GREY, "  " .. tostring(xp) .. " xp") end
    local icon = Icons.Skill(name)
    return withIcon({ text = text }, icon and { sprite = icon } or nil)
end

-- One tool:   Tools: [icon] Hammer
-- Several:    Tools:
--             [icon] Hammer
--             [icon] Saw
-- Only commas split: "Pestle and mortar" is one tool.
local function toolRows(toolText, lineChars)
    local tools = {}
    for tool in toolText:gmatch("[^,]+") do
        tool = Text.Trim(tool)
        if tool ~= "" then tools[#tools + 1] = tool end
    end
    local rows = {}
    if #tools > 1 then rows[1] = { label = "Tools", text = "", noIcon = true } end
    for _, tool in ipairs(tools) do
        local item = Catalog.FindTool(tool)
        rows[#rows + 1] = withIcon({
            label = #tools == 1 and "Tools" or nil,
            text = Text.Fit(tool, lineChars - LABEL_CHARS),
            link = item and { page = "item", arg = item } or nil,
        }, item and { item = item.id } or nil)
    end
    return rows
end

local function requirementRows(recipe, lineChars)
    local rows = {}
    if not Text.IsBlank(recipe.q) then rows[#rows + 1] = questRow(recipe) end
    for _, skill in ipairs(recipe.s or {}) do rows[#rows + 1] = skillRow(skill) end
    if #rows == 0 then rows[1] = Rows.Message("No skill requirement")[1] end

    if not Text.IsBlank(recipe.f) then
        local sprite = Icons.FacilitySprite(recipe.f)
        rows[#rows + 1] = withIcon({ label = "Facility", text = Text.Fit(recipe.f, lineChars - LABEL_CHARS) },
            sprite and { sprite = sprite } or nil)
    end
    if not Text.IsBlank(recipe.p) then
        local icon = Icons.Process(recipe)
        rows[#rows + 1] = withIcon({ label = "Process", text = Text.Fit(recipe.p, lineChars - LABEL_CHARS) },
            icon and { sprite = icon } or nil)
    end
    if not Text.IsBlank(recipe.t) then
        for _, row in ipairs(toolRows(recipe.t, lineChars)) do rows[#rows + 1] = row end
    end
    if not Text.IsBlank(recipe.x) then
        rows[#rows + 1] = Rows.Message(Text.Fit(recipe.x, lineChars))[1]
    end
    return rows
end

-- Materials, then outputs; clicking one opens the item.
local function materialRows(recipe, lineChars)
    local rows = {}
    for _, material in ipairs(recipe.m or {}) do rows[#rows + 1] = Rows.Item(material, lineChars) end
    if #rows == 0 then rows[1] = Rows.Message("No materials")[1] end
    rows[#rows + 1] = Rows.Header("Output")
    for _, output in ipairs(recipe.o or {}) do rows[#rows + 1] = Rows.Item(output, lineChars) end
    return rows
end

local function open(recipe)
    local g = page.geometry
    local product = recipe.o and recipe.o[1]
    local productItem = product and Catalog.ByName(product[1])

    page.title.content = product and Text.Quantity(product) or "?"
    page.icon.hidden = productItem == nil
    if productItem then Widgets.SetItemIcon(page.icon, productItem.id) end
    page.lines[1].content = Text.Colour(Text.GREY, "Recipe - " .. (recipe.mem and "members" or "free to play"))
    page.lines[2].content = Text.Colour(Text.GREY,
        Text.Fit(whereAndWith(recipe), math.floor(g.textW / Layout.CHAR_W)))

    page.left:Set(requirementRows(recipe, g.lineChars))
    page.right:Set(materialRows(recipe, g.lineChars))
end

function RecipePage.Build(parent)
    page = TwoColumn.New(parent, "Requirements", "Materials", 2)
    Nav.Register("recipe", { view = page.view, Open = open })
end

function RecipePage.Layout(w, h)
    page:Layout(w, h)
end

return RecipePage
