-- Search filters that hide real items (unlike variants.lua, which hides
-- copies), each switched on the settings page (prefs.lua).
--
-- Doses and charges: the wiki usually lists a source for one dose of a
-- potion (Prayer renewal (3) is made) or one charge of an item (Ring of
-- duelling (8) is enchanted, Black mask (10) drops) only, so the others
-- showed "No known source" and crowded the results. "Name (n)" (n = 1 to
-- 10) is hidden when it has no source of its own (recipe, shop or drop) but
-- "Name (m)" has one; an item with no source at any count keeps all of
-- them. On the wiki's items that's mostly potion doses, plus charged
-- jewellery, flasks, watering cans and the like. Hidden ones stay reachable
-- from recipe pages, the right-click menu and an exact-name search.

local Prefs = require("rnei/prefs")
local RecipeDB = require("rnei/recipedb")
local SourceDB = require("rnei/sourcedb")

local SearchFilters = {}

local MAX_COUNT = 10
local hiddenCount = {}   -- lowercased name -> true / false, once worked out

local function hasSource(lname)
    return #RecipeDB.Sources(lname) > 0 or #SourceDB.Shops(lname) > 0 or #SourceDB.Drops(lname) > 0
end

-- "Prayer renewal (1)" -> true if (1) has no source but e.g. (3) has one.
local function isSourcelessCount(lname)
    local cached = hiddenCount[lname]
    if cached ~= nil then return cached end
    local result = false
    local base, count = lname:match("^(.+) %((%d+)%)$")
    count = tonumber(count)
    if base and count and count >= 1 and count <= MAX_COUNT and not hasSource(lname) then
        for other = 1, MAX_COUNT do
            if other ~= count and hasSource(base .. " (" .. other .. ")") then
                result = true
                break
            end
        end
    end
    hiddenCount[lname] = result
    return result
end

-- Whether the search should leave item out.
function SearchFilters.Hides(item)
    return Prefs.Get("hideUncraftableCounts") and isSourcelessCount(item.lname)
end

return SearchFilters
