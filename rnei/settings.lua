-- Switches for RNEI, meant to be edited by hand.

local Settings = {}

-- More console output, and a Debug button on item pages that prints the
-- item's properties and the copies the variant filter hid.
Settings.DEBUG = false

-- Parts of the plugin that can be turned off one at a time. They were added
-- to find what made reloading (prl) crash the client; leave them on otherwise.
Settings.FEATURES = {
    scan    = true, -- Event.Logic: background work (item scan, icon / quest loading)
    frame   = true, -- Event.Draw: floating button dragging, resize settling
    hotkey  = true, -- Event.KeyDown: Alt+R opens / closes the window
    menu    = true, -- Event.MiniMenuReady: right-click "Search on RNEI"
    ribbon  = true, -- Event.ContentLayerReady: panel in the plugins window
    icons   = true, -- Sprite:SetAssociatedObject (item icons)
    uiHooks = true, -- Subscribe() hooks on our components (clicks, wheel)
}

-- Milliseconds of background work (item scan, icon and quest loading) per
-- logic tick. Lower = smoother frames but a slower scan.
Settings.BACKGROUND_MS = 4

-- Hide noted / lent / degraded / obsolete copies of items from the search
-- results (see variants.lua).
Settings.FILTER_VARIANTS = true

-- Run the storage / HTTP limits test at startup (rnei/probe.lua); results
-- are saved for tools/read_errlog.py. For the HTTP part, first run
-- "ppe RNEI httpAccess" in the console.
Settings.PROBE = false

-- Search the game's item params for an alchemy multiplier at startup
-- (rnei/paramscan.lua); results are saved for tools/read_errlog.py.
Settings.PARAM_SCAN = false

return Settings
