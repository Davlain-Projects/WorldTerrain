-- Run with the Forever profile of wow-ui-sim using --exec-lua @<this file> dump-tree.
-- The simulator loads the project TOC without Questie or SNet. Inject only the
-- character's active quest log because it has no live server.
ToggleWorldMap()
-- Observed NPC markers are off by default; this scenario checks them.
WorldTerrainSettings.layers = WorldTerrainSettings.layers or {}
WorldTerrainSettings.layers.npcs = true
WorldMapFrame.mapID = 1415
WorldTerrainToggle:Click()
local overlay = WorldTerrainOverlay
local viewer
for _, child in ipairs({ overlay:GetChildren() }) do
    if child.SetTerrain then viewer = child end
end
assert(viewer and overlay:IsVisible())

local active = true
C_QuestLog.GetNumQuestLogEntries = function() return active and 1 or 0 end
C_QuestLog.GetInfo = function(index)
    if active and index == 1 then return { questID = 7, title = "Atlas quest fixture" } end
end
C_QuestLog.GetQuestsOnMap = function() return {} end
C_QuestLog.GetQuestObjectives = function() return { { text = "Active objective", finished = false } } end
local ready = false
C_QuestLog.ReadyForTurnIn = function() return ready end
C_QuestLog.IsComplete = function() return ready end
C_QuestLog.IsQuestFlaggedCompleted = function() return false end
C_QuestLog.IsOnQuest = function(questID) return active and questID == 7 end

local function update()
    viewer:GetScript("OnUpdate")(viewer, 1 / 20)
    overlay:GetScript("OnUpdate")(overlay, 0.26)
end

local function findPins(kind, questID)
    local found = {}
    local function inspect(pin)
        if pin and pin.kind == kind and (not questID or pin.questID == questID)
            and pin.source:find("EG Link", 1, true) then
            found[#found + 1] = pin
        end
    end
    for _, parent in ipairs({ viewer:GetAnnotationLayer():GetChildren() }) do
        for _, child in ipairs({ parent:GetChildren() }) do
            if child:IsVisible() then
                inspect(child.pin)
                for _, nearby in ipairs(child.nearby or {}) do inspect(nearby) end
            end
        end
    end
    return found
end

local function showNorthshire()
    -- Real Northshire observation, from the dataset's world coordinates.
    viewer:SetTerrain("Azeroth", 0.5063, 0.759, 2)
    update()
end

local function refreshNorthshire()
    -- Reopening forces the collector to re-read the quest log.
    WorldTerrainToggle:Click()
    WorldTerrainToggle:Click()
    showNorthshire()
end

showNorthshire()
assert(#findPins("npc") > 0, "no independent observations produced visible NPC markers")
assert(#findPins("quest", 7) > 0, "active baseline objective did not render")
assert(#findPins("end", 7) == 0, "quest turn-in is premature")

ready = true
refreshNorthshire()
assert(#findPins("quest", 7) == 0, "completed objective marker stayed visible")
assert(#findPins("end", 7) > 0, "observed turn-in did not render")

active = false
refreshNorthshire()
local historical = findPins("start", 7)[1]
assert(historical and historical.description:find("unconfirmed", 1, true),
    "standalone historic start is absent or overstates eligibility")
print("WorldTerrain standalone atlas integration passed")
