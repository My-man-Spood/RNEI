-- The settings page, opened with the gear in the window's title bar:
-- options grouped in sections, each a PrettyUI checkbox with a grey
-- description under it (shown always: tooltips need a PrettyUI content host,
-- which a page's raw layer isn't). Values are saved by prefs.lua.
--
-- To add an option: a default in prefs.lua, an entry in SECTIONS, and code
-- that reads Prefs.Get(name) (and reacts in a Prefs.OnChange listener).

local Log = require("rnei/log")
local Widgets = require("rnei/widgets")
local Layout = require("rnei/layout")
local Fonts = require("rnei/fonts")
local Text = require("rnei/text")
local Nav = require("rnei/nav")
local Prefs = require("rnei/prefs")

local SettingsPage = {}

local SECTIONS = {
    {
        title = "Search filters",
        options = {
            {
                pref = "hideUncraftableCounts",
                label = "Hide item charges",
                description = "Hides doses and charges with no recipe, shop or drop of their own, e.g. Prayer renewal (1)",
            },
        },
    },
}

local PAD, LINE_H = Layout.PAD, Layout.LINE_H
local CHECK_H = 26
local MAX_DESCRIPTION_LINES = 3
local DIVIDER = Vector4.new(1, 1, 1, 0.25)

local view
local title
local sections = {}   -- { header =, line =, options = { {checkbox =, description =, spec =} } }

local function buildOption(spec)
    local option = { spec = spec }
    local choice = { text = spec.label, value = spec.pref, selected = Prefs.Get(spec.pref) == true }
    local options = {
        x = PAD, y = 0, width = 300,
        onChange = function(_, _, changedValue, selected)
            Log.Try("setting " .. tostring(changedValue), Prefs.Set, changedValue, selected == true)
        end,
    }
    local ok, checkbox = pcall(prettyui.CheckboxButton.new, view, { choice }, options)
    if not ok then
        Log.Error("settings checkbox " .. spec.pref, tostring(checkbox))
        checkbox = nil
    end
    option.checkbox = checkbox
    option.description = Widgets.NewText(view, Text.Colour(Text.GREY, spec.description))
    -- the client wraps text at spaces when maxLines allows (as on item tiles)
    pcall(function() option.description.maxLines = MAX_DESCRIPTION_LINES end)
    return option
end

function SettingsPage.Build(parent)
    view = Widgets.NewFullLayer(parent)
    view.hidden = true
    prettyui.SpriteButton.new(view, "BACK", function() Nav.Back() end,
        { x = PAD, y = Layout.TOOLBAR_Y + 2, size = 24 })
    title = Widgets.NewText(view, "Settings", Fonts.BOLD)

    for _, spec in ipairs(SECTIONS) do
        local section = {
            header = Widgets.NewText(view, Text.Colour(Text.ORANGE, spec.title), Fonts.BOLD),
            line = Widgets.NewRect(view, DIVIDER),
            options = {},
        }
        for _, optionSpec in ipairs(spec.options) do section.options[#section.options + 1] = buildOption(optionSpec) end
        sections[#sections + 1] = section
    end

    -- the page has nothing to load: Open only refreshes the checkboxes
    Nav.Register("settings", { view = view, Open = function()
        for _, section in ipairs(sections) do
            for _, option in ipairs(section.options) do
                if option.checkbox then
                    pcall(option.checkbox.SetSelected, option.checkbox, option.spec.pref, Prefs.Get(option.spec.pref) == true)
                end
            end
        end
    end })
end

-- Moves a PrettyUI control (its root component) to x, y.
local function move(control, x, y, w, h)
    pcall(function()
        local root = control.root or control.component
        root:SetPos(x, y)
        if w then root:SetSize(w, h) end
    end)
end

function SettingsPage.Layout(w, _)
    local innerW = w - 2 * PAD
    Widgets.Place(title, PAD + 34, Layout.TOOLBAR_Y + 3, innerW - 34, LINE_H)
    local y = Layout.BODY_TOP
    for _, section in ipairs(sections) do
        Widgets.Place(section.header, PAD, y, innerW, LINE_H)
        Widgets.Place(section.line, PAD, y + LINE_H + 2, innerW, 1)
        y = y + LINE_H + 10
        for _, option in ipairs(section.options) do
            if option.checkbox then move(option.checkbox, PAD, y, innerW, CHECK_H) end
            -- room for as many lines as the client will wrap it into (estimated)
            local textW = innerW - 28
            local lines = #Text.Wrap(option.spec.description, math.max(10, math.floor(textW / Layout.CHAR_W) - 2))
            lines = math.min(lines, MAX_DESCRIPTION_LINES)
            Widgets.Place(option.description, PAD + 28, y + CHECK_H, textW, lines * LINE_H)
            y = y + CHECK_H + lines * LINE_H + 8
        end
        y = y + 12
    end
end

-- Opens the settings page (from the gear button).
function SettingsPage.Open()
    local current = Nav.Current()
    if current and current.page == "settings" then return end   -- already open
    Nav.Open({ page = "settings", arg = true })
end

return SettingsPage
