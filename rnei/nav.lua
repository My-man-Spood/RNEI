-- Navigation between the window's pages: the item list, then item pages and
-- recipe pages opened from it (list -> item -> recipe -> item ...). Back
-- returns to the previous page; going to the list clears the history.
--
-- Pages register themselves: Nav.Register(name, { view = layer, Open = fn }).
-- The list page has no Open; the others are opened with an argument (an
-- item or a recipe), which is how links in rows refer to them:
-- { page = "item", arg = item }.

local Nav = {}

local pages = {}       -- name -> { view =, Open = }
local history = {}     -- earlier { page =, arg = }, oldest first
local current = nil    -- the open { page =, arg = }; nil on the list
local showWindow = function() end

function Nav.Register(name, page)
    pages[name] = page
end

-- Called whenever a page is opened, to show the window.
function Nav.SetShowWindow(fn)
    showWindow = fn
end

local function showOnly(name)
    for pageName, page in pairs(pages) do
        page.view.hidden = pageName ~= name
    end
end

-- The open page's link ({ page =, arg = }), or nil on the list.
function Nav.Current()
    return current
end

-- Opens a link. isBack: don't add the page being left to the history.
function Nav.Open(link, isBack)
    local page = link and pages[link.page]
    if page == nil or page.Open == nil or link.arg == nil then return end
    if current and not isBack then history[#history + 1] = current end
    current = link
    page.Open(link.arg)
    showOnly(link.page)
    showWindow()
end

function Nav.Home()
    history, current = {}, nil
    showOnly("list")
end

function Nav.Back()
    local previous = table.remove(history)
    if previous then Nav.Open(previous, true) else Nav.Home() end
end

-- Re-opens the current page, e.g. to re-shorten its text after a resize.
function Nav.Refresh()
    if current then Nav.Open(current, true) end
end

return Nav
