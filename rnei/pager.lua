-- The page strip right of the item grid: small up / down arrows with a
-- column of page dots between them, the current page bigger and orange.
-- With more pages than dots fit, the dots show a window around the current
-- page and the end dots shrink to hint that there are more.

local Widgets = require("rnei/widgets")

local Pager = {}
Pager.__index = Pager

local MAX_DOTS = 40
local DOT_STEP = 12   -- vertical space per dot (also its click area)
local ARROW_GAP = 8   -- between an arrow and the dots

local DOT_SIZE, CURRENT_SIZE, END_SIZE = 6, 10, 3
local DOT_COLOUR     = Vector4.new(1, 1, 1, 0.3)
local CURRENT_COLOUR = Vector4.new(1, 0.6, 0.12, 1)

-- callbacks: onStep(delta) for the arrows, onPage(page) for the dots,
-- onWheel(component, delta) for the mouse wheel.
function Pager.New(parent, width, callbacks)
    local pager = setmetatable({ width = width, dots = {}, fit = 0 }, Pager)

    -- PrettyUI's native arrow buttons; .root is the native component
    pager.up = prettyui.SpriteButton.new(parent, "ARROW_UP",
        function() callbacks.onStep(-1) end, { size = width }).root
    pager.down = prettyui.SpriteButton.new(parent, "ARROW_DOWN",
        function() callbacks.onStep(1) end, { size = width }).root
    Widgets.Hook(pager.up, ui.Hook.ONSCROLLWHEEL, callbacks.onWheel)
    Widgets.Hook(pager.down, ui.Hook.ONSCROLLWHEEL, callbacks.onWheel)

    for i = 1, MAX_DOTS do
        -- Rectangles don't receive clicks, so each dot sits in a Layer that
        -- is the full strip width and one dot step tall.
        local dot = { page = 0 }
        dot.hit = Widgets.NewLayer(parent)
        dot.hit:SetSize(width, DOT_STEP)
        dot.hit.hidden = true
        dot.rect = Widgets.NewRect(dot.hit, DOT_COLOUR)
        Widgets.Hook(dot.hit, ui.Hook.ONCLICK, function() callbacks.onPage(dot.page) end)
        Widgets.Hook(dot.hit, ui.Hook.ONSCROLLWHEEL, callbacks.onWheel)
        pager.dots[i] = dot
    end
    return pager
end

-- Places the strip at x, from `top` down `height` pixels.
function Pager:Layout(x, top, height)
    self.x, self.top, self.height = x, top, height
    Widgets.Place(self.up, x, top, self.width, self.width)
    Widgets.Place(self.down, x, top + height - self.width, self.width, self.width)
    self.dotsTop = top + self.width + ARROW_GAP
    self.dotsHeight = height - 2 * (self.width + ARROW_GAP)
    self.fit = math.max(1, math.min(MAX_DOTS, math.floor(self.dotsHeight / DOT_STEP)))
end

local function showDot(pager, dot, y, size, colour)
    dot.hit:SetPos(pager.x, y)
    Widgets.Place(dot.rect, math.floor((pager.width - size) / 2), math.floor((DOT_STEP - size) / 2), size, size)
    dot.rect.colour = colour
    dot.hit.hidden = false
end

-- total pages, the current one (0-based), and whether to show the strip.
function Pager:Update(total, current, visible)
    if self.fit == 0 then return end   -- not laid out yet
    local show = visible and total > 1
    self.up.hidden = not show
    self.down.hidden = not show

    local count = math.min(total, self.fit)
    local first = 0   -- page of the first dot
    if total > count then
        first = math.max(0, math.min(current - math.floor(count / 2), total - count))
    end
    local moreBefore, moreAfter = first > 0, first + count < total
    local y0 = self.dotsTop + math.floor((self.dotsHeight - count * DOT_STEP) / 2)   -- centred

    for i, dot in ipairs(self.dots) do
        if show and i <= count then
            dot.page = first + i - 1
            local size, colour = DOT_SIZE, DOT_COLOUR
            if dot.page == current then
                size, colour = CURRENT_SIZE, CURRENT_COLOUR
            elseif (i == 1 and moreBefore) or (i == count and moreAfter) then
                size = END_SIZE
            end
            showDot(self, dot, y0 + (i - 1) * DOT_STEP, size, colour)
        else
            dot.hit.hidden = true
        end
    end
end

return Pager
