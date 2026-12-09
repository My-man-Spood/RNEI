-- One-off test of the client's storage and HTTP limits, run at startup when
-- Settings.PROBE is on. The docs give no size limits for PersistentDB or
-- HTTPRequest, and a data cache needs to know them.
--
-- Results are printed and saved under RNEI_probe after every step, so a step
-- that crashes the client still leaves the earlier results (and the step it
-- was on). Read them with tools/read_errlog.py.
--
-- Each test is one background task step.
--
-- Measured on the beta client (2026-12-09):
--   * One value: 127 KB stored, 128 KB refused (SetString returns false,
--     no error, nothing stored).
--   * Total: 40 x 127 KB (~5 MB) stored with no refusal; higher untested.
--   * SetStructuredData keeps numbers as 32-bit floats (0.1 -> 0.10000000149,
--     2147483647 -> 2147483648.0). Strings and SetInt are exact.
--   * HTTPRequest:Get without httpAccess raises "This plugin doesn't have
--     the required httpAccess permission for this function".

local Store = require("rnei/store")
local Log = require("rnei/log")
local Tasks = require("rnei/tasks")

local Probe = {}

local RESULT_KEY = "RNEI_probe"
local TEST_KEY   = "RNEI_probe_data"
local KB = 1024
local MAX_KEYS = 40          -- keys of the largest size, for the total-size test
local PRICES_PATH = "w/Module:GEPrices/data.json?action=raw"
local USER_AGENT = "RNEI/0.1 (RuneScape plugin; storage/HTTP probe)"

local clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or function() return 0 end

local lines = {}
local probeStartedAt = clock()

