-- RNEI: search the game's items and see where they come from (recipes,
-- shops, drops) and what they're used in. Entry point: startup, event
-- subscriptions and shutdown. The code lives in rnei/.
--
-- Lifecycle rules, learned from client crashes:
--   * Never Unsubscribe events or Destroy our own components in
--     PluginShutdown: that crashed the client on reload (prl). The client
--     cleans up our subscriptions itself; our handlers check `alive` so they
--     do nothing if it keeps calling them.
--   * PrettyUI-owned objects DO outlive us and must be destroyed (owned.lua).
--   * Each startup / shutdown step leaves a breadcrumb in PersistentDB, so a
--   native crash can be pinned to one step (tools/read_errlog.py).

local Settings = require("rnei/settings")
local Store = require("rnei/store")
local Log = require("rnei/log")
local Owned = require("rnei/owned")
local Catalog = require("rnei/catalog")
local ListPage = require("rnei/listpage")
local Window = require("rnei/window")
local FloatButton = require("rnei/floatbutton")
local Ribbon = require("rnei/ribbon")
local MiniMenu = require("rnei/minimenu")

local FEATURES = Settings.FEATURES

local ALT_MODIFIER = 4                              -- ModifierKey.ALT
local TOGGLE_KEY = (GameKey and GameKey.R) or 65    -- Alt+R; GameKey.A is 48

local alive = true   -- false once shutting down

local function step(name)
    Store.Crumb(Store.CRUMB_START, name)
end

-- An event handler that does nothing after shutdown and logs its errors.
local function handler(where, fn)
    local guarded = Log.Guard(where, fn)
    return function(...)
        if alive then return guarded(...) end
    end
end

local function onLogicTick()
    local firstNew = Catalog.Step()
    if firstNew == nil then return end   -- scan already finished
    if Catalog.IsDone() then
        ListPage.OnScanFinished()
    else
        ListPage.OnItemsAdded(firstNew)
    end
end

local function onFrame()
    Window.OnFrame()
    FloatButton.OnFrame()
end

-- No keybind API exists, so this listens to every key press.
local function onKeyDown(event)
    if event.isRepeat then return end
    local altDown = (event.modifiers & ALT_MODIFIER) ~= 0
    if altDown and event.gameKey == TOGGLE_KEY then Window.Toggle() end
end

local function reportPreviousRun()
    Log.Debug("previous run - last startup step: {}, last shutdown step: {}",
        tostring(Store.Get(Store.CRUMB_START)), tostring(Store.Get(Store.CRUMB_SHUTDOWN)))
    local off = {}
    for name, on in pairs(FEATURES) do
        if not on then off[#off + 1] = name end
    end
    if #off > 0 then Log.Info("features OFF: {}", table.concat(off, ", ")) end
end

local function subscribe()
    step("subscribe events")
    if FEATURES.scan then Event.Logic.Subscribe("RNEI_scan", handler("item scan", onLogicTick)) end
    if FEATURES.frame then Event.Draw.Subscribe("RNEI_frame", handler("frame", onFrame)) end
    if FEATURES.hotkey then Event.KeyDown.Subscribe("RNEI_key", handler("hotkey", onKeyDown)) end
    if FEATURES.ribbon then
        Event.ContentLayerReady.Subscribe("RNEI_ribbon", handler("plugins window panel", Ribbon.OnContentLayerReady))
    end
    if FEATURES.menu then
        Event.MiniMenuReady.Subscribe("RNEI_menu", handler("right-click menu", MiniMenu.OnMiniMenuReady))
    end
end

local function start()
    if prettyui == nil then
        Log.Info("PrettyUI is not loaded - install / enable the PrettyUI plugin (required dependency)")
        return
    end
    Store.Crumb(Store.CRUMB_LOAD, "starting")
    Owned.DestroyAll("leftover from previous run")
    Log.ClearSavedErrors()
    reportPreviousRun()
    Store.Crumb(Store.CRUMB_SHUTDOWN, "not run")

    step("load item ids")
    Catalog.Start()

    step("build window")
    if not Log.Try("building the window", Window.Build) then
        Log.Info("building the window failed - see RNEI_errlog; stopping here")
        return
    end
    if FloatButton.IsEnabled() then Log.Try("floating button", FloatButton.SetEnabled, true) end

    subscribe()
    step("ready")
    Log.Info("ready - Alt+R opens the item search")
end

-- Called by the client when the plugin is disabled or reloaded (must be
-- global). See the lifecycle rules at the top.
function PluginShutdown()
    alive = false
    Store.Crumb(Store.CRUMB_SHUTDOWN, "destroying PrettyUI objects")
    Owned.DestroyAll("shutdown")
    Store.Crumb(Store.CRUMB_SHUTDOWN, "done (a crash now is after our shutdown code)")
end

start()
