-- Options the player changes on the settings page, saved between sessions
-- (PersistentDB, one key each: RNEI_pref_<name>). Settings.lua holds the
-- switches meant for editing by hand; these are the ones with a UI.

local Store = require("rnei/store")

local Prefs = {}

-- name -> default
local DEFAULTS = {
    hideUncraftableCounts = true,   -- search: hide doses / charges without a recipe (searchfilters.lua)
}

local values = {}      -- name -> current value, read once
local listeners = {}   -- functions called as fn(name, value) after a change

local function key(name) return "RNEI_pref_" .. name end

function Prefs.Get(name)
    if values[name] == nil then
        local saved = Store.Get(key(name))
        if saved == "true" then values[name] = true
        elseif saved == "false" then values[name] = false
        else values[name] = DEFAULTS[name] end
    end
    return values[name]
end

function Prefs.Set(name, value)
    if Prefs.Get(name) == value then return end
    values[name] = value
    Store.Set(key(name), tostring(value))
    for _, listener in ipairs(listeners) do listener(name, value) end
end

-- fn(name, value) runs after any option changes.
function Prefs.OnChange(fn)
    listeners[#listeners + 1] = fn
end

return Prefs
