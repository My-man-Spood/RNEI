-- Ownership of the components RNEI creates through PrettyUI.
--
-- Components created through PrettyUI belong to PrettyUI, so the game does
-- NOT remove them when RNEI unloads: a reload left the old window alive (with
-- handlers into our unloaded code -> hang) and the new one collided with it.
-- So every PrettyUI object we create is registered with Owned.Track();
-- PluginShutdown destroys them, and startup destroys anything a previous run
-- left behind. The register lives in PrettyUI's own table, which outlives
-- our reload.
--
-- Components inside the PrettyUI window are created through PrettyUI too
-- (Owned.NewComponent), so the whole window tree has one owner. Mixed
-- ownership (our raw components inside a PrettyUI window) hung the game on
-- reload: the game's cleanup of RNEI's components and PrettyUI's Destroy of
-- the window collided.

local Store = require("rnei/store")
local Log = require("rnei/log")

local Owned = {}

local function register()
    prettyui._rneiOwned = prettyui._rneiOwned or {}
    return prettyui._rneiOwned
end

function Owned.NewComponent(constructor, parent)
    return prettyui.NewComponent(constructor, parent)
end

function Owned.Track(object, name)
    register()[name] = object
    return object
end

function Owned.DestroyAll(reason)
    local objects = register()
    for name, object in pairs(objects) do
        Store.Crumb(Store.CRUMB_LOAD, reason .. ": destroying " .. name)
        local ok, err = pcall(function() object:Destroy() end)
        Store.Crumb(Store.CRUMB_LOAD, reason .. ": destroyed " .. name)
        if not ok then Log.Info("{}: destroying {} failed: {}", reason, name, tostring(err)) end
        objects[name] = nil
    end
end

return Owned