local function report(message, ...)
    local text = select("#", ...) > 0 and formatStr(message, ...) or message
    lines[#lines + 1] = text
    Log.Info("probe: " .. text)
    Store.Set(RESULT_KEY, table.concat(lines, "\n"))
end

local function ms(seconds) return formatStr("{} ms", math.floor(seconds * 1000 + 0.5)) end

-- Tries to store `size` bytes under `key`. Returns true if it came back intact.
local function tryStore(key, size)
    local data = string.rep("0123456789abcdef", size // 16)
    local okSet, setResult = pcall(function() return PersistentDB:SetString(key, data) end)
    local okGet, back = pcall(function() return PersistentDB:GetString(key) end)
    return okSet and setResult == true and okGet and back == data
end

-- Binary search for the largest single value that is stored (1 KB steps).
local function findValueLimit()
    local low, high = 100, 1024   -- KB: 100 KB was stored, 1 MB was not
    while high - low > 1 do
        local mid = (low + high) // 2
        if tryStore(TEST_KEY, mid * KB) then low = mid else high = mid end
    end
    pcall(function() PersistentDB:Delete(TEST_KEY) end)
    report("value limit: {} KB stored, {} KB refused", low, high)
    return low
end

-- Stores many values of the largest size, to find a total per plugin.
local function findTotalLimit(valueKB)
    local stored = 0
    for i = 1, MAX_KEYS do
        if not tryStore(TEST_KEY .. i, valueKB * KB) then break end
        stored = i
    end
    report("total: {} values of {} KB stored ({} KB){}", stored, valueKB, stored * valueKB,
        stored == MAX_KEYS and " - no limit reached" or " - the next one was refused")
    for i = 1, stored do pcall(function() PersistentDB:Delete(TEST_KEY .. i) end) end
end

-- How exactly numbers survive a structured-data round trip.
local function testNumbers()
    local sample = { small = 123456, big = 2147483647, huge = 9007199254740993, frac = 0.1, str = "2147483647" }
    pcall(function() PersistentDB:SetStructuredData(TEST_KEY, sample) end)
    local okGet, back = pcall(function() return PersistentDB:GetStructuredData(TEST_KEY) end)
    if okGet and type(back) == "table" then
        report("numbers: small={} big={} huge={} frac={} str={} (math.type big={})",
            tostring(back.small), tostring(back.big), tostring(back.huge), tostring(back.frac),
            tostring(back.str), tostring(math.type(back.big)))
    end
    -- the typed setters, for comparison
    pcall(function() PersistentDB:SetInt(TEST_KEY, 2147483647) end)
    report("numbers: SetInt(2147483647) -> GetInt {}", tostring(select(2, pcall(function() return PersistentDB:GetInt(TEST_KEY) end))))
    pcall(function() PersistentDB:Delete(TEST_KEY) end)
end

-- A table like the cache would hold: arrays, nested tables, mixed values.
local function testStructuredData()
    local sample = {
        built = 1796788099,
        items = { { id = 4151, name = "Abyssal whip", price = 123456 }, { id = 556, name = "Air rune" } },
        flags = { members = true, ratio = 0.5 },
        list = { 10, 20, 30 },
    }
    local okSet, setResult = pcall(function() return PersistentDB:SetStructuredData(TEST_KEY, sample) end)
    local okGet, back = pcall(function() return PersistentDB:GetStructuredData(TEST_KEY) end)
    if not (okSet and okGet and type(back) == "table") then
        report("structured: set {} ({}), get {} ({})", okSet and "ok" or "ERROR", tostring(setResult),
            okGet and "ok" or "ERROR", tostring(back))
    else
        local item = back.items and back.items[1] or {}
        report("structured: ok - built={}, items[1].name={}, items[2].price={}, flags.members={}, ratio={}, list[3]={}",
            tostring(back.built), tostring(item.name), tostring(back.items and back.items[2] and back.items[2].price),
            tostring(back.flags and back.flags.members), tostring(back.flags and back.flags.ratio),
            tostring(back.list and back.list[3]))
    end
    pcall(function() PersistentDB:Delete(TEST_KEY) end)
end

-- Fetches the wiki's GE price file. Needs httpAccess (console: ppe RNEI httpAccess).
-- Reports each part of the permission check, so a "no" says which part.
local function checkPermission()
    local perm = PluginPermissions and PluginPermissions.httpAccess
    report("http: Plugin={} HasPermission={} PluginPermissions={} httpAccess={}",
        type(Plugin), Plugin and type(Plugin.HasPermission) or "-", type(PluginPermissions), tostring(perm))
    if Plugin and Plugin.urls then
        local names = {}
        for k, v in pairs(Plugin.urls) do names[#names + 1] = tostring(k) .. "=" .. tostring(v) end
        report("http: Plugin.urls: {}", #names > 0 and table.concat(names, ", ") or "(empty)")
    else
        report("http: Plugin.urls is nil")
    end
    if not (Plugin and Plugin.HasPermission and perm ~= nil) then return false end
    local ok, has = pcall(Plugin.HasPermission, perm)
    report("http: Plugin.HasPermission(httpAccess) -> {}", ok and tostring(has) or ("ERROR " .. tostring(has)))
    return ok and has == true
end

local function testHttp()
    if not checkPermission() then
        report("http: no httpAccess permission - run  ppe RNEI httpAccess  in the console, then reload")
        report("http: trying the request anyway, to see the client's own error")
    end
    local base = Plugin.urls and Plugin.urls.wiki
    if base == nil then
        report("http: Plugin.urls.wiki missing - check \"urls\" in plugin.json")
        return
    end

    local started = clock()
    local request = HTTPRequest.new(base, PRICES_PATH)
    local okHeader, headerErr = pcall(function() request:AddHeader("User-Agent", USER_AGENT) end)
    if not okHeader then report("http: AddHeader(User-Agent) failed: {}", tostring(headerErr)) end
    report("http: GET {} started", tostring(request.url or PRICES_PATH))

    request:Get(Log.Guard("probe http", function(r)
        local data = r.data or ""
        report("http: finished after {} - successful={} failed={} timedOut={} cancelled={} code={} errorCode={} errorInfo={}",
            ms(clock() - started), tostring(r.successful), tostring(r.failed), tostring(r.timedOut),
            tostring(r.cancelled), tostring(r.responseCode), tostring(r.errorCode), tostring(r.errorInfo))
        report("http: {} bytes (downloadedBytes={}, total={}), starts with: {}",
            #data, tostring(r.downloadedBytes), tostring(r.downloadTotalBytes), data:sub(1, 80))
    end))
end

-- Checks the permission about once a second for 30 minutes, without a
-- reload: shows whether "ppe RNEI httpAccess" works on a running plugin
-- (prl may reset it). Retries the download once when it turns on.
local POLL_SECONDS, POLL_FOR_SECONDS = 1, 1800
local function watchPermission()
    local startedAt, nextCheck, last = clock(), 0, nil
    local ok, err = pcall(function()
        Event.Logic.Subscribe("RNEI_probe_poll", Log.Guard("probe poll", function()
            local now = clock()
            if now < nextCheck or now - startedAt > POLL_FOR_SECONDS then return end
            nextCheck = now + POLL_SECONDS
            local okHas, has = pcall(Plugin.HasPermission, PluginPermissions.httpAccess)
            has = okHas and has == true
            if has ~= last then
                report("poll: httpAccess is now {} ({} s after start)", tostring(has), math.floor(now - startedAt))
                if has and last == false then testHttp() end
                last = has
            end
        end))
    end)
    if not ok then report("could not start the permission poll: {}", tostring(err)) end
end

function Probe.Start()
    probeStartedAt = clock()
    watchPermission()
    lines = {}
    report("probe started")
    -- Shows whether ppe / ppd reach the plugin while it is running.
    local okSub, subErr = pcall(function()
        Event.OptionalPermissionChanged.Subscribe("RNEI_probe_perm", Log.Guard("probe permission", function(e)
            local okHas, has = pcall(Plugin.HasPermission, PluginPermissions.httpAccess)
            report("permission changed: {} -> {} (HasPermission now says {}, {} s after start)",
                tostring(e.permissionName), tostring(e.enabled), okHas and tostring(has) or "ERROR",
                math.floor(clock() - probeStartedAt))
            -- try the download whatever HasPermission says
            if e.enabled and tostring(e.permissionName) == "httpAccess" then testHttp() end
        end))
    end)
    if not okSub then report("could not subscribe to OptionalPermissionChanged: {}", tostring(subErr)) end
    local valueKB
    local steps = {
        function() valueKB = findValueLimit() end,
        function() findTotalLimit(valueKB) end,
        testStructuredData,
        testNumbers,
    }
    steps[#steps + 1] = testHttp

    local i = 0
    Tasks.Start("probe", function()
        i = i + 1
        steps[i]()
        return i >= #steps
    end)
end

return Probe
