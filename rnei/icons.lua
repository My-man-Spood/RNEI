-- Icons for recipe rows. Each function returns a RowList icon
-- ({ sprite = ... } or { item = objId }), or nil if there is none.
--   facilities  their world-map icon (config.MapElement spriteID), matched on
--               the map element's text / configName
--   skills      resources/skills/<skill>.png (tools/fetch_skill_icons.sh)
--   processes   resources/processes/<slug>.png (tools/fetch_process_icons.py)
--   tools and products: their item icon

local Log = require("rnei/log")
local Text = require("rnei/text")
local Catalog = require("rnei/catalog")

local Icons = {}

-- Caches function results by key, remembering misses too.
local function memoize(fn)
    local cache = {}
    return function(key)
        if cache[key] == nil then cache[key] = fn(key) or false end
        return cache[key] or nil
    end
end

-- A plugin resource (resources/<folder>/<name>.png), loaded, or nil.
local function resource(folder, name)
    local ok, res = pcall(function()
        local res = Plugin.resources[folder][name]
        if res and not res.loaded then res:Load() end
        return res
    end)
    return ok and res or nil
end

---------------------------------------------------------------------------
-- Facilities: world-map icons
-- There is no list API, so map element ids are probed once, on first use.
---------------------------------------------------------------------------
local MAP_MAX_ID     = 60000
local MAP_MAX_MISSES = 2000   -- stop after this many missing ids in a row

-- wiki facility name (simplified) -> map icon name, where they differ
local FACILITY_ALIASES = {
    ["furniture workbench"] = "construction workbench",
    ["workbench"]           = "construction workbench",
    ["potter's wheel"]      = "pottery wheel",
    ["runecrafting altar"]  = "runecrafting altar air",
    ["cooking range"]       = "range",
    ["fire"]                = "range",
}

local mapSprites = nil    -- lowercased name -> spriteID
local isRs3Icon = {}      -- short name -> true if mapSprites holds the rs3 version

local function indexMapIcon(name, sprite)
    name = Text.Trim(name:lower())
    if name == "" then return end
    if mapSprites[name] == nil then mapSprites[name] = sprite end

    -- configNames look like "anvil icon legacy" or "runecrafting altar icon
    -- fire rs3": also index them without those words ("anvil",
    -- "runecrafting altar fire"). rs3 versions win over legacy ones.
    local padded = " " .. name .. " "
    local isRs3 = padded:find(" rs3 ") ~= nil
    local short = Text.Trim(padded:gsub(" icon ", " "):gsub(" legacy ", " "):gsub(" rs3 ", " "))
    if short == "" or short == name then return end
    if mapSprites[short] == nil or (isRs3 and not isRs3Icon[short]) then
        mapSprites[short] = sprite
        isRs3Icon[short] = isRs3
    end
end

local function loadMapIcons()
    mapSprites, isRs3Icon = {}, {}
    local count, misses, mapId = 0, 0, 0
    while misses < MAP_MAX_MISSES and mapId < MAP_MAX_ID do
        local ok, text, sprite, configName = pcall(function()
            local element = config.MapElement.FromID(mapId)
            return element.text, element.spriteID, element.configName
        end)
        if ok and type(sprite) == "number" and sprite >= 0 then
            count, misses = count + 1, 0
            if type(text) == "string" then indexMapIcon(Text.StripTags(text), sprite) end
            if type(configName) == "string" then indexMapIcon((configName:gsub("_", " ")), sprite) end
        else
            misses = misses + 1
        end
        mapId = mapId + 1
    end
    Log.Debug("map icons: {} map elements indexed", count)
end

local reportedFacilities = {}

function Icons.FacilitySprite(facility)
    if Text.IsBlank(facility) then return nil end
    if mapSprites == nil then loadMapIcons() end
    local name = facility:lower()
    -- "Anvil (Dungeoneering)" -> "anvil", "Range, Fire" -> "range"
    local simple = Text.Trim(name:gsub("%b()", ""):gsub(",.*$", ""))
    local sprite = mapSprites[name] or mapSprites[simple]
        or mapSprites[FACILITY_ALIASES[simple] or ""]
        or mapSprites[(simple:gsub("s$", ""))]
    if sprite == nil and not reportedFacilities[name] then
        reportedFacilities[name] = true
        Log.Debug("no map icon for facility: {}", facility)
    end
    return sprite
end

-- Sorted map icon names, for the debug diagnostics.
function Icons.MapIconNames()
    if mapSprites == nil then loadMapIcons() end
    local names = {}
    for name in pairs(mapSprites) do names[#names + 1] = name end
    table.sort(names)
    return names
end

---------------------------------------------------------------------------
-- Skills and processes: icons shipped in resources/
---------------------------------------------------------------------------
local skillIcon = memoize(function(skillName)
    local res = resource("skills", skillName)
    if res == nil then Log.Debug("no skill icon for: {}", skillName) end
    return res
end)

function Icons.Skill(skillName)
    if Text.IsBlank(skillName) then return nil end
    return skillIcon(skillName:lower())
end

-- Same rule as slug() in tools/fetch_process_icons.py.
local function processSlug(name)
    return (name:lower():gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", ""))
end

-- Tries the process's wiki page, then the page without a "(variant)"
-- suffix ("Enchant Crossbow Bolt (Opal)" -> the spell).
local processIconForPage = memoize(function(page)
    local base = page:gsub("%s*%b()%s*$", "")
    return resource("processes", processSlug(page)) or resource("processes", processSlug(base))
end)

function Icons.Process(recipe)
    local page = Text.IsBlank(recipe.pp) and recipe.p or recipe.pp
    if Text.IsBlank(page) then return nil end
    return processIconForPage(page)
end

---------------------------------------------------------------------------
-- Recipe rows
---------------------------------------------------------------------------
local function productIcon(recipe)
    local product = recipe.o and recipe.o[1]
    local item = product and Catalog.ByName(product[1])
    return item and { item = item.id } or nil
end

-- How a recipe is made: facility > process (spell) > tool > skill > product.
-- preferProduct (Uses column): what it makes, the product, comes first.
function Icons.ForRecipe(recipe, preferProduct)
    local product = productIcon(recipe)
    if preferProduct and product then return product end

    local facility = Icons.FacilitySprite(recipe.f)
    if facility then return { sprite = facility } end
    local process = Icons.Process(recipe)
    if process then return { sprite = process } end
    local tool = Catalog.FindTool(recipe.t)
    if tool then return { item = tool.id } end
    local skill = recipe.s and recipe.s[1] and Icons.Skill(recipe.s[1][1])
    if skill then return { sprite = skill } end
    return product
end

return Icons
