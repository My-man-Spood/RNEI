-- Reading game API values that may raise errors (undocumented fields,
-- missing configs), without creating a closure per call. The item scan
-- calls these tens of thousands of times, and a `pcall(function() ... end)`
-- per call left garbage that made the garbage collector stall frames.

local Safe = {}

local function index(object, key)
    return object[key]
end

local function callMethod(object, method, ...)
    return object[method](object, ...)
end

-- object[key] and true, or nil and false if reading it raised an error.
function Safe.Read(object, key)
    local ok, value = pcall(index, object, key)
    if ok then return value, true end
    return nil, false
end

-- object:method(...) and true, or nil and false if it raised an error.
function Safe.Call(object, method, ...)
    local ok, value = pcall(callMethod, object, method, ...)
    if ok then return value, true end
    return nil, false
end

return Safe
