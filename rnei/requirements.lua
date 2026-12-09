-- Requirement text coloured for the player: green if met, red if not, plain
-- if it can't be checked (not logged in, unknown skill or quest).

local Log = require("rnei/log")
local Text = require("rnei/text")

local Requirements = {}

---------------------------------------------------------------------------
-- Skill levels
---------------------------------------------------------------------------
-- skill name -> SkillType names to try (default: the name in capitals)
local SKILL_TYPE_ALIASES = { constitution = { "CONSTITUTION", "HITPOINTS" } }

local function playerLevel(skillName)
    local name = (skillName or ""):lower()
    local typeNames = SKILL_TYPE_ALIASES[name] or { (name:upper():gsub("%s+", "_")) }
    for _, typeName in ipairs(typeNames) do
        local ok, level = pcall(function()
            if not Player.IsAvailable() then return nil end
            local skill = SkillType[typeName]
            if skill == nil then return nil end
            return math.max(Player.GetLevelCapped(skill) or 0, Player.GetLevelGameplay(skill) or 0)
        end)
        if ok and type(level) == "number" and level > 0 then return level end
    end
    return nil
end

-- "lvl 98", coloured by whether the player has it.
function Requirements.LevelText(skillName, required)
    local text = "lvl " .. tostring(required)
    local have, need = playerLevel(skillName), tonumber(required)
    if have == nil or need == nil then return text end
    return Text.Colour(have >= need and Text.GREEN or Text.RED, text)
end

---------------------------------------------------------------------------
-- Quests
-- There is no list API, so quest ids are probed once, on first use.
-- QuestType has name, iconID and hasStartedQuest / hasFinishedQuest.
---------------------------------------------------------------------------
local QUEST_MAX_ID     = 5000
local QUEST_MAX_MISSES = 300
local MIN_QUEST_NAME   = 4   -- shorter names match too much by accident

local quests = nil           -- { {lname=, quest=}, ... }, longest name first
local anyQuestIcon = nil     -- a valid quest sprite, for texts without a match

local function questIcon(quest)
    local ok, icon = pcall(function() return quest.iconID end)
    if ok and type(icon) == "number" and icon >= 0 then return icon end
    return nil
end

local function loadQuests()
    quests = {}
    local misses, questId = 0, 0
    while misses < QUEST_MAX_MISSES and questId < QUEST_MAX_ID do
        local ok, quest, name = pcall(function()
            local q = config.Quest.FromID(questId)
            return q, q.name
        end)
        if ok and type(name) == "string" and name ~= "" and name ~= "null" then
            misses = 0
            quests[#quests + 1] = { lname = Text.StripTags(name):lower(), quest = quest }
            anyQuestIcon = anyQuestIcon or questIcon(quest)
        else
            misses = misses + 1
        end
        questId = questId + 1
    end
    -- longest first, so "Recipe for Disaster: ..." wins over "Recipe for Disaster"
    table.sort(quests, function(a, b) return #a.lname > #b.lname end)
    Log.Debug("quests: {} found", #quests)
end

-- Quest names found in the text, as { first=, last=, quest= } in text order.
-- Each character belongs to at most one match.
local function findQuests(text)
    local lower = text:lower()
    local matches, taken = {}, {}
    for _, entry in ipairs(quests) do
        if #entry.lname >= MIN_QUEST_NAME then
            local first, last = lower:find(entry.lname, 1, true)
            if first then
                local free = true
                for i = first, last do
                    if taken[i] then free = false break end
                end
                if free then
                    for i = first, last do taken[i] = true end
                    matches[#matches + 1] = { first = first, last = last, quest = entry.quest }
                end
            end
        end
    end
    table.sort(matches, function(a, b) return a.first < b.first end)
    return matches
end

local function questMet(quest, startedIsEnough)
    local okFinished, finished = pcall(function() return quest.hasFinishedQuest end)
    if not okFinished or type(finished) ~= "boolean" then return nil end
    if finished then return true end
    local okStarted, started = pcall(function() return quest.hasStartedQuest end)
    return (startedIsEnough and okStarted and started == true) and true or false
end

-- Colours the quest names in a requirement text. "Partial completion of X",
-- "Started X" and "During X" only need the quest started; anything else
-- needs it finished. Returns the text, the icon sprite (or nil) and whether
-- any quest was found.
function Requirements.QuestText(requirement)
    if quests == nil then Log.Try("loading quests", loadQuests) end
    local matches = findQuests(requirement)
    if #matches == 0 then return requirement, nil, false end

    local lower = requirement:lower()
    local startedIsEnough = lower:find("partial") or lower:find("start") or lower:find("during")
    local parts, pos, icon = {}, 1, nil
    for _, match in ipairs(matches) do
        parts[#parts + 1] = requirement:sub(pos, match.first - 1)
        local name = requirement:sub(match.first, match.last)
        local met = questMet(match.quest, startedIsEnough)
        if met ~= nil then name = Text.Colour(met and Text.GREEN or Text.RED, name) end
        parts[#parts + 1] = name
        pos = match.last + 1
        icon = icon or questIcon(match.quest)
    end
    parts[#parts + 1] = requirement:sub(pos)
    return table.concat(parts), icon or anyQuestIcon, true
end

return Requirements
