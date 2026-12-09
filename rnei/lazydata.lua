-- Loading of the big generated data files (recipes.lua, shops.lua,
-- drops.lua) on first use, indexed by lowercased item name.

local Log = require("rnei/log")

local LazyData = {}

function LazyData.Key(itemName)
    return (itemName or ""):lower()
end

-- Adds value to the list index[key]. A value already at the end of the list
-- isn't added again (a recipe can list the same item twice).
function LazyData.Append(index, key, value)
    local list = index[key]
    if not list then
        list = {}
        index[key] = list
    end
    if list[#list] ~= value then list[#list + 1] = value end
end

-- Returns a loader whose Get() requires `moduleName` on the first call and
-- returns buildIndex(data); later calls return the same index. If loading
-- fails, Get() returns nil and loader.error holds the message.
function LazyData.New(moduleName, buildIndex)
    local loader = { index = nil, error = nil }

    function loader.Get()
        if loader.index == nil and loader.error == nil then
            local ok, result = pcall(function() return buildIndex(require(moduleName)) end)
            if ok then
                loader.index = result
            else
                loader.error = tostring(result)
                Log.Info("could not load {}.lua: {}", moduleName, loader.error)
            end
        end
        return loader.index
    end

    return loader
end

return LazyData
