-- Fonts. Only MUSEO_SANS_15PT_REGULAR is documented; a smaller font for tile
-- names and a bold one for headers are used when the client has them.

local Log = require("rnei/log")

local Fonts = {}

Fonts.REGULAR = id.Font.MUSEO_SANS_15PT_REGULAR

-- Tile names: the first of these listed in id.Font, with how many of its
-- characters fit on one line of a minimum-width tile. Only names listed in
-- id.Font are accepted: reading an unknown name may still return a value,
-- and text with an invalid font is invisible.
local TILE_FONTS = {
    { "MUSEO_SANS_12PT_REGULAR", 16 },
    { "MUSEO_SANS_13PT_REGULAR", 15 },
    { "MUSEO_SANS_11PT_REGULAR", 17 },
    { "MUSEO_SANS_14PT_REGULAR", 14 },
}
local REGULAR_CHARS_PER_TILE_LINE = 13

local BOLD_FONTS = {
    "MUSEO_SANS_15PT_BOLD", "MUSEO_SANS_15PT_SEMIBOLD",
    "MUSEO_SANS_BOLD_15PT", "MUSEO_SANS_15PT_HEAVY",
}

local function listedFonts()
    local listed = {}
    pcall(function()
        for name, font in pairs(id.Font) do listed[tostring(name)] = font end
    end)
    return listed
end

local function pickTileFont(listed)
    for _, candidate in ipairs(TILE_FONTS) do
        local name, charsPerLine = candidate[1], candidate[2]
        if listed[name] ~= nil then return listed[name], charsPerLine, name end
    end
    return Fonts.REGULAR, REGULAR_CHARS_PER_TILE_LINE, "MUSEO_SANS_15PT_REGULAR"
end

local function pickBoldFont()
    for _, name in ipairs(BOLD_FONTS) do
        local ok, font = pcall(function() return id.Font[name] end)
        if ok and font ~= nil then return font, name end
    end
    return Fonts.REGULAR, "none (regular)"
end

local tileFontName, boldFontName
Fonts.TILE, Fonts.TILE_CHARS_PER_LINE, tileFontName = pickTileFont(listedFonts())
Fonts.BOLD, boldFontName = pickBoldFont()
Log.Debug("fonts: tile {}, bold {}", tileFontName, boldFontName)

return Fonts
