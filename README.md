# RNEI

A RuneScape (beta client) Lua plugin for searching the game's items and seeing
where each one comes from (crafting recipes, shops, monster drops) and what it
is used in. Recipe, shop, drop, examine text and GE price data come from the
[RuneScape Wiki](https://runescape.wiki) (CC BY-NC-SA 3.0).

Requires the **PrettyUI** plugin (`requiredDependencies` in `plugin.json`).

## Using it

- **Alt+R** opens / closes the search window.
- Right-click an item (backpack, bank, ground) → **Search on RNEI** opens that item's page; Back shows the search results for its name.
- The plugins window's RNEI panel has an **Open RNEI** button and a
  **floating button** toggle.
- The gear right of Clear opens the settings (search filters).
- Click a tile for the item page; click a recipe row for the recipe page;
  click items in a recipe to follow them. The back arrow returns.

## Layout

```
main.lua            startup, event subscriptions, PluginShutdown
rnei/               the plugin's code (one module per concern, see below)
recipes.lua         generated data (tools/build_recipes.py)
shops.lua, drops.lua  generated data (tools/build_sources.py)
items.lua, prices.lua generated data (tools/build_items.py)
objlist.lua         optional: paste the `pan Obj` console output here
resources/          ribbon icon, skill icons, spell / process icons, property icons
tools/              data builders, icon downloaders, checks
```

| Module | What it does |
|---|---|
| `settings` | Debug switch, feature switches, variant filter switch |
| `store`, `log` | PersistentDB values, breadcrumbs, the saved error log |
| `owned` | Ownership of PrettyUI components (destroyed on shutdown) |
| `settingspage`, `prefs` | Settings page (title bar gear) and the options it saves |
| `searchfilters` | Optional search filters, e.g. potion doses / jewellery charges without a recipe |
| `catalog`, `variants` | Background item scan; hiding noted / lent / degraded copies |
| `tasks`, `safe` | Time-budgeted background work (step functions); error-safe API reads |
| `recipedb`, `sourcedb`, `itemdb`, `lazydata` | Lazy-loaded recipe, shop, drop, examine text and GE price lookups |
| `window`, `nav` | The PrettyUI window and page navigation |
| `listpage`, `pager` | Search bar, item grid, page strip |
| `itempage`, `recipepage`, `twocolumn` | The two detail pages and their shared frame |
| `rowlist`, `rows` | Scrollable row lists and the rows they show |
| `properties` | Item page icon row: equipable, tradeable, disassembly, noteable, stackable, quest item |
| `icons`, `requirements` | Row icons; level / quest text coloured for the player |
| `widgets`, `text`, `fonts`, `layout` | UI, string, font and size helpers |
| `floatbutton`, `ribbon`, `minimenu` | Floating button (shows scan progress), plugins-window panel, right-click entry |
| `diagnostics` | Debug button output (only with `Settings.DEBUG`) |
| `probe` | One-off storage / HTTP limits test (only with `Settings.PROBE`) |

## Development

- After editing Lua, run `bash tools/check_lua.sh`: a syntax check plus a list
  of unexpected globals (usually a typo). It needs Lua 5.4's `luac` on `PATH`
  or in `$LUAC`.
- Errors caught at runtime are saved in the game's plugin storage. Read
  them, and the startup / shutdown breadcrumbs, with `python tools/read_errlog.py`.
- **Never unsubscribe events or destroy RNEI's own components in
  `PluginShutdown`**: it crashes the client on reload (`prl`). See the top of
  `main.lua`.
- Rebuild the data with `python tools/build_recipes.py`,
  `python tools/build_sources.py` and `python tools/build_items.py` (add `--refresh` to re-download; downloads
  are cached in `tools/cache/`). Icons: `tools/fetch_skill_icons.sh`,
  `tools/fetch_process_icons.py`, `tools/fetch_property_icons.py` (needs Pillow), `tools/make_ribbon_icon.py`.
