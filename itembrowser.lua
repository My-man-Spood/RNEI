-- RNEI item browser
-- A window with a search box and a scrollable grid of item tiles (icon + name).
--
-- How it works:
--   * The API has no "list all items" call, so we probe config.Obj.FromID(id)
--     for increasing ids in small batches every logic tick (so the game never
--     freezes), stopping after a long run of missing ids.
--   * The grid is "virtual": a fixed pool of COLS*ROWS tiles is created once,
--     and scrolling just re-assigns which items those tiles display. This avoids
--     component-count limits and undocumented scroll containers.

local Browser = {}
local RecipeDB = require("recipedb")
-- PrettyUI (plugin.json requiredDependencies) is loaded first and exposed as
-- the global `prettyui`. Docs: https://prettyui.j3.gg/ (installed: 1.3.3)
local PUI = prettyui
if PUI == nil then
    print("[RNEI] PrettyUI is not loaded - install / enable the PrettyUI plugin (required dependency)")
end

-- Components created through PrettyUI belong to PrettyUI, so the game does
-- NOT remove them when RNEI unloads: a reload left the old window alive (with
-- handlers into our unloaded code -> hang) and the new one collided with it.
-- Every PrettyUI object we create is registered here; PluginShutdown destroys
-- them, and startup destroys anything a previous run left behind. The list
-- lives in PrettyUI's table, which outlives our reload.
-- Components inside the PrettyUI window are created THROUGH PrettyUI too, so
-- the whole window tree has one owner. Mixed ownership (our raw components
-- inside a PrettyUI window) hung the game on reload: the game's cleanup of
-- RNEI's components and PrettyUI's Destroy of the window collided.
local function newComp(ctor, parent)
    if PUI and PUI.NewComponent then return PUI.NewComponent(ctor, parent) end
    return ctor.new(parent)
end

-- breadcrumbs for reload problems (read with tools/read_errlog.py)
local function loadCrumb(step)
    pcall(function() PersistentDB:SetString("RNEI_crumb_load", step) end)
end
loadCrumb("module loading")

local function puiOwned()
    if PUI == nil then return {} end
    PUI._rneiOwned = PUI._rneiOwned or {}
    return PUI._rneiOwned
end
local function puiTrack(obj, name)
    puiOwned()[name] = obj
    return obj
end
local function puiDestroyAll(why)
    local owned = puiOwned()
    for name, obj in pairs(owned) do
        loadCrumb(why .. ": destroying " .. name)
        local ok, err = pcall(function() obj:Destroy() end)
        loadCrumb(why .. ": destroyed " .. name)
        if not ok then print("[RNEI] " .. why .. ": destroying " .. name .. " failed: " .. tostring(err)) end
        owned[name] = nil
    end
end
puiDestroyAll("leftover from previous run")
loadCrumb("module loaded, leftovers cleared")
local SourceDB = require("sourcedb")

-- Debug switches: turn parts off to find what makes reloading (prl) crash.
local FEATURES = {
    scan     = true,   -- Event.Logic: background item scan
    drag     = true,   -- Event.Draw: window dragging
    hotkey   = true,   -- Event.KeyDown: Alt+R toggle
    menu     = true,   -- Event.MiniMenuReady: right-click "Search on RNEI"
    icons    = true,   -- Sprite:SetAssociatedObject on tiles
    uiHooks  = true,   -- Subscribe() hooks on the window's components
    ribbon   = true,   -- Event.ContentLayerReady: content for the ribbon button
}

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
local COLS, ROWS     = 5, 4        -- current grid size (changes with window size)
local MAX_COLS, MAX_ROWS = 10, 8   -- tile pool size (largest grid)
local TILE_W, TILE_H = 88, 108     -- tall enough for 3 lines of name
local GAP            = 6
local PAD            = 8
local ICON_W, ICON_H = 36, 32
local NAME_CHARS     = 13          -- per line; set from the tile font below

local SCAN_PER_TICK  = 1500        -- ids probed per logic tick (50 ticks/sec)
local MAX_MISSES     = 5000        -- stop after this many consecutive empty ids
local MAX_ID         = 250000      -- hard safety cap

local FONT           = id.Font.MUSEO_SANS_15PT_REGULAR

local GRID_X  = PAD
local GRID_Y  = 70
-- The list/details page layers start below the title bar so they never
-- overlap it (overlapping broke the native drag). Children of those layers
-- subtract VIEW_Y from window-relative y positions.
local VIEW_Y  = 26   -- = title bar height
local GRID_W  = COLS * TILE_W + (COLS - 1) * GAP
local GRID_H  = ROWS * TILE_H + (ROWS - 1) * GAP
local WIN_W   = PAD + GRID_W + PAD    -- default size
local WIN_H   = GRID_Y + GRID_H + 32
local MIN_W, MIN_H = 400, 380         -- outer window size limits
-- PrettyUI window frame: 8 px borders, 32 px title bar. Our layout code uses
-- winW = content width and winH = content height + VIEW_Y (the pages used to
-- sit VIEW_Y below our own title bar, and their maths still assumes that).
local FRAME_W, FRAME_H = 16, 40
local winW, winH = WIN_W, WIN_H      -- current size (resizable)
local CHAR_W  = 7.3                  -- approx. px per character of FONT

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local allItems  = {}   -- { {id=, name=, lname=}, ... } in id order
local nameIndex = {}   -- lowercased name -> first item with that name
local hiddenByName = {} -- lowercased name -> { {id=, reason=}, ... } filtered variants
local results   = {}   -- subset of allItems matching the query
local query     = ""
local scrollRow = 0    -- index of the first visible row
local tileW = TILE_W    -- current tile width; TILE_W is the minimum
local scan      = { nextId = 0, misses = 0, done = false }
local tiles     = {}
local ui_       = {}   -- top-level components

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
-- Error log: every error caught below is also saved (with a stack trace) in
-- PersistentDB under RNEI_errlog, which lives in the SQLite file
-- plugins/PluginData.db - readable from outside the game, so long error
-- floods don't need screenshots. Repeats are counted, not re-printed.
local errSeen, errOrder = {}, {}
local function traceback(err)
    local ok, tb = pcall(function() return debug.traceback(tostring(err), 2) end)
    return ok and tb or tostring(err)
