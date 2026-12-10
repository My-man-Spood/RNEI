-- The RNEI window: a PrettyUI Window (title bar, close X, dragging,
-- edge / corner resizing) holding the list, item and recipe pages. Its size
-- and position are saved between sessions.

local Store = require("rnei/store")
local Log = require("rnei/log")
local Owned = require("rnei/owned")
local Nav = require("rnei/nav")
local ListPage = require("rnei/listpage")
local ItemPage = require("rnei/itempage")
local RecipePage = require("rnei/recipepage")
local SettingsPage = require("rnei/settingspage")

local Window = {}

local TITLE = "RNEI - Item search"
local FRAME_W, FRAME_H = 16, 40   -- PrettyUI frame: 8 px borders, 32 px title bar
local MIN_W, MIN_H = 400, 380     -- outer size limits
-- After a resize, wait this many frames without changes before saving the
-- size and rebuilding the open page's text.
local SETTLE_FRAMES = 15

local KEY_W, KEY_H = "RNEI_win_w", "RNEI_win_h"
local KEY_X, KEY_Y = "RNEI_win_x", "RNEI_win_y"

local window = nil          -- the PrettyUI Window
local built = false
local settleFrames = nil    -- frames left until a resize counts as finished

function Window.IsBuilt() return built end

function Window.Show()
    if window then pcall(function() window:Show() end) end
end

function Window.Hide()
    -- PrettyUI 1.3.3 has no Hide(): Close() hides it (destroyOnClose is off),
    -- like the title bar's X
    if window then pcall(function() window:Close() end) end
end

function Window.Toggle()
    if not window then return end
    if window.root.hidden then Window.Show() else Window.Hide() end
end

-- Lays the pages out for the window's current size.
local function applySize()
    local w = window.root.width - FRAME_W
    local h = window.root.height - FRAME_H
    Log.Try("layout", function()
        ListPage.Layout(w, h)
        ItemPage.Layout(w, h)
        RecipePage.Layout(w, h)
        SettingsPage.Layout(w, h)
    end)
    if built then settleFrames = SETTLE_FRAMES end
end

local function onResizeFinished()
    Log.Try("refresh page", Nav.Refresh)   -- re-shorten text for the new width
    Store.Set(KEY_W, window.root.width)
    Store.Set(KEY_H, window.root.height)
end

-- Call every frame (Event.Draw).
function Window.OnFrame()
    if settleFrames == nil then return end
    settleFrames = settleFrames - 1
    if settleFrames <= 0 then
        settleFrames = nil
        onResizeFinished()
    end
end

local function createWindow()
    local defaultW, defaultH = ListPage.DefaultSize()
    local width = math.max(MIN_W, Store.GetNumber(KEY_W) or (defaultW + FRAME_W))
    local height = math.max(MIN_H, Store.GetNumber(KEY_H) or (defaultH + FRAME_H))
    local savedX, savedY = Store.GetNumber(KEY_X), Store.GetNumber(KEY_Y)
    local gameArea = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
    return prettyui.Window.new(gameArea, {
        categoryID = "auto",
        title = TITLE,
        width = width, height = height,
        -- centred on the screen the first time
        x = savedX or -math.floor(width / 2),
        y = savedY or -math.floor(height / 2),
        xAnchor = savedX and 0 or 0.5,
        yAnchor = savedY and 0 or 0.5,
        resizable = true,
        minWidth = MIN_W, minHeight = MIN_H,
        scrollable = false,   -- the grid and lists page / scroll themselves
        -- off: it subscribes a VarTransmit watcher that keeps pointing at
        -- this window after a reload (we can't safely clean up in shutdown)
        respectInterfaceLock = false,
        onPositionChange = function(_, x, y)
            Store.Set(KEY_X, math.floor(x))
            Store.Set(KEY_Y, math.floor(y))
        end,
    })
end

-- Builds the window, closed. Errors are raised to the caller.
function Window.Build()
    window = Owned.Track(createWindow(), "window")

    -- PrettyUI has no resize callback, but its resize handles go through
    -- window:SetSize, so wrap it on this instance.
    local baseSetSize = prettyui.Window.SetSize
    function window.SetSize(self, w, h)
        baseSetSize(self, w, h)
        applySize()
    end

    -- The pages are raw children of the content area, which PrettyUI allows
    -- ("content hosts stay in category 0 for raw native children").
    ListPage.Build(window.content)
    ItemPage.Build(window.content)
    RecipePage.Build(window.content)
    SettingsPage.Build(window.content)
    Nav.SetShowWindow(Window.Show)
    Nav.Home()
    applySize()
    built = true
    Window.Hide()
end

return Window
