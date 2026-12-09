-- String helpers: text markup, shortening, number formatting.

local Text = {}

-- Colours for <col=rrggbb> markup, which the client parses in Text content.
Text.ORANGE = "ff981f"   -- labels and skill names, like in-game labels
Text.YELLOW = "ffff00"
Text.GREY   = "a0a0a0"
Text.GREEN  = "00ff00"   -- requirement met
Text.RED    = "ff4040"   -- requirement not met

function Text.Colour(hex, text)
    return "<col=" .. hex .. ">" .. text .. "</col>"
end

-- "Label: value" with the label in orange.
function Text.Label(name, value)
    return Text.Colour(Text.ORANGE, name .. ":") .. " " .. value
end

function Text.StripTags(s)
    return (s:gsub("<[^>]*>", ""))
end

function Text.Trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function Text.IsBlank(s)
    return s == nil or s == ""
end

-- Word-wraps one line of plain text to lines of at most maxChars
-- characters; a word longer than that is cut. Returns a list of lines.
function Text.Wrap(s, maxChars)
    local lines, line = {}, ""
    for nextWord in s:gmatch("%S+") do
        local word = nextWord
        while #word > maxChars do      -- a very long "word" (urls, ids)
            if line ~= "" then lines[#lines + 1], line = line, "" end
            lines[#lines + 1], word = word:sub(1, maxChars), word:sub(maxChars + 1)
        end
        if line == "" then
            line = word
        elseif #line + 1 + #word <= maxChars then
            line = line .. " " .. word
        else
            lines[#lines + 1], line = line, word
        end
    end
    if line ~= "" or #lines == 0 then lines[#lines + 1] = line end
    return lines
end

-- Cut to at most maxChars characters, ending in "..".
function Text.Fit(s, maxChars)
    if #s <= maxChars then return s end
    return s:sub(1, maxChars - 2) .. ".."
end

-- Cut in the middle so endings like "(+3)", "(g)" or "(t)" stay visible.
function Text.FitMiddle(s, maxChars)
    if #s <= maxChars then return s end
    local suffix = s:match("%s*%b()$")
    if not suffix or #suffix > math.floor(maxChars / 2) then
        suffix = s:sub(-math.min(6, math.floor(maxChars / 3)))
    end
    local head = s:sub(1, #s - #suffix):gsub("%s+$", "")
    return head:sub(1, maxChars - #suffix - 2):gsub("%s+$", "") .. ".." .. suffix
end

-- 1234567 -> "1,234,567 gp"
function Text.FormatGp(amount)
    local digits = tostring(math.floor(amount))
    local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (grouped:gsub("^,", "")) .. " gp"
end

-- Recipe quantities are numbers, or text like "1-3"; nil / "" means 1.
function Text.IsSingle(quantity)
    return quantity == nil or quantity == "" or quantity == 1
end

-- {name, quantity} -> "2 x Bronze bar" (just the name for 1)
function Text.Quantity(entry)
    if Text.IsSingle(entry[2]) then return entry[1] end
    return tostring(entry[2]) .. " x " .. entry[1]
end

return Text
