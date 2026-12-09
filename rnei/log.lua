-- Console output and the saved error log.
--
-- Every caught error is printed once and saved with its stack trace under
-- RNEI_errlog (read it with tools/read_errlog.py), so long error floods don't
-- need screenshots. Repeats of an error are counted, not printed again.

local Settings = require("rnei/settings")
local Store = require("rnei/store")

local Log = {}

local ERRLOG_KEY       = "RNEI_errlog"
local MAX_SAVED_ERRORS = 40     -- distinct errors kept in the saved log
local MAX_SAVED_CHARS  = 3000   -- per error (stack traces can be long)
local RESAVE_EVERY     = 500    -- re-save a repeated error's count this often

local errors = {}        -- text -> { text=, count= }
local errorOrder = {}    -- the same entries, oldest first

-- Log.Info("loaded {} recipes", n): formatStr is only used when there are
-- arguments, so messages containing "{}" print unchanged.
local function format(message, ...)
    if select("#", ...) == 0 then return tostring(message) end
    return formatStr(message, ...)
end

function Log.Info(message, ...)
    print("[RNEI] " .. format(message, ...))
end

function Log.Debug(message, ...)
    if Settings.DEBUG then Log.Info(message, ...) end
end

local function saveErrors()
    local parts = {}
    for i = 1, math.min(#errorOrder, MAX_SAVED_ERRORS) do
        local e = errorOrder[i]
        parts[#parts + 1] = formatStr("=== x{} {}", e.count, e.text:sub(1, MAX_SAVED_CHARS))
    end
    Store.Set(ERRLOG_KEY, table.concat(parts, "\n"))
end

function Log.Error(where, message)
    local text = where .. ": " .. tostring(message)
    local e = errors[text]
    if e then
        e.count = e.count + 1
        if e.count % RESAVE_EVERY ~= 0 then return end
    else
        e = { text = text, count = 1 }
        errors[text] = e
        errorOrder[#errorOrder + 1] = e
        print("[RNEI] " .. text:match("^[^\n]*"))   -- first line; the trace is saved
    end
    saveErrors()
end

function Log.ClearSavedErrors()
    Store.Set(ERRLOG_KEY, "")
end

local function withTraceback(err)
    local ok, trace = pcall(debug.traceback, tostring(err), 2)
    return ok and trace or tostring(err)
end

-- Calls fn(...), logging any error under `where`. Returns true on success.
function Log.Try(where, fn, ...)
    local ok, err = xpcall(fn, withTraceback, ...)
    if not ok then Log.Error(where, err) end
    return ok
end

-- Wraps fn so its errors are logged instead of raised. Return values are
-- passed through.
function Log.Guard(where, fn)
    return function(...)
        local result = table.pack(xpcall(fn, withTraceback, ...))
        if not result[1] then
            Log.Error(where, result[2])
            return
        end
        return table.unpack(result, 2, result.n)
    end
end

return Log
