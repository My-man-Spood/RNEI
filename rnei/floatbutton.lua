-- The floating button: a small always-on-screen "RNEI" button. Clicking it
-- opens / closes the window; pressing and moving drags it around. Turned on
-- and off from the plugins window panel; state and position are saved.
-- While the item scan runs, a translucent bar fills the button from left to
-- right (FloatButton.SetProgress), so the scan can be followed without
-- opening the window.
--
-- It lives on the screen-level plugin layer, outside the PrettyUI window, so
-- it is made of raw components (see owned.lua for why the window isn't).
--
-- Dragging: mouse down is ONCLICK and mouse up is ONRELEASE on the pressed
-- component, but the client also sends ONRELEASE as soon as the cursor
-- leaves that component while the button is still held, and there is no
-- global mouse-button state API. So an invisible "catcher" layer takes the
-- mouse: normally it sits exactly over the button; while dragging it covers
-- the whole screen in front of everything, so the cursor can't leave it and
-- its ONRELEASE means a real mouse up.

local Store = require("rnei/store")
local Widgets = require("rnei/widgets")
local Window = require("rnei/window")

local FloatButton = {}

local WIDTH, HEIGHT = 56, 28
local CLICK_SLOP = 4                -- moved less than this = a click, not a drag
local DEFAULT_X, DEFAULT_Y = 300, 120
local PROGRESS_COLOUR = Vector4.new(0.25, 0.85, 0.35, 0.45)   -- translucent green

local KEY_ON = "RNEI_float_on"
local KEY_X, KEY_Y = "RNEI_float_x", "RNEI_float_y"

local screen = nil    -- the screen-level layer
local button = nil    -- layer holding the button
local catcher = nil   -- invisible layer that takes the mouse
local progressBar = nil
local progress = 1    -- 0..1; 1 = nothing in progress, bar hidden
local barWidth = nil  -- the bar's current width in pixels
local drag = nil      -- while dragging: { mouseX, mouseY, startX, startY }

local function mousePosition()
    local ok, position = pcall(Mouse.GetPosition)
    if ok and position then return position.x, position.y end
    return nil
end

-- Puts the catcher back over the button.
local function placeCatcher()
    if not button or not catcher or drag then return end
    pcall(function()
        Widgets.Place(catcher, button.x, button.y, WIDTH, HEIGHT)
        catcher.hidden = button.hidden
        catcher:MoveToFront()
    end)
end

local function startDrag()
    if drag or not button then return end
    local mouseX, mouseY = mousePosition()
    if not mouseX then return end
    drag = { mouseX = mouseX, mouseY = mouseY, startX = button.x, startY = button.y }
    pcall(function()
        catcher:SetPos(0, 0)
        catcher:SetSize(0, 0, 1.0, 1.0)
        catcher:MoveToFront()
    end)
end

local function stopDrag()
    if not drag then return end
    local mouseX, mouseY = mousePosition()
    local isClick = mouseX == nil
        or (math.abs(mouseX - drag.mouseX) < CLICK_SLOP and math.abs(mouseY - drag.mouseY) < CLICK_SLOP)
    if isClick then button:SetPos(drag.startX, drag.startY) end   -- undo the small move
    drag = nil
    Store.Set(KEY_X, button.x)
    Store.Set(KEY_Y, button.y)
    placeCatcher()
    if isClick then Window.Toggle() end
end

-- Call every frame (Event.Draw): moves the button while dragging.
function FloatButton.OnFrame()
    if not drag then return end
    local mouseX, mouseY = mousePosition()
    if not mouseX then return end
    local x = math.floor(drag.startX + (mouseX - drag.mouseX))
    local y = math.floor(drag.startY + (mouseY - drag.mouseY))
    pcall(function()   -- keep it on screen
        if screen.width and screen.width > 0 then x = math.max(0, math.min(x, screen.width - WIDTH)) end
        if screen.height and screen.height > 0 then y = math.max(0, math.min(y, screen.height - HEIGHT)) end
    end)
    button:SetPos(x, y)
end

local function showProgress()
    if not progressBar then return end
    progressBar.hidden = progress >= 1
    local width = math.max(1, math.floor(WIDTH * progress))
    if progress < 1 and width ~= barWidth then   -- resize only when a pixel changes
        barWidth = width
        progressBar:SetSize(width, HEIGHT)
    end
end

-- Shows how far a job is (0..1) as a bar over the button; 1 hides it.
function FloatButton.SetProgress(fraction)
    progress = fraction
    showProgress()
end

local function build()
    screen = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_TOP)
    button = Widgets.Block(ui.Layer.new(screen))
    Widgets.Place(button, Store.GetNumber(KEY_X) or DEFAULT_X, Store.GetNumber(KEY_Y) or DEFAULT_Y,
        WIDTH, HEIGHT)
    local face = Widgets.Block(ui.Button.new(button))
    face.stylesheetID = id.StyleSheet.BUTTON_DEFAULT
    Widgets.Place(face, 0, 0, WIDTH, HEIGHT)
    face.label = "RNEI"
    progressBar = Widgets.Block(ui.Rectangle.new(button))   -- over the face
    progressBar.colour = PROGRESS_COLOUR
    progressBar.fill = true
    progressBar:SetPos(0, 0)
    showProgress()

    catcher = Widgets.Block(ui.Layer.new(screen))
    Widgets.Hook(catcher, ui.Hook.ONCLICK, startDrag)
    Widgets.Hook(catcher, ui.Hook.ONRELEASE, stopDrag)
    Widgets.Hook(catcher, ui.Hook.ONDRAGCOMPLETE, stopDrag)
end

function FloatButton.IsEnabled()
    return Store.Get(KEY_ON) == "1"
end

function FloatButton.SetEnabled(on)
    Store.Set(KEY_ON, on and "1" or "0")
    if on and not button then build() end
    if button then
        button.hidden = not on
        placeCatcher()
    end
end

return FloatButton