end
local function logError(where, msg)
    local key = where .. ": " .. msg
    local e = errSeen[key]
    if e then
        e.count = e.count + 1
        if e.count % 500 ~= 0 then return end   -- refresh the saved count now and then
    else
        e = { text = key, count = 1 }
        errSeen[key] = e
        errOrder[#errOrder + 1] = e
        print("[RNEI] " .. where .. ": " .. (msg:match("^[^\n]*") or msg))
    end
    local parts = {}
    for i = 1, math.min(#errOrder, 40) do
        local x = errOrder[i]
        parts[#parts + 1] = formatStr("=== x{} {}", x.count, x.text:sub(1, 3000))
    end
    pcall(function() PersistentDB:SetString("RNEI_errlog", table.concat(parts, "\n")) end)
end
pcall(function() PersistentDB:SetString("RNEI_errlog", "") end)   -- fresh log each start

local function safe(fn, ...)
    local ok, err = xpcall(fn, traceback, ...)
    if not ok then logError("error", tostring(err)) end
    return ok
end

-- Tile names: a smaller font if the client has one (only the 15pt font is
-- documented), up to two lines, and cut in the middle so endings like
-- "(+3)" or "(t)" stay visible.
local TILE_FONT, TILE_CHARS_PER_LINE = FONT, 13
local USE_SMALL_TILE_FONT = true   -- set false to force the documented 15pt font
do
    -- Only accept a font that is actually listed in id.Font: reading an
    -- unknown name may still return a value, and text with an invalid font
    -- is invisible (that's what happened on the first try).
    local listed = {}
    local okList = pcall(function()
        for k, v in pairs(id.Font) do listed[tostring(k)] = v end
    end)
    local names = {}
    for k in pairs(listed) do if k:find("PT") then names[#names + 1] = k end end
    table.sort(names)
    print(formatStr("[RNEI] fonts listed: {} (iterable={}): {}", #names, tostring(okList),
        table.concat(names, ", ")))
    local candidates = {
        { "MUSEO_SANS_12PT_REGULAR", 16 }, { "MUSEO_SANS_13PT_REGULAR", 15 },
        { "MUSEO_SANS_11PT_REGULAR", 17 }, { "MUSEO_SANS_14PT_REGULAR", 14 },
    }
    if USE_SMALL_TILE_FONT then
        for _, c in ipairs(candidates) do
            if listed[c[1]] ~= nil then
                TILE_FONT, TILE_CHARS_PER_LINE = listed[c[1]], c[2]
                break
            end
        end
    end
    print("[RNEI] tile font: " .. (TILE_FONT == FONT and "MUSEO_SANS_15PT_REGULAR (default)" or tostring(TILE_FONT)))
end
local USE_TWO_LINES = true   -- set false if tile names misbehave with maxLines
-- The client wraps names at spaces and adds its own "..." when the last line
-- is full, which hid endings like "(g)" / "+ 5" with 2 lines. 3 lines fits
-- nearly every name; our own cut (which keeps "(...)" endings) only kicks in
-- for very long names.
local TILE_LINES = 3

-- Centre a Text horizontally. ui.Text has an `alignHorizontal` property, but
-- the docs don't say which enum it takes, so try the likely ones and remember
-- the first that the client accepts.
local centreValue = nil   -- nil = not probed yet, false = none worked
local function centreText(t)
    if centreValue == nil then
        centreValue = false
        local enums = {}
        pcall(function()
            for k in pairs(ui) do
                local n = tostring(k)
                if n:find("Align") then enums[#enums + 1] = n end
            end
        end)
        table.sort(enums)
        print("[RNEI] alignment enums: " .. table.concat(enums, ", "))
        local tries = {
            { "TextAlignHorizontal", "CENTRE" }, { "TextAlignHorizontal", "CENTER" },
            { "HorizontalAlignment", "CENTRE" }, { "HorizontalAlignment", "CENTER" },
            { "AlignHorizontal", "CENTRE" }, { "AlignHorizontal", "CENTER" },
            { "TextHorizontalAlignment", "CENTRE" }, { "TextHorizontalAlignment", "CENTER" },
            { "HorizontalAlign", "CENTRE" }, { "HorizontalAlign", "CENTER" },
            { "AlignMode", "CENTRE" },
        }
        -- also any other *Align* enum with a CENTRE / CENTER / MIDDLE member
        for _, e in ipairs(enums) do
            for _, m in ipairs({ "CENTRE", "CENTER", "MIDDLE" }) do tries[#tries + 1] = { e, m } end
        end
        for _, tr in ipairs(tries) do
            local okV, v = pcall(function() return ui[tr[1]][tr[2]] end)
            if okV and v ~= nil and pcall(function() t.alignHorizontal = v end) then
                centreValue = v
                print("[RNEI] text centring: alignHorizontal = ui." .. tr[1] .. "." .. tr[2])
                return
            end
        end
        print("[RNEI] text centring: no value accepted for alignHorizontal")
        return
    end
    if centreValue then pcall(function() t.alignHorizontal = centreValue end) end
end

local function middleTruncate(s, n)
    if #s <= n then return s end
    -- keep a trailing "(...)" such as "(+3)", "(g)", "(t)" whole
    local suffix = s:match("%s*%b()$")
    if not suffix or #suffix > math.floor(n / 2) then
        suffix = s:sub(-math.min(6, math.floor(n / 3)))
    end
    local head = s:sub(1, #s - #suffix):gsub("%s+$", "")
    return head:sub(1, n - #suffix - 2):gsub("%s+$", "") .. ".." .. suffix
end

local function truncate(s, n)
    if #s <= n then return s end
    return s:sub(1, n - 2) .. ".."
end

local function lookupItem(objId)
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then return nil end
    local okName, name = pcall(function() return obj.name end)
    if not okName or type(name) ~= "string" or name == "" or name == "null" then
        return nil
    end
    return { id = objId, name = name, lname = name:lower() }
end

local function matches(item)
    if query == "" then return false end   -- empty search: show the hint instead
    if item.lname:find(query, 1, true) then return true end
    -- typing a number also matches the item id
    return tostring(item.id) == query
end

local function totalRows()
    return math.max(1, math.ceil(#results / COLS))
end

-- The grid pages: scrollRow is always a whole page (a multiple of ROWS).
local function pageCount()
    return math.max(1, math.ceil(#results / (COLS * ROWS)))
end
local function currentPage()   -- 0-based
    return math.floor(scrollRow / ROWS)
end

local function maxScrollRow()
    return (pageCount() - 1) * ROWS
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------
local function updateStatus()
    local first = scrollRow * COLS + 1
    local last  = math.min(#results, first + COLS * ROWS - 1)
    local txt
    if ui_.hint then ui_.hint.hidden = query ~= "" end
    if query == "" then
        txt = formatStr("{} items", #allItems)
    elseif #results == 0 then
        txt = "No matches"
    else
        txt = formatStr("{}-{} of {}", first, last, #results)
    end
    if not scan.done then
        txt = txt .. formatStr("   (scanning... {} items found)", #allItems)
    end
    ui_.status.content = txt
    if ui_.updatePager then ui_.updatePager() end
end

---------------------------------------------------------------------------
-- Crash guard: some API calls can crash the whole client instead of raising a
-- Lua error. Before a risky step we store "pending" in PersistentDB and set it
-- to "ok" afterwards. If a step is still "pending" at the next start, it
-- crashed last time, so we skip it and say so.
---------------------------------------------------------------------------
local function dbGet(key)
    local ok, v = pcall(function() return PersistentDB:GetString(key) end)
    if ok then return v end
    return nil
end

local function dbSet(key, value)
    pcall(function() PersistentDB:SetString(key, value) end)
end

local function guardCrashedLastTime(key, what)
    if dbGet(key) == "pending" then
        print("[RNEI] " .. what .. " crashed the game last time - disabled. "
            .. "Run this in Lua to retry: PersistentDB:Delete('" .. key .. "')")
        return true
    end
    return false
end

-- SetAssociatedObject(objectID : Int, quantity : Uint64?). Passing a quantity
-- was rejected ("no matching function call"), so we pass only the id.
local GUARD_ICON = "RNEI_guard_icon"
local iconState  = "untested"   -- untested | ok | off

local function setIcon(sprite, objId)
    if iconState == "off" or not FEATURES.icons then return end
    if iconState == "untested" then
        dbSet(GUARD_ICON, "pending")
        local ok, err = pcall(function() sprite:SetAssociatedObject(objId) end)
        if ok then
            iconState = "ok"
            dbSet(GUARD_ICON, "ok")
        else
            iconState = "off"
            dbSet(GUARD_ICON, "error")
            print("[RNEI] Could not set item icons: " .. tostring(err))
        end
        return
    end
    pcall(function() sprite:SetAssociatedObject(objId) end)
end

local function render()
    scrollRow = math.floor(scrollRow / ROWS) * ROWS
    scrollRow = math.max(0, math.min(scrollRow, maxScrollRow()))
    local base = scrollRow * COLS
    local shown = COLS * ROWS
    for i, tile in ipairs(tiles) do
        local item = (i <= shown) and results[base + i] or nil
        tile.item = item
        if item then
            tile.layer.hidden = false
            -- word wrapping wastes some room per line, hence the margin
            local perLine = math.floor(TILE_CHARS_PER_LINE * tileW / TILE_W)
            tile.name.content = middleTruncate(item.name, perLine * TILE_LINES - 8)
            setIcon(tile.icon, item.id)
        else
            tile.layer.hidden = true
        end
    end
    updateStatus()
end

local function goToPage(page)
    local before = scrollRow
    scrollRow = math.max(0, math.min(page * ROWS, maxScrollRow()))
    if scrollRow ~= before then render() end
end

-- one wheel notch / arrow press = one page
local function scrollBy(pages)
    goToPage(currentPage() + pages)
end

local function refilter()
    results = {}
    for _, item in ipairs(allItems) do
        if matches(item) then results[#results + 1] = item end
    end
    scrollRow = 0
    render()
end

---------------------------------------------------------------------------
-- Building the window
---------------------------------------------------------------------------
local function onScrollWheel(_, delta)
    if ui_.view ~= "list" then return end
    if delta == nil or delta == 0 then return end
    scrollBy(delta > 0 and 1 or -1)
end

-- Stop clicks on our UI from also reaching the game world behind it.
-- `clickthrough` (ui.Component, Bool): "Controls whether mouse interactions on
-- this component block interactions on components below it." The default and
-- whether children inherit it are undocumented, so set it on everything.
local function block(c)
    pcall(function() c.clickthrough = false end)
    return c
end

-- Component hook subscription, switchable via FEATURES.uiHooks.
local function hook(c, hookId, fn)
    if not FEATURES.uiHooks then return end
    c:Subscribe(hookId, function(...)
        local res = table.pack(xpcall(fn, traceback, ...))
        if not res[1] then logError("ui hook", tostring(res[2])); return end
        return table.unpack(res, 2, res.n)
    end)
end

-- Tiles stretch to fill the grid width (tileW, see layoutList).
local function placeTile(tile, index)
    local col = (index - 1) % COLS
    local row = math.floor((index - 1) / COLS)
    tile.layer:SetPos(GRID_X + col * (tileW + GAP), GRID_Y - VIEW_Y + row * (TILE_H + GAP))
    if tile.w ~= tileW then
        tile.w = tileW
        tile.layer:SetSize(tileW, TILE_H)
        tile.icon:SetPos(math.floor((tileW - ICON_W) / 2), 8)
        tile.name:SetSize(tileW - 6, TILE_H - ICON_H - 12)
    end
end

local function buildTile(parent, index)
    local tile = {}
    tile.layer = newComp(ui.Layer, parent)
    tile.layer:SetSize(TILE_W, TILE_H)

    tile.bg = newComp(ui.Rectangle, tile.layer)
    tile.bg:SetPos(0, 0)
    tile.bg:SetSize(0, 0, 1.0, 1.0)
    tile.bg.colour = Vector4.new(0.0, 0.0, 0.0, 0.35)
    tile.bg.fill = true

    tile.icon = newComp(ui.Sprite, tile.layer)
    tile.icon:SetPos(math.floor((TILE_W - ICON_W) / 2), 8)
    tile.icon:SetSize(ICON_W, ICON_H)
    pcall(function()
        tile.icon.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.NEVER
    end)

    tile.name = newComp(ui.Text, tile.layer)
    tile.name.font = TILE_FONT
    tile.name:SetPos(3, ICON_H + 10)   -- width tileW - 6: centred in the tile
    tile.name:SetSize(TILE_W - 6, TILE_H - ICON_H - 12)
    tile.name.content = ""
    centreText(tile.name)
    if USE_TWO_LINES then
        local okLines = pcall(function() tile.name.maxLines = TILE_LINES end)
        if not okLines then TILE_LINES = 1 end
    else
        TILE_LINES = 1
    end

    hook(tile.layer, ui.Hook.ONSCROLLWHEEL, onScrollWheel)
    hook(tile.layer, ui.Hook.ONCLICK, function()
        if tile.item then Browser.OpenDetails(tile.item) end
    end)

    block(tile.layer); block(tile.bg); block(tile.icon); block(tile.name)
    tile.layer.hidden = true
    return tile
end

---------------------------------------------------------------------------
-- Show / hide / drag
---------------------------------------------------------------------------
local TITLE_H = VIEW_Y

-- Dragging
-- Mouse down = ONCLICK, mouse up = ONRELEASE on the component that was
-- pressed. But the client also sends ONRELEASE as soon as the cursor leaves
-- the pressed component while the button is still held, and there is no
-- global mouse-button state API ("TODO" in the docs). So the drag handle is a
-- separate transparent layer on the game screen (not inside the window, whose
-- bounds clip its children): normally it sits exactly over the title bar;
-- while dragging it covers the whole screen and is in front of everything,
-- so the cursor can't leave it and its ONRELEASE means a real mouse up.
local drag = nil   -- { mx, my, wx, wy, frames } while dragging
local FLOAT_W, FLOAT_H = 56, 28   -- floating "RNEI" button
local FLOAT_CLICK_PX = 4          -- moved less than this = a click, not a drag
local DEBUG_DRAG = false  -- print drag events to the console

local function dragLog(what)
    if DEBUG_DRAG then print("[RNEI] drag: " .. what) end
end

local function mousePos()
    local ok, v = pcall(Mouse.GetPosition)
    if ok and v then return v.x, v.y end
    return nil
end

-- Screen-level handles kept over parts of the window (or full screen while
-- dragging): ui_.handle over the title bar (move), ui_.grip over the
-- bottom-right corner (resize).
local GRIP = 18
local handleAt = {}
local function syncHandle()
    local w = ui_.win
    if not w then return end
    pcall(function()
        for _, k in ipairs({ "handle", "grip" }) do
            local h = ui_[k]
            if h and h.hidden ~= w.hidden then h.hidden = w.hidden end
        end
        if drag then return end
        local x, y = w.x, w.y
        local at = handleAt
        if at.x ~= x or at.y ~= y or at.w ~= winW or at.h ~= winH or at.full then
            if ui_.handle then
                ui_.handle:SetPos(x, y)
                ui_.handle:SetSize(ui_.barW, TITLE_H)
            end
            if ui_.grip then
                ui_.grip:SetPos(x + winW - GRIP, y + winH - GRIP)
                ui_.grip:SetSize(GRIP, GRIP)
            end
            handleAt = { x = x, y = y, w = winW, h = winH }
        end
    end)
end

local function setHandleFullscreen(h)
    if not h then return end
    pcall(function()
        h:SetPos(0, 0)
        h:SetSize(0, 0, 1.0, 1.0)
        h:MoveToFront()
    end)
    handleAt = { full = true }
end

function Browser.Show()
    if ui_.pwin then pcall(function() ui_.pwin:Show() end) end
end

function Browser.Hide()
    -- Close() hides it (destroyOnClose is off) - same as the title bar X
    if ui_.pwin then pcall(function() ui_.pwin:Close() end) end
end

function Browser.Toggle()
    if not ui_.win then return end
    if ui_.win.hidden then Browser.Show() else Browser.Hide() end
end

-- mode: "move" (title bar) or "resize" (bottom-right grip)
local function startDrag(source, mode)
    if drag then return end
    if mode == "float" then
        if not ui_.float then return end
        local mx, my = mousePos()
        if not mx then return end
        drag = { mx = mx, my = my, wx = ui_.float.x, wy = ui_.float.y, frames = 0, mode = "float" }
        setHandleFullscreen(ui_.floatGrip)
        return
    end
    if not ui_.win then return end
    local mx, my = mousePos()
    if not mx then dragLog("no mouse position"); return end
    drag = { mx = mx, my = my, wx = ui_.win.x, wy = ui_.win.y,
             ww = winW, wh = winH, frames = 0, mode = mode or "move" }
    setHandleFullscreen(drag.mode == "resize" and ui_.grip or ui_.handle)
    dragLog("start (" .. source .. ", " .. drag.mode .. ")")
end

local function stopDrag(source)
    if not drag then return end
    dragLog("stop (" .. tostring(source) .. ")")
    local wasResize = drag.mode == "resize"
    local wasFloat = drag.mode == "float"
    local floatClick = false
    if wasFloat then
        local mx, my = mousePos()
        floatClick = mx == nil or (math.abs(mx - drag.mx) < FLOAT_CLICK_PX
                                   and math.abs(my - drag.my) < FLOAT_CLICK_PX)
        if floatClick and ui_.float then ui_.float:SetPos(drag.wx, drag.wy) end
    end
    drag = nil
    if wasResize and Browser.ResizeDone then Browser.ResizeDone() end
    if wasFloat and Browser.FloatMoved then Browser.FloatMoved() end
    if floatClick then Browser.Toggle() end
    syncHandle()
end

local function onDrawFrame()
    if ui_.resizeSettle then
        ui_.resizeSettle = ui_.resizeSettle - 1
        if ui_.resizeSettle <= 0 then
            ui_.resizeSettle = nil
            if Browser.ResizeDone then Browser.ResizeDone() end
        end
    end
    if not drag then return end
    drag.frames = drag.frames + 1
    local mx, my = mousePos()
    if not mx then return end
    if drag.mode == "float" then
        local x = math.floor(drag.wx + (mx - drag.mx))
        local y = math.floor(drag.wy + (my - drag.my))
        pcall(function()
            local root = ui_.root
            if root.width and root.width > 0 then x = math.max(0, math.min(x, root.width - FLOAT_W)) end
            if root.height and root.height > 0 then y = math.max(0, math.min(y, root.height - FLOAT_H)) end
        end)
        ui_.float:SetPos(x, y)
        return
    end
    if drag.mode == "resize" then
        local root = ui_.root
        local maxW, maxH = 4000, 4000
        pcall(function()
            if root.width and root.width > 0 then maxW = root.width - drag.wx end
            if root.height and root.height > 0 then maxH = root.height - drag.wy end
        end)
        local w = math.floor(math.max(MIN_W, math.min(maxW, drag.ww + (mx - drag.mx))))
        local h = math.floor(math.max(MIN_H, math.min(maxH, drag.wh + (my - drag.my))))
        if (w ~= winW or h ~= winH) and Browser.SetSize then Browser.SetSize(w, h) end
        return
    end
    local x = math.floor(drag.wx + (mx - drag.mx))
    local y = math.floor(drag.wy + (my - drag.my))
    -- keep the title bar reachable
    local root = ui_.root
    if root then
        local okW, rw = pcall(function() return root.width end)
        local okH, rh = pcall(function() return root.height end)
        if okW and rw and rw > 0 then x = math.max(-winW + 60, math.min(x, rw - 60)) end
        if okH and rh and rh > 0 then y = math.max(0, math.min(y, rh - TITLE_H)) end
    end
    ui_.win:SetPos(x, y)
end

---------------------------------------------------------------------------
-- Details page (layout only for now: Sources / Uses are placeholders)
--
--  [< Back]
--  [icon]  Name
--          Examine text
--          GE: ...   High alch: ...   Low alch: ...
--  ------------------------------------------------
--  Sources               |  Uses
--  ...                   |  ...
---------------------------------------------------------------------------
local DETAIL_ICON_W, DETAIL_ICON_H = 72, 64

-- Text markup: the client parses RuneScape-style tags such as <col=rrggbb>.
local COL_LABEL  = "ff981f"   -- orange, like in-game labels
local COL_ID     = "ffff00"   -- yellow
local function col(hex, text) return "<col=" .. hex .. ">" .. text .. "</col>" end
local function label(name, value) return col(COL_LABEL, name .. ":") .. " " .. value end

-- Bold font for headers, if the client has one (only the 15pt regular font
-- is documented). Falls back to the regular font.
local BOLD_FONT = (function()
    for _, name in ipairs({ "MUSEO_SANS_15PT_BOLD", "MUSEO_SANS_15PT_SEMIBOLD",
                            "MUSEO_SANS_BOLD_15PT", "MUSEO_SANS_15PT_HEAVY" }) do
        local ok, v = pcall(function() return id.Font[name] end)
        if ok and v ~= nil then return v end
    end
    -- list what exists so the right one can be picked
    pcall(function()
        local bold = {}
        for k in pairs(id.Font) do
            if tostring(k):upper():find("BOLD") then bold[#bold + 1] = tostring(k) end
        end
        if #bold > 0 then print("[RNEI] bold fonts available: " .. table.concat(bold, ", ")) end
    end)
    return FONT
end)()

local function newText(parent, x, y, w, h, content, font)
    local t = newComp(ui.Text, parent)
    t.font = font or FONT
    t:SetPos(x, y)
    t:SetSize(w, h)
    t.content = content or ""
    return block(t)
end

local function newRect(parent, x, y, w, h, colour)
    local r = newComp(ui.Rectangle, parent)
    r:SetPos(x, y)
    r:SetSize(w, h)
    r.colour = colour
    r.fill = true
    return block(r)
end

local function formatGp(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", "")) .. " gp"
end

-- ObjType has no documented examine field; try likely names, else nil.
local function examineText(obj)
    for _, field in ipairs({ "examine", "examineText", "desc", "description" }) do
        local ok, v = pcall(function() return obj[field] end)
        if ok and type(v) == "string" and v ~= "" then return v end
    end
    return nil
end

---------------------------------------------------------------------------
-- Icons for recipe rows
--   facility -> its world-map icon (config.MapElement spriteID, matched on
--               the map element's text / configName)
--   no facility icon -> the tool's item icon -> the product's item icon
-- Skill icons aren't available through the API.
---------------------------------------------------------------------------
local mapIcons = nil          -- lowercased map text/configName -> spriteID
local mapIconRs3 = {}         -- short name -> true if its icon is the rs3 version
local missingFacility = {}    -- facility names already reported as unmatched

local function stripTags(s) return (s:gsub("<[^>]*>", "")) end

local function loadMapIcons()
    mapIcons = {}
    mapIconRs3 = {}
    local count, misses, mid = 0, 0, 0
    while misses < 2000 and mid < 60000 do
        local found = false
        local ok, me = pcall(config.MapElement.FromID, mid)
        if ok and me ~= nil then
            local okP, text, sprite, cname = pcall(function()
                return me.text, me.spriteID, me.configName
            end)
            if okP and type(sprite) == "number" and sprite >= 0 then
                found = true
                count = count + 1
                local keys = {}
                if type(text) == "string" then keys[#keys + 1] = stripTags(text) end
                if type(cname) == "string" then keys[#keys + 1] = (cname:gsub("_", " ")) end
                for _, k in ipairs(keys) do
                    k = k:lower():gsub("^%s+", ""):gsub("%s+$", "")
                    if k ~= "" and mapIcons[k] == nil then mapIcons[k] = sprite end
                    -- configNames look like "anvil icon legacy",
                    -- "runecrafting altar icon fire rs3": also index them
                    -- without the icon/legacy/rs3 words ("anvil",
                    -- "runecrafting altar fire"). rs3 versions win over legacy.
                    local short = (" " .. k .. " "):gsub(" icon ", " "):gsub(" legacy ", " ")
                    local isRs3 = short:find(" rs3 ") ~= nil
                    short = short:gsub(" rs3 ", " "):gsub("^%s+", ""):gsub("%s+$", "")
                    if short ~= "" and short ~= k then
                        if mapIcons[short] == nil or (isRs3 and not mapIconRs3[short]) then
                            mapIcons[short] = sprite
                            mapIconRs3[short] = isRs3
                        end
                    end
                end
            end
        end
        if found then misses = 0 else misses = misses + 1 end
        mid = mid + 1
    end
    print(formatStr("[RNEI] map icons: {} map elements indexed", count))
end

-- wiki facility name (simplified) -> map icon name, where they differ
local FACILITY_ALIASES = {
    ["furniture workbench"] = "construction workbench",
    ["workbench"] = "construction workbench",
    ["potter's wheel"] = "pottery wheel",
    ["pottery oven"] = "pottery oven",
    ["runecrafting altar"] = "runecrafting altar air",
    ["cooking range"] = "range",
    ["fire"] = "range",
    ["spinning wheel"] = "spinning wheel",
}

local function facilitySprite(facility)
    if facility == nil or facility == "" then return nil end
    if mapIcons == nil then loadMapIcons() end
    local k = facility:lower()
    -- "Anvil (Dungeoneering)" -> "anvil", "Range, Fire" -> "range"
    local simple = k:gsub("%b()", ""):gsub(",.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local sprite = mapIcons[k] or mapIcons[simple] or mapIcons[FACILITY_ALIASES[simple] or ""]
        or mapIcons[simple:gsub("s$", "")]
    if sprite == nil and not missingFacility[k] then
        missingFacility[k] = true
        print("[RNEI] no map icon for facility: " .. facility)
    end
    return sprite
end

local function itemByName(name)
    if not name then return nil end
    return nameIndex[name:lower()]
end

-- "Hammer", "Needle, Thread", "Knife or Hatchet" -> first one that's an item
local function toolItem(tool)
    if tool == nil or tool == "" then return nil end
    for part in (tool .. ","):gmatch("([^,]+),") do
        for sub in (part:gsub(" or ", ",") .. ","):gmatch("([^,]+),") do
            local it = itemByName((sub:gsub("^%s+", ""):gsub("%s+$", "")))
            if it then return it end
        end
    end
    return nil
end

-- Skill icons: resources/skills/<skill>.png (downloaded from the wiki by
-- tools/fetch_skill_icons.sh; the API has no skill sprites).
local skillIconCache = {}
local function skillIcon(skillName)
    if skillName == nil or skillName == "" then return nil end
    local k = skillName:lower()
    if skillIconCache[k] ~= nil then return skillIconCache[k] or nil end
    local res
    pcall(function()
        res = Plugin.resources.skills[k]
        if res and not res.loaded then res:Load() end
    end)
    if res == nil then print("[RNEI] no skill icon for: " .. skillName) end
    skillIconCache[k] = res or false
    return res
end

-- Player levels, for colouring requirements: green if met, red if not, plain
-- if the level can't be read (not logged in, unknown skill name).
local COL_OK, COL_BAD = "00ff00", "ff4040"
local SKILL_ENUM_ALIASES = { constitution = { "CONSTITUTION", "HITPOINTS" } }
local function playerLevel(skillName)
    local k = (skillName or ""):lower()
    local names = SKILL_ENUM_ALIASES[k] or { k:upper():gsub("%s+", "_") }
    for _, n in ipairs(names) do
        local ok, lvl = pcall(function()
            if not Player.IsAvailable() then return nil end
            local st = SkillType[n]
            if st == nil then return nil end
            return math.max(Player.GetLevelCapped(st) or 0, Player.GetLevelGameplay(st) or 0)
        end)
        if ok and type(lvl) == "number" and lvl > 0 then return lvl end
    end
    return nil
end

-- "lvl 98" coloured by whether the player has it
local function levelText(skillName, required)
    local t = "lvl " .. tostring(required)
    local have = playerLevel(skillName)
    local need = tonumber(required)
    if have == nil or need == nil then return t end
    return col(have >= need and COL_OK or COL_BAD, t)
end

-- Debug: why don't skill / facility icons show?
local function keysOf(t, n)
    local out = {}
    local ok = pcall(function()
        for k, v in pairs(t) do
            out[#out + 1] = tostring(k) .. ":" .. type(v)
            if #out >= (n or 12) then break end
        end
    end)
    if not ok then return "(not iterable)" end
    return table.concat(out, ", ")
end

function Browser.IconDiagnostics()
    print("[RNEI] ---- icon diagnostics ----")
    local okR, res = pcall(function() return Plugin.resources end)
    print(formatStr("[RNEI] Plugin.resources: ok={} type={} keys=[{}]", tostring(okR), type(res), keysOf(res)))
    local okS, skills = pcall(function() return Plugin.resources.skills end)
    print(formatStr("[RNEI] resources.skills: ok={} type={} keys=[{}]", tostring(okS), type(skills), keysOf(skills, 6)))
    local okC, c = pcall(function() return Plugin.resources.skills.construction end)
    print(formatStr("[RNEI] skills.construction: ok={} type={} value={}", tostring(okC), type(c), tostring(c)))
    if okC and c then
        local okL, loaded = pcall(function() return c.loaded end)
        local okP, path = pcall(function() return c.path end)
        print(formatStr("[RNEI]   path={} loaded={}", tostring(path), tostring(loaded)))
        local okLoad, result = pcall(function() return c:Load() end)
        print(formatStr("[RNEI]   Load(): ok={} result={}", tostring(okLoad), tostring(result)))
    end
    local okP, procs = pcall(function() return Plugin.resources.processes end)
    print(formatStr("[RNEI] resources.processes: ok={} type={} keys=[{}]", tostring(okP), type(procs), keysOf(procs, 6)))
    local okB, bp = pcall(function() return Plugin.resources.processes.bake_pie end)
    print(formatStr("[RNEI] processes.bake_pie: ok={} value={}", tostring(okB), tostring(bp)))
    if okB and bp then
        local okLoad, result = pcall(function() return bp:Load() end)
        print(formatStr("[RNEI]   Load(): ok={} result={} loaded={}", tostring(okLoad), tostring(result),
            tostring(select(2, pcall(function() return bp.loaded end)))))
    end
    if mapIcons == nil then pcall(loadMapIcons) end
    local n, sample = 0, {}
    for k in pairs(mapIcons or {}) do
        n = n + 1
        if k:find("anvil") or k:find("furnace") or k:find("range") or k:find("loom")
            or k:find("spinning") or k:find("workbench") or k:find("altar") then
            sample[#sample + 1] = k
        end
    end
    print(formatStr("[RNEI] map icon names: {} total; matching anvil/furnace/range/loom/spinning/workbench/altar: [{}]",
        n, table.concat(sample, ", ", 1, math.min(#sample, 25))))
    local any = {}
    for k in pairs(mapIcons or {}) do any[#any + 1] = k; if #any >= 15 then break end end
    print("[RNEI] map icon name sample: [" .. table.concat(any, ", ") .. "]")
end

-- Process icons (spells etc.): resources/processes/<slug>.png, downloaded by
-- tools/fetch_process_icons.py. Tries the process's wiki page, then the page
-- without a "(variant)" suffix ("Enchant Crossbow Bolt (Opal)" -> the spell).
local processIconCache = {}
local function processSlug(name)
    return (name:lower():gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", ""))
end
local function processIcon(r)
    local page = (r.pp and r.pp ~= "") and r.pp or r.p
    if page == nil or page == "" then return nil end
    if processIconCache[page] ~= nil then return processIconCache[page] or nil end
    local res
    local base = page:gsub("%s*%b()%s*$", "")
    for _, n in ipairs({ page, base }) do
        pcall(function()
            local rr = Plugin.resources.processes[processSlug(n)]
            if rr then
                if not rr.loaded then rr:Load() end
                res = rr
            end
        end)
        if res then break end
    end
    processIconCache[page] = res or false
    return res
end

-- Quests: no list API, so probe config.Quest.FromID once (like map icons).
-- QuestType has name, iconID and hasStartedQuest / hasFinishedQuest.
local questList = nil        -- { {lname=, quest=}, ... } longest name first
local questIconID = nil      -- a valid quest sprite, for rows without a match
local function loadQuests()
    questList = {}
    local misses, qid = 0, 0
    while misses < 300 and qid < 5000 do
        local ok, q = pcall(config.Quest.FromID, qid)
        local name
        if ok and q ~= nil then pcall(function() name = q.name end) end
        if type(name) == "string" and name ~= "" and name ~= "null" then
            misses = 0
            questList[#questList + 1] = { lname = stripTags(name):lower(), quest = q }
            if questIconID == nil then
                pcall(function()
                    if type(q.iconID) == "number" and q.iconID >= 0 then questIconID = q.iconID end
                end)
            end
        else
            misses = misses + 1
        end
        qid = qid + 1
    end
    table.sort(questList, function(a, b) return #a.lname > #b.lname end)
    print(formatStr("[RNEI] quests: {} found, icon sprite {}", #questList, tostring(questIconID)))
end

-- Colour the quest names inside a requirement text green / red for the
-- player. "Partial completion of X", "Started X", "During X" only need the
-- quest started; anything else needs it finished. Returns text, icon sprite.
local function questText(req)
    if questList == nil then pcall(loadQuests) end
    local low = req:lower()
    local partial = low:find("partial") or low:find("start") or low:find("during")
    local hits, taken = {}, {}
    for _, e in ipairs(questList or {}) do
        if #e.lname >= 4 then
            local a, b = low:find(e.lname, 1, true)
            if a then
                local free = true
                for i = a, b do if taken[i] then free = false break end end
                if free then
                    for i = a, b do taken[i] = true end
                    hits[#hits + 1] = { a = a, b = b, quest = e.quest }
                end
            end
        end
    end
    if #hits == 0 then return req, nil end
    table.sort(hits, function(x, y) return x.a < y.a end)
    local out, pos, icon = {}, 1, nil
    for _, h in ipairs(hits) do
        out[#out + 1] = req:sub(pos, h.a - 1)
        local okS, started = pcall(function() return h.quest.hasStartedQuest end)
        local okF, finished = pcall(function() return h.quest.hasFinishedQuest end)
        local piece = req:sub(h.a, h.b)
        if okF and type(finished) == "boolean" then
            local met = finished or (partial and okS and started == true)
            piece = col(met and COL_OK or COL_BAD, piece)
        end
        out[#out + 1] = piece
        pos = h.b + 1
        if icon == nil then
            pcall(function()
                if type(h.quest.iconID) == "number" and h.quest.iconID >= 0 then icon = h.quest.iconID end
            end)
        end
    end
    out[#out + 1] = req:sub(pos)
    return table.concat(out), icon or questIconID
end

-- Row icon: facility map icon > process (spell) icon > tool icon > skill icon
-- > product icon.
-- preferProduct (Uses column): product icon first, then the same order.
local function recipeIcon(r, preferProduct)
    if preferProduct then
        local first = r.o and r.o[1]
        local product = first and itemByName(first[1])
        if product then return { kind = "obj", id = product.id } end
    end
    local sprite = facilitySprite(r.f)
    if sprite then return { kind = "map", id = sprite } end
    local proc = processIcon(r)
    if proc then return { kind = "res", res = proc } end
    local tool = toolItem(r.t)
    if tool then return { kind = "obj", id = tool.id } end
    local sk = r.s and r.s[1] and skillIcon(r.s[1][1])
    if sk then return { kind = "res", res = sk } end
    local first = r.o and r.o[1]
    local product = first and itemByName(first[1])
    if product then return { kind = "obj", id = product.id } end
    return nil
end

---------------------------------------------------------------------------
-- Row list: a fixed pool of clickable rows (icon + text) showing a window
-- onto a list of entries; the mouse wheel scrolls it.
--   entry = { text=, icon={kind="map"|"obj", id=}?, noIcon=bool?, payload=? }
---------------------------------------------------------------------------
local ROW_H      = 30
local ROW_ICON   = 26
local LINE_CHARS = 26   -- visible characters per row (text doesn't wrap)

local COL_SKILL   = "ff981f"   -- orange
local COL_DIM     = "a0a0a0"

local function fit(text, n)
    n = n or LINE_CHARS
    if #text <= n then return text end
    return text:sub(1, n - 2) .. ".."
end

local MAX_LIST_ROWS = 24   -- row pool per list (tallest window)

-- Rows can start with a label before the icon ("Tools: [icon] Hammer"):
-- entry.label = "Tools", or entry.indent = true to line a row up under one.
local ROW_LABEL_W = 72

local function newRowList(parent, x, y, w, h, onClick)
    local L = { rows = {}, data = {}, offset = 0, w = w }
    L.layer = newComp(ui.Layer, parent)
    L.layer:SetPos(x, y)
    L.layer:SetSize(w, h)
    block(L.layer)
    L.visible = math.min(MAX_LIST_ROWS, math.floor(h / ROW_H))

    local function onWheel(_, delta)
        if delta == nil or delta == 0 then return end
        local maxOff = math.max(0, #L.data - L.visible)
        L.offset = math.max(0, math.min(maxOff, L.offset + (delta > 0 and 1 or -1)))
        L.render()
    end
    hook(L.layer, ui.Hook.ONSCROLLWHEEL, onWheel)

    for i = 1, MAX_LIST_ROWS do
        local row = {}
        row.layer = newComp(ui.Layer, L.layer)
        row.layer:SetPos(0, (i - 1) * ROW_H)
        row.layer:SetSize(w, ROW_H - 2)
        block(row.layer)
        row.bg = newRect(row.layer, 0, 0, w, ROW_H - 2, Vector4.new(0, 0, 0, 0.25))

        row.obj = newComp(ui.Sprite, row.layer)
        row.obj:SetPos(2, 1)
        row.obj:SetSize(ROW_ICON, ROW_ICON)
        pcall(function() row.obj.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.NEVER end)
        block(row.obj)

        row.map = newComp(ui.Sprite, row.layer)
        row.map:SetPos(2, 1)
        row.map:SetSize(ROW_ICON, ROW_ICON)
        block(row.map)

        row.text = newText(row.layer, ROW_ICON + 8, 4, w - ROW_ICON - 10, 22)
        row.label = newText(row.layer, 4, 4, ROW_LABEL_W - 4, 22)

        for _, c in ipairs({ row.layer, row.bg, row.obj, row.map, row.text, row.label }) do
            hook(c, ui.Hook.ONSCROLLWHEEL, onWheel)
            hook(c, ui.Hook.ONCLICK, function()
                if row.entry and row.entry.payload ~= nil and onClick then
                    onClick(row.entry.payload)
                end
            end)
        end
        L.rows[i] = row
    end

    function L.render()
        for i, row in ipairs(L.rows) do
            local e = (i <= L.visible) and L.data[L.offset + i] or nil
            row.entry = e
            if not e then
                row.layer.hidden = true
            else
                row.layer.hidden = false
                row.text.content = e.text or ""
                row.bg.hidden = (e.payload == nil)          -- only clickable rows get a box
                local icon = e.icon
                row.map.hidden = not (icon and (icon.kind == "map" or icon.kind == "res"))
                row.obj.hidden = not (icon and icon.kind == "obj")
                if icon and icon.kind == "map" then
                    pcall(function() row.map.sprite = icon.id end)
                elseif icon and icon.kind == "res" then
                    pcall(function() row.map.sprite = icon.res end)
                elseif icon and icon.kind == "obj" then
                    setIcon(row.obj, icon.id)
                end
                local x0 = 2
                if e.label or e.indent then
                    x0 = ROW_LABEL_W
                    row.label.content = e.label and col(COL_LABEL, e.label .. ":") or ""
                    row.label.hidden = false
                else
                    row.label.hidden = true
                end
                pcall(function()
                    row.obj:SetPos(x0, 1)
                    row.map:SetPos(x0, 1)
                    local tx = e.noIcon and (x0 + 2) or (x0 + ROW_ICON + 6)
                    row.text:SetPos(tx, 4)
                    row.text:SetSize(math.max(10, L.w - tx - 2), 22)
                end)
            end
        end
    end

    function L.set(entries)
        L.data = entries
        L.offset = 0
        L.render()
    end

    function L.resize(nx, ny, nw, nh)
        L.layer:SetPos(nx, ny)
        L.layer:SetSize(nw, nh)
        L.visible = math.min(MAX_LIST_ROWS, math.floor(nh / ROW_H))
        L.w = nw
        for _, row in ipairs(L.rows) do
            row.layer:SetSize(nw, ROW_H - 2)
            row.bg:SetSize(nw, ROW_H - 2)
            row.text:SetSize(nw - ROW_ICON - 10, 22)
        end
        L.offset = math.max(0, math.min(L.offset, #L.data - L.visible))
        L.render()
    end
    return L
end

-- Recipe helpers -------------------------------------------------------------
local function qtyName(entry)
    local q = entry[2]
    if q == nil or q == "" or q == 1 then return entry[1] end
    return tostring(q) .. " x " .. entry[1]
end

local function message(text)
    return { { text = col(COL_DIM, text), noIcon = true } }
end

local function header(text)
    return { text = col(COL_LABEL, text), noIcon = true }
end

-- Shop rows: coins icon + "Shop name - 5 coins"
local function shopRows(shops)
    local coins = itemByName("Coins")
    local rows = {}
    for _, e in ipairs(shops) do
        local price = ""
        if e.p then
            price = tostring(e.p)
            if e.c and e.c ~= "" and e.c:lower() ~= "coins" then
                price = price .. " " .. e.c
            else
                price = formatGp(e.p)
            end
        end
        local room = math.max(6, LINE_CHARS - #price - 3)
        local text = fit(e.s, room)
        if price ~= "" then text = text .. col(COL_DIM, " - " .. price) end
        rows[#rows + 1] = { text = text, icon = coins and { kind = "obj", id = coins.id } or nil,
                            noIcon = coins == nil }
    end
    return rows
end

-- Drop rows: "Monster - rarity (qty)"
local function dropRows(drops)
    local rows = {}
    for _, e in ipairs(drops) do
        local extra = e.rarity or "?"
        if e.qty then extra = extra .. " x" .. e.qty end
        local room = math.max(6, LINE_CHARS - #extra - 3)
        rows[#rows + 1] = { text = fit(e.monster, room) .. col(COL_DIM, " - " .. extra), noIcon = true }
    end
    return rows
end

-- Sources/Uses rows: facility/tool icon + product name; click opens the recipe
local function recipeRows(recipes, itemName)
    local rows = {}
    -- How many of these recipes use each material. Materials shared by many
    -- recipes (the runes of Bones to Bananas) say little about how the rows
    -- differ, so each row lists its rarer materials first.
    local matCount = {}
    for _, r in ipairs(recipes) do
        local seen = {}
        for _, m in ipairs(r.m or {}) do
            local k = m[1]:lower()
            if not seen[k] then
                seen[k] = true
                matCount[k] = (matCount[k] or 0) + 1
            end
        end
    end
    for _, r in ipairs(recipes) do
        local first = r.o and r.o[1]
        local text = first and qtyName(first) or "?"
        -- Sources side: every row has the same product, so show what tells the
        -- recipes apart instead (skill, level, materials); the recipe page
        -- lists everything.
        if itemName and first and first[1]:lower() == itemName:lower() then
            -- "Smithing lvl 1 +1 skill   Bronze bar x2, Hammer, +3 more"
            --   skill + level first (what usually tells recipes apart), in
            --   orange with the level green / red for the player; extra skills
            --   in orange too; then the materials greyed out, only as many as
            --   fit, with "+N more" for the rest. The skill name is shortened
            --   only if even that doesn't fit; the level never is.
            local skills = r.s or {}
            local name = skills[1] and skills[1][1] or "No skill"
            local lvl = skills[1] and skills[1][2]
            local lvlPlain = lvl and (" lvl " .. tostring(lvl)) or ""
            local more = ""
            if #skills > 1 then
                more = " +" .. (#skills - 1) .. (#skills > 2 and " skills" or " skill")
            end
            local nameRoom = math.max(4, LINE_CHARS - #lvlPlain - #more)
            local shortName = fit(name, nameRoom)
            local used = #shortName + #lvlPlain + #more   -- plain width so far
            text = col(COL_SKILL, shortName)
            if lvl then text = text .. " " .. levelText(name, lvl) end
            if more ~= "" then text = text .. col(COL_SKILL, more) end

            local mats = {}
            for k, m in ipairs(r.m or {}) do mats[k] = { m = m, i = k } end
            table.sort(mats, function(x, y)
                local cx, cy = matCount[x.m[1]:lower()] or 0, matCount[y.m[1]:lower()] or 0
                if cx ~= cy then return cx < cy end
                return x.i < y.i            -- keep the wiki's order otherwise
            end)
            for k, e in ipairs(mats) do mats[k] = e.m end
            local room = LINE_CHARS - used - 3
            local parts, plain = {}, ""
            for k, m in ipairs(mats) do
                local q = m[2]
                local piece = m[1] .. ((q and q ~= "" and q ~= 1) and (" x" .. tostring(q)) or "")
                local left = #mats - k                       -- after this one
                local tail = left > 0 and (", +" .. left .. " more") or ""
                local cand = (plain == "" and piece or (plain .. ", " .. piece))
                if #cand + #tail > room then
                    -- doesn't fit: summarise everything from here on
                    local rest = #mats - k + 1
                    local summary = plain == "" and (rest .. (rest > 1 and " materials" or " material"))
                        or (", +" .. rest .. " more")
                    if #plain + #summary <= room then plain = plain .. summary end
                    break
                end
                plain = cand
            end
            if plain ~= "" then text = text .. "   " .. col(COL_DIM, plain) end
        else
            text = fit(text)
        end
        -- Sources rows (itemName given) show how it's made: facility/skill icon.
        -- Uses rows show what it makes: the product's icon.
        rows[#rows + 1] = { text = text, icon = recipeIcon(r, itemName == nil), payload = { recipe = r } }
    end
    return rows
end

---------------------------------------------------------------------------
-- Navigation: list -> item details -> recipe -> item details ...
-- Back returns to the previous page; the list clears the history.
---------------------------------------------------------------------------
local history = {}
local page = nil   -- { kind = "detail", item = } | { kind = "recipe", recipe = }

local function showView(name)
    ui_.listView.hidden    = (name ~= "list")
    ui_.detail.view.hidden = (name ~= "detail")
    ui_.recipe.view.hidden = (name ~= "recipe")
    ui_.view = name
end

local function navigate(newPage, isBack)
    if not isBack and page then history[#history + 1] = page end
    page = newPage
end

function Browser.ShowList()
    if not ui_.detail then return end
    history, page = {}, nil
    showView("list")
end

function Browser.Back()
    local prev = table.remove(history)
    if not prev then return Browser.ShowList() end
    if prev.kind == "detail" then
        Browser.OpenDetails(prev.item, true)
    elseif prev.kind == "recipe" then
        Browser.OpenRecipe(prev.recipe, true)
    end
end

local function onRowClick(payload)
    if payload.recipe then
        Browser.OpenRecipe(payload.recipe)
    elseif payload.item then
        Browser.OpenDetails(payload.item)
    end
end

---------------------------------------------------------------------------
-- Debug: print an item's properties (the ones used to tell normal / noted /
-- lent variants apart, plus undocumented guesses) to the console.
---------------------------------------------------------------------------
local INSPECT_FIELDS = { "name", "stackType", "isTradeable", "isStockmarket", "cost",
    "category", "isMembers", "teamID", "stockmarketBuyLimit",
    -- undocumented guesses (none existed for the whip, kept in case)
    "certLink", "certTemplate", "isCert", "isNoted", "noteLink",
    "lentLink", "lentTemplate", "isLent", "isBorrowed", "lendLink",
    "placeholderLink", "placeholderTemplate", "dummyItem", "boughtLink" }

local function inspectItem(objId, tag)
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then
        print(formatStr("[RNEI] obj {}{}: not found", objId, tag or ""))
        return
    end
    local parts = {}
    for _, f in ipairs(INSPECT_FIELDS) do
        local okF, v = pcall(function() return obj[f] end)
        if okF and v ~= nil then parts[#parts + 1] = f .. "=" .. tostring(v) end
    end
    local okOps, ops = pcall(function() return obj.interfaceOpNames end)
    if okOps and type(ops) == "table" then
        local names = {}
        for _, op in pairs(ops) do names[#names + 1] = tostring(op) end
        parts[#parts + 1] = "ops=[" .. table.concat(names, "/") .. "]"
    end
    local okG, gops = pcall(function() return obj.groundOpNames end)
    if okG and type(gops) == "table" then
        local names = {}
        for _, op in pairs(gops) do names[#names + 1] = tostring(op) end
        parts[#parts + 1] = "groundOps=[" .. table.concat(names, "/") .. "]"
    end
    local okP, params = pcall(function() return obj.params end)
    if okP and type(params) == "table" then
        local names = {}
        for _, pt in pairs(params) do
            local okN, n = pcall(function() return pt.configName end)
            names[#names + 1] = okN and tostring(n) or "?"
        end
        parts[#parts + 1] = "params(" .. #names .. ")=[" .. table.concat(names, ",") .. "]"
    end
    print(formatStr("[RNEI] obj {}{}: {}", objId, tag or "", table.concat(parts, " ")))
end

-- The shown item, then every same-named variant the filter hid.
function Browser.DebugItem(item)
    if not item then return end
    print(formatStr("[RNEI] ---- debug: {} ----", item.name))
    inspectItem(item.id, " (shown)")
    for _, h in ipairs(hiddenByName[item.lname] or {}) do
        inspectItem(h.id, " (hidden: " .. h.reason .. ")")
    end
end

local function newBackButton(view)
    -- PrettyUI's native BACK arrow sprite button
    return PUI.SpriteButton.new(view, "BACK", function() Browser.Back() end,
        { x = PAD, y = 32 - VIEW_Y + 2, size = 24 })
end

local function newPageLayer(win)
    local view = newComp(ui.Layer, win)
    view:SetPos(0, 0)
    view:SetSize(0, 0, 1.0, 1.0)
    view.hidden = true
    return block(view)
end

-- shared geometry for the two-column pages
local function columns()
    local innerW = winW - 2 * PAD
    local top    = 70 - VIEW_Y
    local divY   = top + DETAIL_ICON_H + 12
    local colTop = divY + 10
    local colGap = 12
    local colW   = math.floor((innerW - colGap) / 2)
    return {
        innerW = innerW, top = top, divY = divY, colTop = colTop, colGap = colGap,
        colW = colW, rightX = PAD + colW + colGap,
        colBot = winH - VIEW_Y - PAD - 24,
        textX = PAD + DETAIL_ICON_W + 12,
        textW = winW - (PAD + DETAIL_ICON_W + 12) - PAD,
    }
end

local function buildHeader(view, g, d)
    newRect(view, PAD, g.top, DETAIL_ICON_W, DETAIL_ICON_H, Vector4.new(0, 0, 0, 0.35))
    d.icon = newComp(ui.Sprite, view)
    d.icon:SetPos(PAD + 4, g.top + 4)
    d.icon:SetSize(DETAIL_ICON_W - 8, DETAIL_ICON_H - 8)
    pcall(function() d.icon.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.NEVER end)
    block(d.icon)
    d.name = newText(view, g.textX, g.top, g.textW, 22, "", BOLD_FONT)
    d.divider = newRect(view, PAD, g.divY, g.innerW, 2, Vector4.new(1, 1, 1, 0.25))
end

local function buildColumnFrame(view, g, d, leftTitle, rightTitle)
    d.leftHeader  = newText(view, PAD,      g.colTop, g.colW, 22, leftTitle, BOLD_FONT)
    d.rightHeader = newText(view, g.rightX, g.colTop, g.colW, 22, rightTitle, BOLD_FONT)
    d.leftLine  = newRect(view, PAD,      g.colTop + 24, g.colW, 1, Vector4.new(1, 1, 1, 0.15))
    d.rightLine = newRect(view, g.rightX, g.colTop + 24, g.colW, 1, Vector4.new(1, 1, 1, 0.15))
    d.vline = newRect(view, PAD + g.colW + math.floor(g.colGap / 2) - 1, g.colTop, 2, g.colBot - g.colTop,
        Vector4.new(1, 1, 1, 0.25))
    local listH = g.colBot - g.colTop - 30
    d.left  = newRowList(view, PAD,      g.colTop + 30, g.colW, listH, onRowClick)
    d.right = newRowList(view, g.rightX, g.colTop + 30, g.colW, listH, onRowClick)
    d.credit = newText(view, PAD, g.colBot + 2, g.innerW, 22,
        col(COL_DIM, "Recipe data: RuneScape Wiki (CC BY-NC-SA 3.0)"))
end

-- Re-apply the size-dependent geometry of a two-column page.
local function layoutPage(d)
    local g = columns()
    d.name:SetSize(g.textW, 22)
    d.divider:SetSize(g.innerW, 2)
    d.leftHeader:SetSize(g.colW, 22)
    d.rightHeader:SetPos(g.rightX, g.colTop)
    d.rightHeader:SetSize(g.colW, 22)
    d.leftLine:SetSize(g.colW, 1)
    d.rightLine:SetPos(g.rightX, g.colTop + 24)
    d.rightLine:SetSize(g.colW, 1)
    d.vline:SetPos(PAD + g.colW + math.floor(g.colGap / 2) - 1, g.colTop)
    d.vline:SetSize(2, g.colBot - g.colTop)
    local listH = g.colBot - g.colTop - 30
    d.left.resize(PAD, g.colTop + 30, g.colW, listH)
    d.right.resize(g.rightX, g.colTop + 30, g.colW, listH)
    d.credit:SetPos(PAD, g.colBot + 2)
    d.credit:SetSize(g.innerW, 22)
    if d.layoutExtra then d.layoutExtra(g) end
end

---------------------------------------------------------------------------
-- Item details page
---------------------------------------------------------------------------
local function buildDetailView(win)
    local d, g = {}, columns()
    d.view = newPageLayer(win)
    newBackButton(d.view)
    PUI.SimpleButton.new(d.view, "Debug", function()
        if page and page.kind == "detail" then safe(Browser.DebugItem, page.item) end
        safe(Browser.IconDiagnostics)
    end, { x = PAD + 34, y = 32 - VIEW_Y, height = 28 })
    buildHeader(d.view, g, d)
    d.examine = newText(d.view, g.textX, g.top + 22, g.textW, 22)
    local third = math.floor(g.textW / 3)
    d.ge   = newText(d.view, g.textX,             g.top + 46, third, 22)
    d.low  = newText(d.view, g.textX + third,     g.top + 46, third, 22)
    d.high = newText(d.view, g.textX + 2 * third, g.top + 46, third, 22)
    function d.layoutExtra(g2)
        local t = math.floor(g2.textW / 3)
        d.examine:SetSize(g2.textW, 22)
        d.ge:SetSize(t, 22)
        d.low:SetPos(g2.textX + t, g2.top + 46)
        d.low:SetSize(t, 22)
        d.high:SetPos(g2.textX + 2 * t, g2.top + 46)
        d.high:SetSize(t, 22)
    end
    buildColumnFrame(d.view, g, d, "Sources", "Uses")
    ui_.detail = d
end

function Browser.OpenDetails(item, isBack)
    local d = ui_.detail
    if not d or not item then return end
    navigate({ kind = "detail", item = item }, isBack)
    local okObj, obj = pcall(config.Obj.FromID, item.id)
    if not okObj then obj = nil end

    d.name.content = item.name .. " " .. col(COL_ID, "[" .. item.id .. "]")
    d.examine.content = (obj and examineText(obj)) or "(examine text not available)"
    setIcon(d.icon, item.id)

    -- prices: alch values use the standard formulas on the item's value (cost)
    local cost
    if obj then pcall(function() cost = obj.cost end) end
    if type(cost) == "number" and cost > 0 then
        d.low.content  = label("Low alch",  formatGp(cost * 0.4))
        d.high.content = label("High alch", formatGp(cost * 0.6))
    else
        d.low.content  = label("Low alch",  "-")
        d.high.content = label("High alch", "-")
    end
    local onGe
    if obj then pcall(function() onGe = obj.isStockmarket end) end
    if onGe == false then
        d.ge.content = label("GE", "not tradeable")
    else
        d.ge.content = label("GE", "-")   -- no GE price API found yet
    end

    -- recipes (recipes.lua is loaded on the first details page opened)
    local srcs, uses = RecipeDB.Sources(item.name), RecipeDB.Uses(item.name)
    local shops, drops = SourceDB.Shops(item.name), SourceDB.Drops(item.name)
    d.leftHeader.content  = formatStr("Sources ({})", #srcs + #shops + #drops)
    d.rightHeader.content = formatStr("Uses ({})", #uses)

    -- Sources: one section per kind, empty sections left out
    local left = {}
    local function section(title, rows)
        if #rows == 0 then return end
        left[#left + 1] = header(formatStr("{} ({})", title, #rows))
        for _, r in ipairs(rows) do left[#left + 1] = r end
    end
    section("Crafting", recipeRows(srcs, item.name))
    section("Shops", shopRows(shops))
    section("Drops", dropRows(drops))
    if #left == 0 then
        left = message(RecipeDB.Error() and "Recipe data failed to load" or "No known source")
    end
    d.left.set(left)

    if RecipeDB.Error() then
        d.right.set({})
    else
        d.right.set(#uses > 0 and recipeRows(uses) or message("Not used in any recipe"))
    end

    showView("detail")
    Browser.Show()
end

---------------------------------------------------------------------------
-- Recipe page (modelled on the wiki's recipe box)
--   [Back]
--   [icon] Product name
--          Skill level / xp summary
--   ---------------------------------------------
--   Requirements           | Materials
--   Crafting  lvl 1  2.5xp |  [i] 1 x Wool
--   [map] Loom             | Output
--   [i] Tool               |  [i] 1 x Ball of wool
--   Members / Quest / Notes|
---------------------------------------------------------------------------
local function buildRecipeView(win)
    local d, g = {}, columns()
    d.view = newPageLayer(win)
    newBackButton(d.view)
    buildHeader(d.view, g, d)
    d.sub1 = newText(d.view, g.textX, g.top + 22, g.textW, 22)
    d.sub2 = newText(d.view, g.textX, g.top + 44, g.textW, 22)
    function d.layoutExtra(g2)
        d.sub1:SetSize(g2.textW, 22)
        d.sub2:SetSize(g2.textW, 22)
    end
    buildColumnFrame(d.view, g, d, "Requirements", "Materials")
    ui_.recipe = d
end

function Browser.OpenRecipe(r, isBack)
    local d = ui_.recipe
    if not d or not r then return end
    navigate({ kind = "recipe", recipe = r }, isBack)

    local first = r.o and r.o[1]
    local product = first and itemByName(first[1])
    d.name.content = first and qtyName(first) or "?"
    if product then setIcon(d.icon, product.id) end
    d.sub1.content = col(COL_DIM, "Recipe" .. (r.mem and " - members" or " - free to play"))
    local bits = {}
    if r.f and r.f ~= "" then bits[#bits + 1] = "at " .. r.f end
    if r.t and r.t ~= "" then bits[#bits + 1] = "with " .. r.t end
    d.sub2.content = col(COL_DIM, fit(table.concat(bits, ", "), math.floor(columns().textW / CHAR_W)))

    -- left: requirements; a quest requirement goes first
    local left = {}
    if r.q and r.q ~= "" then
        local text, icon = questText(r.q)
        local matched = text ~= r.q
        left[#left + 1] = { text = label(matched and "Quests" or "Requirement", text),
                            icon = icon and { kind = "map", id = icon } or nil, noIcon = icon == nil }
    end
    for _, sk in ipairs(r.s or {}) do
        local t = col(COL_SKILL, sk[1])
        if sk[2] then t = t .. "  " .. levelText(sk[1], sk[2]) end
        if sk[3] and sk[3] ~= 0 then t = t .. col(COL_DIM, "  " .. tostring(sk[3]) .. " xp") end
        local res = skillIcon(sk[1])
        left[#left + 1] = { text = t, icon = res and { kind = "res", res = res } or nil, noIcon = res == nil }
    end
    if #left == 0 then left[#left + 1] = { text = col(COL_DIM, "No skill requirement"), noIcon = true } end
    if r.f and r.f ~= "" then
        local sp = facilitySprite(r.f)
        left[#left + 1] = { label = "Facility", text = fit(r.f, LINE_CHARS - 12),
                            icon = sp and { kind = "map", id = sp } or nil, noIcon = sp == nil }
    end
    if r.p and r.p ~= "" then
        local proc = processIcon(r)
        left[#left + 1] = { label = "Process", text = fit(r.p, LINE_CHARS - 12),
                            icon = proc and { kind = "res", res = proc } or nil, noIcon = proc == nil }
    end
    if r.t and r.t ~= "" then
        -- "Hammer, Saw" -> one row per tool, each with its icon and clickable
        -- (only commas split: "Pestle and mortar" is one tool)
        local tools = {}
        for t in r.t:gmatch("[^,]+") do
            t = t:gsub("^%s+", ""):gsub("%s+$", "")
            if t ~= "" then tools[#tools + 1] = t end
        end
        -- one tool:   Tools: [icon] Hammer
        -- several:    Tools:
        --             [icon] Hammer
        --             [icon] Saw
        if #tools > 1 then left[#left + 1] = { label = "Tools", text = "", noIcon = true } end
        for _, t in ipairs(tools) do
            local tool = toolItem(t)
            left[#left + 1] = { label = #tools == 1 and "Tools" or nil,
                                text = fit(t, LINE_CHARS - 12),
                                icon = tool and { kind = "obj", id = tool.id } or nil,
                                noIcon = tool == nil, payload = tool and { item = tool } or nil }
        end
    end
    if r.x and r.x ~= "" then left[#left + 1] = { text = col(COL_DIM, fit(r.x)), noIcon = true } end
    d.left.set(left)

    -- right: materials, then outputs; click an item to open it
    local right = {}
    local function itemRow(entry)
        local it = itemByName(entry[1])
        return { text = fit(qtyName(entry)), icon = it and { kind = "obj", id = it.id } or nil,
                 noIcon = it == nil, payload = it and { item = it } or nil }
    end
    for _, m in ipairs(r.m or {}) do right[#right + 1] = itemRow(m) end
    if #right == 0 then right[#right + 1] = { text = col(COL_DIM, "No materials"), noIcon = true } end
    right[#right + 1] = header("Output")
    for _, o in ipairs(r.o or {}) do right[#right + 1] = itemRow(o) end
    d.right.set(right)

    showView("recipe")
    Browser.Show()
end

---------------------------------------------------------------------------
-- Resizing: everything size-dependent is re-laid out from winW/winH.
---------------------------------------------------------------------------
local CLOSE_W = 26
local CLEAR_W = 60
local PAGER_W = 20   -- page strip on the right of the grid

local function layoutList()
    local gridW = winW - 2 * PAD - PAGER_W - 6
    COLS = math.max(1, math.min(MAX_COLS, math.floor((gridW + GAP) / (TILE_W + GAP))))
    tileW = math.max(TILE_W, math.floor((gridW + GAP) / COLS) - GAP)
    local gridH = winH - GRID_Y - 32
    ROWS = math.max(1, math.min(MAX_ROWS, math.floor((gridH + GAP) / (TILE_H + GAP))))
    for i, tile in ipairs(tiles) do
        if i <= COLS * ROWS then placeTile(tile, i) end
    end
    ui_.search.root:SetSize(winW - 2 * PAD - CLEAR_W - 4, 30)
    ui_.hint:SetSize(winW - 2 * PAD, 30)
    ui_.hint:SetPos(PAD, GRID_Y - VIEW_Y + math.floor((winH - GRID_Y - 32) / 2) - 30)
    ui_.status:SetPos(PAD, winH - VIEW_Y - 30)
    ui_.status:SetSize(winW - 2 * PAD, 22)
    -- keep the first visible item in view after the column count changes
    scrollRow = math.floor((scrollRow * (ui_.lastCols or COLS)) / COLS)
    ui_.lastCols = COLS
    if ui_.layoutPager then ui_.layoutPager(ROWS * (TILE_H + GAP) - GAP) end
    render()
end


-- re-open the current page so text is re-truncated for the new width
function Browser.Refresh()
    if not page then return end
    if page.kind == "detail" then
        Browser.OpenDetails(page.item, true)
    elseif page.kind == "recipe" then
        Browser.OpenRecipe(page.recipe, true)
    end
end

-- Re-layout for the PrettyUI window's current size (called after every
-- window:SetSize, including while the user drags a resize edge)
function Browser.ApplyWindowSize()
    local pw = ui_.pwin
    if not pw or not pw.root then return end
    local ow, oh = pw.root.width, pw.root.height
    winW, winH = ow - FRAME_W, oh - FRAME_H + VIEW_Y
    local g = columns()
    LINE_CHARS = math.max(10, math.floor((g.colW - ROW_ICON - 10) / CHAR_W))
    safe(function()
        layoutList()
        layoutPage(ui_.detail)
        layoutPage(ui_.recipe)
    end)
    -- save + rebuild the open page once the size stops changing
    if ui_.built then ui_.resizeSettle = 15 end
end

-- outer window size
function Browser.SetSize(w, h)
    if ui_.pwin then ui_.pwin:SetSize(w, h) end
end

function Browser.ResizeDone()
    safe(Browser.Refresh)
    if ui_.pwin and ui_.pwin.root then
        dbSet("RNEI_win_w", tostring(ui_.pwin.root.width))
        dbSet("RNEI_win_h", tostring(ui_.pwin.root.height))
    end
end

local function buildWindow()
    -- screen-level layer for our own floating button / drag capture layers
    local root = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_TOP)
    ui_.root = root

    -- The window frame (title bar, close X, dragging, edge/corner resizing) is
    -- a PrettyUI Window. Our pages are raw children of its content area,
    -- which PrettyUI supports ("content hosts stay in category 0 for raw
    -- native children"). Scrolling is off: the grid pages itself.
    local gameArea = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
    local outerW = math.max(MIN_W, tonumber(dbGet("RNEI_win_w") or "") or (WIN_W + FRAME_W))
    local outerH = math.max(MIN_H, tonumber(dbGet("RNEI_win_h") or "") or (WIN_H - VIEW_Y + FRAME_H))
    local savedX = tonumber(dbGet("RNEI_win_x") or "")
    local savedY = tonumber(dbGet("RNEI_win_y") or "")
    local pw = PUI.Window.new(gameArea, {
        categoryID = "auto",
        title = "RNEI - Item search",
        width = outerW, height = outerH,
        x = savedX or -math.floor(outerW / 2),
        y = savedY or -math.floor(outerH / 2),
        xAnchor = savedX and 0 or 0.5,
        yAnchor = savedY and 0 or 0.5,
        resizable = true,
        minWidth = MIN_W, minHeight = MIN_H,
        scrollable = false,
        -- off: it subscribes a VarTransmit watcher that keeps pointing at
        -- this window after a reload (we can't safely clean up in shutdown)
        respectInterfaceLock = false,
        onPositionChange = function(_, x, y)
            dbSet("RNEI_win_x", tostring(math.floor(x)))
            dbSet("RNEI_win_y", tostring(math.floor(y)))
        end,
    })
    ui_.pwin = puiTrack(pw, "window")
    ui_.win = pw.root
    -- PrettyUI has no resize callback, but its resize handles (and our own
    -- Browser.SetSize) go through window:SetSize, so wrap it on this instance
    local baseSetSize = PUI.Window.SetSize
    function pw.SetSize(self, w, h)
        baseSetSize(self, w, h)
        Browser.ApplyWindowSize()
    end
    local win = pw.content

    -- the two pages: item list and item details, swapped by Browser.ShowList /
    -- Browser.OpenDetails. Both cover the whole window, so child coordinates
    -- are the same as if they were placed on the window directly.
    local listView = newComp(ui.Layer, win)
    listView:SetPos(0, 0)
    listView:SetSize(0, 0, 1.0, 1.0)
    block(listView)
    ui_.listView = listView
    ui_.view = "list"
    hook(listView, ui.Hook.ONSCROLLWHEEL, onScrollWheel)

    local function setQuery(text)
        local q = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
        if q ~= query then
            query = q
            refilter()
        end
    end
    local search = PUI.TextField.new(listView, {
        x = PAD, y = 32 - VIEW_Y, width = winW - 2 * PAD - CLEAR_W - 4, height = 30,
        placeholder = "Search items...",
        maxLength = 50,
        onChange = function(_, _, text) setQuery(text) end,
    })
    ui_.search = search

    -- clear button at the end of the search bar (anchored to the right edge)
    PUI.SimpleButton.new(listView, "Clear", function()
        search:SetText("", false)
        setQuery("")
    end, { x = -(PAD + CLEAR_W), xAnchor = 1.0, y = 32 - VIEW_Y, width = CLEAR_W, height = 30 })

    -- shown instead of the grid while the search bar is empty
    local hint = newComp(ui.Text, listView)
    hint.font = FONT
    hint.content = col(COL_DIM, "Start typing to search items")
    centreText(hint)
    ui_.hint = hint
    block(hint)

    -- Page strip on the right of the grid: tiny up / down buttons with a
    -- column of page dots between them (current page bigger and bright).
    -- With more pages than fit, the dots show a window around the current
    -- page and the end dots shrink to hint there's more.
    local pager = { dots = {} }
    local MAX_DOTS, DOT_STEP, ARROW_H = 40, 12, PAGER_W
    -- PrettyUI's native arrow sprite buttons; .root is the native component
    pager.up = PUI.SpriteButton.new(listView, "ARROW_UP", function() scrollBy(-1) end,
        { size = PAGER_W }).root
    pager.down = PUI.SpriteButton.new(listView, "ARROW_DOWN", function() scrollBy(1) end,
        { size = PAGER_W }).root
    hook(pager.up, ui.Hook.ONSCROLLWHEEL, onScrollWheel)
    hook(pager.down, ui.Hook.ONSCROLLWHEEL, onScrollWheel)
    for i = 1, MAX_DOTS do
        -- the click area is a Layer the full strip width and one dot step
        -- tall (rectangles didn't receive clicks); the dot is drawn inside
        local hit = block(newComp(ui.Layer, listView))
        hit:SetSize(PAGER_W, DOT_STEP)
        hit.hidden = true
        local d = newRect(hit, 0, 0, 6, 6, Vector4.new(1, 1, 1, 0.3))
        local dot = { hit = hit, rect = d, page = 0 }
        hook(hit, ui.Hook.ONCLICK, function() goToPage(dot.page) end)
        hook(hit, ui.Hook.ONSCROLLWHEEL, onScrollWheel)
        pager.dots[i] = dot
    end

    function ui_.layoutPager(gridH)
        local x = winW - PAD - PAGER_W
        local top = GRID_Y - VIEW_Y
        pager.x, pager.top, pager.h = x, top, gridH
        pager.up:SetPos(x, top)
        pager.up:SetSize(PAGER_W, ARROW_H)
        pager.down:SetPos(x, top + gridH - ARROW_H)
        pager.down:SetSize(PAGER_W, ARROW_H)
        pager.dotTop = top + ARROW_H + 8
        pager.fit = math.max(1, math.min(MAX_DOTS,
            math.floor((gridH - 2 * ARROW_H - 16) / DOT_STEP)))
    end

    function ui_.updatePager()
        if not pager.fit then return end
        local total, cur = pageCount(), currentPage()
        local show = total > 1 and query ~= ""
        pager.up.hidden = not show
        pager.down.hidden = not show
        local n = math.min(total, pager.fit)
        local first = 0
        if total > n then
            first = math.max(0, math.min(cur - math.floor(n / 2), total - n))
        end
        -- centre the column of dots vertically in the strip
        local used = n * DOT_STEP
        local y0 = pager.dotTop + math.floor((pager.h - 2 * ARROW_H - 16 - used) / 2)
        for i, dot in ipairs(pager.dots) do
            if show and i <= n then
                local page = first + i - 1
                dot.page = page
                local size, colour = 6, Vector4.new(1, 1, 1, 0.3)
                if page == cur then
                    size, colour = 10, Vector4.new(1, 0.6, 0.12, 1)
                elseif (i == 1 and first > 0) or (i == n and first + n < total) then
                    size = 3   -- more pages beyond this end
                end
                dot.hit:SetPos(pager.x, y0 + (i - 1) * DOT_STEP)
                dot.rect:SetPos(math.floor((PAGER_W - size) / 2), math.floor((DOT_STEP - size) / 2))
                dot.rect:SetSize(size, size)
                dot.rect.colour = colour
                dot.hit.hidden = false
            else
                dot.hit.hidden = true
            end
        end
    end

    for i = 1, MAX_COLS * MAX_ROWS do
        tiles[i] = buildTile(listView, i)
    end


    local status = newComp(ui.Text, listView)
    status.font = FONT
    status:SetPos(PAD, GRID_Y + GRID_H + 6 - VIEW_Y)
    status:SetSize(winW - 2 * PAD, 22)
    status.content = ""
    ui_.status = status
    block(status)

    buildDetailView(win)
    buildRecipeView(win)
    Browser.ApplyWindowSize()   -- initial layout for the (possibly saved) size

end

---------------------------------------------------------------------------
-- Background item scan
---------------------------------------------------------------------------
-- Read the ids from objlist.lua (the pasted output of the `pan Obj` console
-- command). The first number on each line is taken as the item id.
local function loadIdList()
    local ok, text = pcall(require, "objlist")
    if not ok then
        print("[RNEI] objlist.lua not loaded: " .. tostring(text))
        return nil
    end
    if type(text) ~= "string" then return nil end
    local ids, seen = {}, {}
    for line in text:gmatch("[^\r\n]+") do
        local n = tonumber(line:match("^%s*(%d+)") or line:match("(%d+)"))
        if n and not seen[n] then
            seen[n] = true
            ids[#ids + 1] = n
        end
    end
    if #ids == 0 then return nil end
    table.sort(ids)
    return ids
end

---------------------------------------------------------------------------
-- Noted / lent variants
-- The API has no "noted"/"lent" flag, but in-game inspection of Abyssal whip
-- 4151 (normal) / 4152 (noted) / 13444 (lent) showed:
--   noted: stackType=1, no params, options [Drop]; normal is not stackable
--   lent:  not tradeable, value 0, options [Wield/Discard]; normal is tradeable
-- and 4178 / 14661 showed a third kind, "special" copies (quest / tutorial /
-- minigame props): not tradeable, only params DESTROYONDROP + NONBANKABLE, no
-- combat params; normal is tradeable
-- A variant always shares its name with the normal item, which has a lower id
-- and is found first, so only same-named items are inspected.
---------------------------------------------------------------------------
local FILTER_VARIANTS = true
local variantsSkipped = { noted = 0, lent = 0, special = 0 }

local function objFacts(objId)
    local f = {}
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then return f end
    pcall(function() f.stackable = (obj.stackType == 1) end)
    pcall(function() f.tradeable = obj.isTradeable end)
    pcall(function()
        local n = 0
        f.paramNames = {}
        for _, pt in pairs(obj.params) do
            n = n + 1
            local okN, name = pcall(function() return pt.configName end)
            if okN and name then f.paramNames[name] = true end
        end
        f.nparams = n
    end)
    pcall(function()
        for _, op in pairs(obj.interfaceOpNames) do
            local o = tostring(op):lower()
            if o == "discard" then f.discard = true end
            if o == "convert" then f.convert = true end
        end
    end)
    pcall(function() f.stockmarket = obj.isStockmarket end)
    return f
end

-- Old-style combat stats (stab / slash / crush) only remain on leftover copies
-- (house storage copies, pre-combat-update items); current items use the
-- COMBATV2_* params instead. Items with any of these are not listed at all.
local LEGACY_STAT_PARAMS = { "STABATTACK", "SLASHATTACK", "CRUSHATTACK",
                             "STABDEFENCE", "SLASHDEFENCE", "CRUSHDEFENCE" }
local legacyParams = nil   -- resolved ParamTypes (missing names skipped)

local function hasLegacyStats(objId)
    if legacyParams == nil then
        legacyParams = {}
        for _, name in ipairs(LEGACY_STAT_PARAMS) do
            local ok, pt = pcall(function() return config.Param[name] end)
            if ok and pt ~= nil then legacyParams[#legacyParams + 1] = pt end
        end
        print(formatStr("[RNEI] old-stat filter: {} of {} params found",
            #legacyParams, #LEGACY_STAT_PARAMS))
    end
    if #legacyParams == 0 then return false end
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then return false end
    for _, pt in ipairs(legacyParams) do
        local okH, has = pcall(function() return obj:HasParam(pt) end)
        if okH and has then return true end
    end
    return false
end

-- Degraded copies of degradeable gear (Elder rune longsword 45551 vs the fresh
-- 45549) have the same name; they carry ITEM_DEGRADE_USED (+ FIXEDSTATE) and
-- no recipe / GE data, while the fresh one has ITEM_DEGRADE_FRESHITEM.
-- Broken copies (Broken elder rune longsword 45552) carry ITEM_DEGRADE_BROKEN_ITEM.
local degradeParams = {}   -- name -> ParamType, or false if the client lacks it
local function hasDegradeParam(objId, name)
    if degradeParams[name] == nil then
        local ok, pt = pcall(function() return config.Param[name] end)
        degradeParams[name] = (ok and pt) or false
        print("[RNEI] degrade filter: " .. name .. (degradeParams[name] and " found" or " NOT found"))
    end
    local pt = degradeParams[name]
    if not pt then return false end
    local ok, obj = pcall(config.Obj.FromID, objId)
    if not ok or obj == nil then return false end
    local okH, has = pcall(function() return obj:HasParam(pt) end)
    return okH and has == true
end

-- First hidden item per name: lets noted / lent copies of a hidden item (e.g.
-- noted Broken elder rune longsword 45553) still be compared with it.
local hiddenBaseByName = {}

local function hideAs(item, reason)
    if hiddenBaseByName[item.lname] == nil then hiddenBaseByName[item.lname] = item end
    variantsSkipped[reason] = (variantsSkipped[reason] or 0) + 1
    hiddenByName[item.lname] = hiddenByName[item.lname] or {}
    table.insert(hiddenByName[item.lname], { id = item.id, reason = reason })
end

-- true if the item should be listed
local function acceptItem(item)
    if not FILTER_VARIANTS then return true end
    if hasLegacyStats(item.id) then hideAs(item, "old stats"); return false end
    if item.lname:find("(broken)", 1, true) then hideAs(item, "broken"); return false end
    if hasDegradeParam(item.id, "ITEM_DEGRADE_BROKEN_ITEM") then hideAs(item, "broken"); return false end
    if hasDegradeParam(item.id, "ITEM_DEGRADE_USED") then hideAs(item, "degraded"); return false end
    local base = nameIndex[item.lname] or hiddenBaseByName[item.lname]
    if base == nil or base == item then return true end
    base.facts = base.facts or objFacts(base.id)
    local f = objFacts(item.id)
    if f.stackable and f.nparams == 0 and base.facts.stackable == false then
        variantsSkipped.noted = variantsSkipped.noted + 1
        hiddenByName[item.lname] = hiddenByName[item.lname] or {}
        table.insert(hiddenByName[item.lname], { id = item.id, reason = "noted" })
        return false
    end
    if f.tradeable == false and base.facts.tradeable == true and not f.discard
        and f.paramNames and (f.paramNames.DESTROYONDROP or f.paramNames.NONBANKABLE) then
        variantsSkipped.special = variantsSkipped.special + 1
        hiddenByName[item.lname] = hiddenByName[item.lname] or {}
        table.insert(hiddenByName[item.lname], { id = item.id, reason = "special" })
        return false
    end
    if f.discard and f.tradeable == false and base.facts.tradeable == true then
        variantsSkipped.lent = variantsSkipped.lent + 1
        hiddenByName[item.lname] = hiddenByName[item.lname] or {}
        table.insert(hiddenByName[item.lname], { id = item.id, reason = "lent" })
        return false
    end
    return true
end

-- After the scan: for names with several items, hide obsolete copies
-- (pre-rework items whose only use is "Convert", e.g. Rune platebody 1127 vs
-- the real 45543, which has a *higher* id so the scan-time rules miss it) and
-- point the name at the best version (tradeable > on GE > most params).
local function itemScore(it)
    local f = it.facts or {}
    return (f.tradeable and 1000 or 0) + (f.stockmarket and 500 or 0) + (f.nparams or 0)
end

-- Why an untradeable same-named copy should be hidden (nil = keep it):
--   obsolete:      "Convert" option (pre-rework items, Rune platebody 1127)
--   house storage: POH_REAL_ITEM param (POH armour case / costume room copy,
--                  Rune platebody (g) 10798)
--   special:       DESTROYONDROP / NONBANKABLE, no Discard (quest / minigame
--                  props, Abyssal whip 4178 / 14661)
local function variantReason(f)
    if f.tradeable ~= false then return nil end
    local pn = f.paramNames or {}
    if f.convert then return "obsolete" end
    if pn.POH_REAL_ITEM then return "house storage" end
    if (pn.DESTROYONDROP or pn.NONBANKABLE) and not f.discard then return "special" end
    return nil
end

local function finalizeVariants()
    if not FILTER_VARIANTS then return end
    local groups = {}
    for _, it in ipairs(allItems) do
        local g = groups[it.lname]
        if g then g[#g + 1] = it else groups[it.lname] = { it } end
    end
    local removed = {}
    for lname, g in pairs(groups) do
        if #g > 1 then
            local hasReal = false
            for _, it in ipairs(g) do
                it.facts = it.facts or objFacts(it.id)
                if not it.facts.convert then hasReal = true end
            end
            local hasTradeable = false
            for _, it in ipairs(g) do
                if it.facts.tradeable == true then hasTradeable = true end
            end
            if hasReal and hasTradeable then
                for _, it in ipairs(g) do
                    local reason = variantReason(it.facts)
                    if reason then
                        removed[it] = true
                        variantsSkipped[reason] = (variantsSkipped[reason] or 0) + 1
                        hiddenByName[lname] = hiddenByName[lname] or {}
                        table.insert(hiddenByName[lname], { id = it.id, reason = reason })
                    end
                end
            end
            local best
            for _, it in ipairs(g) do
                if not removed[it] and (best == nil or itemScore(it) > itemScore(best)) then best = it end
            end
            if best then nameIndex[lname] = best end
        end
    end
    if next(removed) then
        local kept = {}
        for _, it in ipairs(allItems) do
            if not removed[it] then kept[#kept + 1] = it end
        end
        allItems = kept
    end
end

local function addItem(item)
    if not acceptItem(item) then return end
    allItems[#allItems + 1] = item
    nameIndex[item.lname] = nameIndex[item.lname] or item
end

local function scanStep()
    if scan.done then return end

    local firstNew = #allItems + 1
    if scan.ids then
        -- known id list from `pan Obj`
        local stop = math.min(scan.pos + SCAN_PER_TICK - 1, #scan.ids)
        for i = scan.pos, stop do
            local item = lookupItem(scan.ids[i])
            if item then addItem(item) end
        end
        scan.pos = stop + 1
        scan.nextId = (scan.ids[stop] or 0) + 1
        if scan.pos > #scan.ids then scan.done = true end
    else
        -- no list: probe ids until a long run of empty ones
        local stop = scan.nextId + SCAN_PER_TICK
        while scan.nextId < stop do
            local item = lookupItem(scan.nextId)
            scan.nextId = scan.nextId + 1
            if item then
                addItem(item)
                scan.misses = 0
            else
                scan.misses = scan.misses + 1
            end
            if scan.misses >= MAX_MISSES or scan.nextId > MAX_ID then
                scan.done = true
                break
            end
        end
    end

    -- add newly found matches without resetting the user's scroll position
    local visibleEnd = (scrollRow + ROWS) * COLS
    local needRender = false
    for i = firstNew, #allItems do
        local item = allItems[i]
        if matches(item) then
            results[#results + 1] = item
            if #results <= visibleEnd then needRender = true end
        end
    end

    if needRender then render() else updateStatus() end

    if scan.done then
        finalizeVariants()
        local keepRow = scrollRow
        refilter()
        scrollRow = keepRow
        render()
        -- (not unsubscribing here: removing a handler from inside its own
        -- event callback is a likely crash; scanStep just returns early now)
        print(formatStr("[RNEI] Item scan complete: {} items (last id probed {}), hidden {} noted + {} lent + {} special + {} obsolete + {} house storage + {} old stats + {} degraded + {} broken",
            #allItems, scan.nextId - 1, variantsSkipped.noted, variantsSkipped.lent, variantsSkipped.special,
            variantsSkipped.obsolete or 0, variantsSkipped["house storage"] or 0, variantsSkipped["old stats"] or 0,
            variantsSkipped.degraded or 0, variantsSkipped.broken or 0))
    end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Right-click "Search on RNEI"
-- MiniMenu:Add(label, action, ...) is only allowed inside Event.MiniMenuReady,
-- which fires every logic tick while the menu is closed. We add one entry per
-- distinct item found in the menu (backpack/bank items expose
-- entry.componentData.objConfig, ground items expose entry.objData.config).
---------------------------------------------------------------------------
local MENU_LABEL = "Search on RNEI"

function Browser.SearchFor(text)
    if not ui_.win then return end
    Browser.Show()
    Browser.ShowList()
    pcall(function() ui_.search:SetText(text or "", false) end)
    query = (text or ""):lower()
    refilter()
end

local function entryObj(entry)
    local obj
    pcall(function()
        if entry.componentData ~= nil and entry.componentData.objConfig ~= nil then
            obj = entry.componentData.objConfig
        elseif entry.objData ~= nil and entry.objData.config ~= nil then
            obj = entry.objData.config
        end
    end)
    return obj
end

local function onMiniMenuReady(e)
    local menu = (type(e) == "table" or type(e) == "userdata") and e.miniMenu or nil
    if menu == nil then return end
    local entries, count = menu.entries, menu.entryCount
    local added = {}
    for i = 1, count do
        local entry = entries[i]
        local okLabel, verb = pcall(function() return entry.verbText end)
        if okLabel and verb == MENU_LABEL then return end   -- already added
        local obj = entryObj(entry)
        if obj ~= nil then
            local okName, name = pcall(function() return obj.name end)
            if okName and type(name) == "string" and name ~= "" and not added[name] then
                added[name] = true
                menu:Add(MENU_LABEL, Browser.SearchFor, name)
            end
        end
    end
end

---------------------------------------------------------------------------
-- Ribbon button (plugin.json "hasRibbonIcon": true)
-- Clicking RNEI's ribbon button in the game's "Plugins" floating window fires
-- Event.ContentLayerReady with an empty layer (cleared before every call) to
-- fill. Experiment: show a small launcher there and log the layer's size, to
-- see how much room the game's window gives us and how that window behaves.
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Floating button: a small always-on-screen "RNEI" button (toggles the
-- window) with a grip on its left to drag it around. Switched on / off from
-- the plugins window; state and position saved in PersistentDB.
---------------------------------------------------------------------------
local function buildFloat()
    if ui_.float or not ui_.root then return end
    local f = block(ui.Layer.new(ui_.root))
    f:SetSize(FLOAT_W, FLOAT_H)
    local x = tonumber(dbGet("RNEI_float_x") or "") or 300
    local y = tonumber(dbGet("RNEI_float_y") or "") or 120
    f:SetPos(x, y)
    local b = ui.Button.new(f)
    b.stylesheetID = id.StyleSheet.BUTTON_DEFAULT
    b:SetPos(0, 0)
    b:SetSize(FLOAT_W, FLOAT_H)
    b.label = "RNEI"
    block(b)
    ui_.float = f

    -- An invisible screen-level layer over the whole button takes the mouse
    -- (same trick as the window's title bar): press + move drags it, press +
    -- release without moving opens / closes RNEI (see stopDrag).
    local g = block(ui.Layer.new(ui_.root))
    hook(g, ui.Hook.ONCLICK, function() startDrag("float grip", "float") end)
    hook(g, ui.Hook.ONRELEASE, function() stopDrag("float release") end)
    hook(g, ui.Hook.ONDRAGCOMPLETE, function() stopDrag("float drag complete") end)
    ui_.floatGrip = g
end

local function placeFloatGrip()
    local f, g = ui_.float, ui_.floatGrip
    if not f or not g or drag then return end
    pcall(function()
        g:SetPos(f.x, f.y)
        g:SetSize(FLOAT_W, FLOAT_H)
        g.hidden = f.hidden
        g:MoveToFront()
    end)
end

function Browser.FloatMoved()
    if not ui_.float then return end
    dbSet("RNEI_float_x", tostring(ui_.float.x))
    dbSet("RNEI_float_y", tostring(ui_.float.y))
    placeFloatGrip()
end

function Browser.SetFloating(on)
    dbSet("RNEI_float_on", on and "1" or "0")
    if on then buildFloat() end
    if ui_.float then
        ui_.float.hidden = not on
        placeFloatGrip()
    end
end

local function floatingOn() return dbGet("RNEI_float_on") == "1" end

local function onContentLayerReady(e)
    local layer = e and e.component
    if layer == nil then
        print("[RNEI] ribbon: ContentLayerReady had no component")
        return
    end

    -- PrettyUI view filling the plugins window panel; controls flow top-down
    local ok, err = pcall(function()
        if ui_.ribbonView then pcall(function() ui_.ribbonView:Destroy() end) end
        local view = PUI.SimpleView.new(layer, {
            categoryID = "auto", x = 8, y = 8, width = -16, height = -16,
            widthAnchor = 1, heightAnchor = 1, scrollable = false,
        })
        ui_.ribbonView = puiTrack(view, "ribbon view")
        view:AddTitle("RNEI - item search")
        view:AddFancyButton("Open RNEI", function()
            Browser.ShowList()
            Browser.Show()
        end, { variant = "positive" })
        local check = view:AddCheckboxButton({
            { text = "Show floating RNEI button", value = "float", selected = floatingOn() },
        }, {
            width = view.contentWidth,   -- panel width, not the text's
            onChange = function(_, _, _, selected) Browser.SetFloating(selected == true) end,
        })
        -- PrettyUI 1.3.3 fixes checkbox labels to one 22 px line (maxLines is
        -- a 1.4.0 option), so let this label wrap onto two lines by hand
        pcall(function()
            local H = 40
            local item = check.items[1]
            check.root:SetSize(view.contentWidth, H)
            item.row:SetSize(0, H, 1.0)
            item.label.maxLines = 2
            item.label:SetSize(-22, H, 1.0)
            item.box:SetPos(0, math.floor((H - 14) / 2))
        end)
    end)
    if not ok then print("[RNEI] plugins window panel failed: " .. tostring(err)) end
end

---------------------------------------------------------------------------
-- Lifecycle
-- Reloading (prl) crashes the client. To find where, every startup/shutdown
-- step writes a breadcrumb to PersistentDB first; the next start prints the
-- last breadcrumbs reached, so a crash can be pinned to one step.
---------------------------------------------------------------------------
local CRUMB_START    = "RNEI_crumb_start"
local CRUMB_SHUTDOWN = "RNEI_crumb_shutdown"
local alive = true    -- set false on shutdown; every handler checks it

local function crumb(key, step) dbSet(key, step) end

-- Wrap an event handler so it does nothing once the plugin is shutting down,
-- even if the client keeps calling it.
local function live(fn)
    return function(...)
        if not alive then return end
        local res = table.pack(xpcall(fn, traceback, ...))
        if not res[1] then logError("handler", tostring(res[2])); return end
        return table.unpack(res, 2, res.n)
    end
end

function Browser.Start()
    print("[RNEI] starting")
    local lastStart, lastStop = dbGet(CRUMB_START), dbGet(CRUMB_SHUTDOWN)
    print(formatStr("[RNEI] previous run - last startup step: {}, last shutdown step: {}",
        tostring(lastStart), tostring(lastStop)))
    dbSet(CRUMB_SHUTDOWN, "not run")
    local off = {}
    for k, v in pairs(FEATURES) do if not v then off[#off + 1] = k end end
    if #off > 0 then print("[RNEI] features OFF: " .. table.concat(off, ", ")) end

    if guardCrashedLastTime(GUARD_ICON, "Setting item icons") then
        iconState = "off"
    end

    crumb(CRUMB_START, "load id list")
    scan.ids = loadIdList()
    scan.pos = 1
    if scan.ids then
        print(formatStr("[RNEI] Loading {} item ids from objlist.lua", #scan.ids))
    else
        print("[RNEI] objlist.lua is empty - scanning item ids instead (run 'pan Obj' and paste into objlist.lua for an exact list)")
    end

    crumb(CRUMB_START, "build window")
    if not safe(buildWindow) then
        print("[RNEI] building the window failed - see RNEI_errlog; stopping here")
        return
    end
    ui_.built = true
    -- start closed: it only opens when asked (Alt+R, plugins window, floating
    -- button, right-click "Search on RNEI")
    Browser.Hide()
    crumb(CRUMB_START, "first render")
    render()
    if floatingOn() then safe(Browser.SetFloating, true) end

    crumb(CRUMB_START, "subscribe Logic")
    if FEATURES.scan then Event.Logic.Subscribe("RNEI_scan", live(function() safe(scanStep) end)) end
    crumb(CRUMB_START, "subscribe Draw")
    if FEATURES.drag then
        Event.Draw.Subscribe("RNEI_drag", live(function() safe(onDrawFrame) end))
    end

    -- Alt+R toggles the window (no keybind API exists; this listens to KeyDown).
    crumb(CRUMB_START, "subscribe KeyDown")
    if FEATURES.hotkey then Event.KeyDown.Subscribe("RNEI_key", live(function(e)
        pcall(function()
            if e.isRepeat then return end
            local altDown = (e.modifiers & 4) ~= 0        -- ModifierKey.ALT = 4
            local rKey = (GameKey and GameKey.R) or 65     -- GameKey.A = 48
            if altDown and e.gameKey == rKey then Browser.Toggle() end
        end)
    end)) end

    crumb(CRUMB_START, "subscribe ContentLayerReady")
    if FEATURES.ribbon then
        Event.ContentLayerReady.Subscribe("RNEI_ribbon", live(function(e)
            safe(onContentLayerReady, e)
        end))
    end

    crumb(CRUMB_START, "subscribe MiniMenuReady")
    local menuErrorShown = false
    if FEATURES.menu then Event.MiniMenuReady.Subscribe("RNEI_menu", live(function(e)
        local ok, err = pcall(onMiniMenuReady, e)
        if not ok and not menuErrorShown then
            menuErrorShown = true
            print("[RNEI] right-click menu: " .. tostring(err))
        end
    end)) end
    crumb(CRUMB_START, "ready")
    print("[RNEI] ready")
end

-- Called by the client when the plugin is disabled/reloaded (must be global).
-- Do NOT call Event.X.Unsubscribe or Destroy() here: breadcrumbs showed
-- Event.Logic.Unsubscribe inside PluginShutdown crashes the client (the
-- client cleans up plugin subscriptions itself). Handlers are neutralised by
-- `alive = false` instead.
function PluginShutdown()
    alive = false
    drag = nil
    scan.done = true
    -- PrettyUI-owned components outlive us unless destroyed (see puiOwned)
    crumb(CRUMB_SHUTDOWN, "destroying PrettyUI objects")
    puiDestroyAll("shutdown")
    crumb(CRUMB_SHUTDOWN, "done (crash is after our shutdown code)")
end

Browser.Start()
return Browser
