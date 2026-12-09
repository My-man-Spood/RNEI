-- Builds RowList entries (see rowlist.lua) for the item and recipe pages.
-- Text doesn't wrap, so every builder takes `lineChars`, the number of
-- characters that fit on one row.

local Text = require("rnei/text")
local Icons = require("rnei/icons")
local Requirements = require("rnei/requirements")
local Catalog = require("rnei/catalog")

local Rows = {}

-- A list holding one greyed-out message row.
function Rows.Message(text)
    return { { text = Text.Colour(Text.GREY, text), noIcon = true } }
end

-- A section header row.
function Rows.Header(text)
    return { text = Text.Colour(Text.ORANGE, text), noIcon = true }
end

-- A row for an item name; clicking it opens the item if it's in the catalogue.
function Rows.Item(entry, lineChars)
    local item = Catalog.ByName(entry[1])
    return {
        text = Text.Fit(Text.Quantity(entry), lineChars),
        icon = item and { item = item.id } or nil,
        noIcon = item == nil,
        link = item and { page = "item", arg = item } or nil,
    }
end

---------------------------------------------------------------------------
-- Shops: coins icon + "Shop name - 5 coins"
---------------------------------------------------------------------------
local function shopPrice(shop)
    if not shop.p then return "" end
    if Text.IsBlank(shop.c) or shop.c:lower() == "coins" then return Text.FormatGp(shop.p) end
    return tostring(shop.p) .. " " .. shop.c
end

function Rows.Shops(shops, lineChars)
    local coins = Catalog.ByName("Coins")
    local icon = coins and { item = coins.id } or nil
    local rows = {}
    for _, shop in ipairs(shops) do
        local price = shopPrice(shop)
        local text = Text.Fit(shop.s, math.max(6, lineChars - #price - 3))
        if price ~= "" then text = text .. Text.Colour(Text.GREY, " - " .. price) end
        rows[#rows + 1] = { text = text, icon = icon, noIcon = icon == nil }
    end
    return rows
end

---------------------------------------------------------------------------
-- Drops: "Monster - rarity x quantity"
---------------------------------------------------------------------------
function Rows.Drops(drops, lineChars)
    local rows = {}
    for _, drop in ipairs(drops) do
        local details = drop.rarity or "?"
        if drop.qty then details = details .. " x" .. drop.qty end
        local monster = Text.Fit(drop.monster, math.max(6, lineChars - #details - 3))
        rows[#rows + 1] = { text = monster .. Text.Colour(Text.GREY, " - " .. details), noIcon = true }
    end
    return rows
end

---------------------------------------------------------------------------
-- Recipes
---------------------------------------------------------------------------
-- lowercased material name -> how many of the recipes use it
local function countMaterialUses(recipes)
    local counts = {}
    for _, recipe in ipairs(recipes) do
        local seen = {}
        for _, material in ipairs(recipe.m or {}) do
            local name = material[1]:lower()
            if not seen[name] then
                seen[name] = true
                counts[name] = (counts[name] or 0) + 1
            end
        end
    end
    return counts
end

-- Materials used by fewer of the recipes first (the runes shared by every
-- Bones to Bananas recipe say little about how they differ); the wiki's
-- order otherwise.
local function rarestFirst(materials, useCount)
    local sorted = {}
    for i, material in ipairs(materials) do sorted[i] = { material = material, index = i } end
    table.sort(sorted, function(a, b)
        local countA = useCount[a.material[1]:lower()] or 0
        local countB = useCount[b.material[1]:lower()] or 0
        if countA ~= countB then return countA < countB end
        return a.index < b.index
    end)
    for i, entry in ipairs(sorted) do sorted[i] = entry.material end
    return sorted
end

-- "Bronze bar x2, Hammer, +3 more": as many materials as fit in maxChars.
local function summariseMaterials(materials, maxChars)
    local summary = ""
    for i, material in ipairs(materials) do
        local piece = material[1]
        if not Text.IsSingle(material[2]) then piece = piece .. " x" .. tostring(material[2]) end
        local left = #materials - i
        local moreAfter = left > 0 and (", +" .. left .. " more") or ""
        local candidate = summary == "" and piece or (summary .. ", " .. piece)
        if #candidate + #moreAfter > maxChars then
            -- doesn't fit: summarise everything from this one on
            local rest = #materials - i + 1
            local tail = summary == "" and (rest .. (rest > 1 and " materials" or " material"))
                or (", +" .. rest .. " more")
            if #summary + #tail <= maxChars then summary = summary .. tail end
            break
        end
        summary = candidate
    end
    return summary
end

-- "Smithing lvl 1 +1 skill   Bronze bar x2, Hammer, +3 more"
-- For the recipes that make one item, what tells them apart comes first: the
-- main skill (orange) and level (green / red for the player), then the
-- materials (grey), rarest first, as many as fit. The skill name is
-- shortened only if even that doesn't fit; the level never is.
local function howToMakeText(recipe, useCount, lineChars)
    local skills = recipe.s or {}
    local skill = skills[1] and skills[1][1] or "No skill"
    local level = skills[1] and skills[1][2]
    local levelPlain = level and (" lvl " .. tostring(level)) or ""
    local otherSkills = ""
    if #skills > 1 then
        otherSkills = " +" .. (#skills - 1) .. (#skills > 2 and " skills" or " skill")
    end

    local skillName = Text.Fit(skill, math.max(4, lineChars - #levelPlain - #otherSkills))
    local used = #skillName + #levelPlain + #otherSkills   -- visible characters so far
    local text = Text.Colour(Text.ORANGE, skillName)
    if level then text = text .. " " .. Requirements.LevelText(skill, level) end
    if otherSkills ~= "" then text = text .. Text.Colour(Text.ORANGE, otherSkills) end

    local materials = summariseMaterials(rarestFirst(recipe.m or {}, useCount), lineChars - used - 3)
    if materials ~= "" then text = text .. "   " .. Text.Colour(Text.GREY, materials) end
    return text
end

-- One row per recipe; clicking a row opens the recipe.
-- madeItem: the item the recipes make (Sources column: rows show how it's
-- made, with a facility / skill icon), or nil (Uses column: rows show what
-- each recipe makes, with the product's icon).
function Rows.Recipes(recipes, lineChars, madeItem)
    local useCount = countMaterialUses(recipes)
    local rows = {}
    for _, recipe in ipairs(recipes) do
        local product = recipe.o and recipe.o[1]
        local text
        if madeItem and product and product[1]:lower() == madeItem:lower() then
            text = howToMakeText(recipe, useCount, lineChars)
        else
            text = Text.Fit(product and Text.Quantity(product) or "?", lineChars)
        end
        rows[#rows + 1] = {
            text = text,
            icon = Icons.ForRecipe(recipe, madeItem == nil),
            link = { page = "recipe", arg = recipe },
        }
    end
    return rows
end

return Rows
