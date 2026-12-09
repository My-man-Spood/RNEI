-- Background work spread over logic ticks, so long jobs (the item scan, map
-- icon and quest probing) never stall a frame.
--
-- A task is a step function: each call does one small piece of work and
-- returns true once the task is finished. Tasks.Tick() keeps calling the
-- oldest unfinished task's step until this tick's time budget is used up.
--
-- Why not coroutines: game API calls made from a coroutine run on that
-- coroutine's Lua thread, and the client crashed (native access violations)
-- soon after such a thread finished and was freed. Step functions keep every
-- API call on the client's own Lua thread.
--
-- When a task's result is needed right away (e.g. map icons for the page
-- being opened), Tasks.Finish(task) runs the rest of it immediately.

local Settings = require("rnei/settings")
local Log = require("rnei/log")
local Store = require("rnei/store")

local Tasks = {}

-- The budget is measured with os.clock (on Windows: wall-clock time, about
-- 1 ms resolution). Without os.clock, a fixed number of steps runs per tick.
local clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or nil
local STEPS_PER_TICK_WITHOUT_CLOCK = 100

-- Breadcrumb: which task ran last, in case one crashes the client.
local CRUMB_TASK = "RNEI_crumb_task"

local queue = {}   -- tasks waiting to run, oldest first

-- A task that hasn't started yet. Queue it with Tasks.Run, or run it all at
-- once with Tasks.Finish.
function Tasks.New(name, step)
    return { name = name, step = step, started = false, done = false }
end

-- Queues a task to run in the background.
function Tasks.Run(task)
    queue[#queue + 1] = task
    return task
end

function Tasks.Start(name, step)
    return Tasks.Run(Tasks.New(name, step))
end

-- One step. A step that raises an error ends its task.
local function runStep(task)
    if not task.started then
        task.started = true
        Store.Crumb(CRUMB_TASK, task.name .. ": running")
    end
    local ok, finished = pcall(task.step)
    if not ok then Log.Error("task " .. task.name, finished) end
    if not ok or finished then
        task.done = true
        Store.Crumb(CRUMB_TASK, task.name .. ": done")
    end
end

-- Runs queued tasks until this tick's budget is used. Call once per logic tick.
function Tasks.Tick()
    local deadline = clock and (clock() + Settings.BACKGROUND_MS / 1000)
    local steps = 0
    while queue[1] do
        local task = queue[1]
        if task.done then
            table.remove(queue, 1)
        else
            runStep(task)
            steps = steps + 1
            if clock then
                if clock() >= deadline then return end
            elseif steps >= STEPS_PER_TICK_WITHOUT_CLOCK then
                return
            end
        end
    end
end

-- Runs the rest of a task right now.
function Tasks.Finish(task)
    while not task.done do runStep(task) end
end

return Tasks
