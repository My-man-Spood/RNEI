-- Values saved between sessions (PersistentDB), and breadcrumbs.
--
-- PersistentDB lives in the SQLite file plugins/PluginData.db, so everything
-- saved here can also be read from outside the game: tools/read_errlog.py.

local Store = {}

function Store.Get(key)
    local ok, value = pcall(function() return PersistentDB:GetString(key) end)
    if ok then return value end
    return nil
end

function Store.GetNumber(key)
    return tonumber(Store.Get(key) or "")
end

function Store.Set(key, value)
    pcall(function() PersistentDB:SetString(key, tostring(value)) end)
end

-- Breadcrumbs: some API calls crash the whole client instead of raising a
-- Lua error. Saving the current step before each risky one shows where the
-- last run stopped.
Store.CRUMB_LOAD     = "RNEI_crumb_load"
Store.CRUMB_START    = "RNEI_crumb_start"
Store.CRUMB_SHUTDOWN = "RNEI_crumb_shutdown"

function Store.Crumb(key, step)
    Store.Set(key, step)
end

-- Crash guard for a risky call: save "pending" before it and "ok" or
-- "error" after. A guard still "pending" at the next start means the call
-- crashed the client.
function Store.CrashedLastTime(guardKey)
    return Store.Get(guardKey) == "pending"
end

return Store
