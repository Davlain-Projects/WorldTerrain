local frameMethods = {}
local lastFrame
local function newFrame(parent)
    return setmetatable({
        parent = parent, scripts = {}, events = {}, shown = true,
    }, { __index = frameMethods })
end

function CreateFrame(_, _, parent)
    lastFrame = newFrame(parent)
    return lastFrame
end

function frameMethods:GetParent() return self.parent end
function frameMethods:CreateTexture() return newFrame(self) end
function frameMethods:CreateFontString() return newFrame(self) end
function frameMethods:SetText(text) self.text = text end
function frameMethods:GetStringWidth() return #self.text * 5 end
function frameMethods:SetPoint(...) self.point = { ... } end
function frameMethods:Show() self.shown = true end
function frameMethods:Hide() self.shown = false end
function frameMethods:SetShown(value) self.shown = value end
function frameMethods:IsVisible() return self.shown end
function frameMethods:SetMouseClickEnabled(enabled) self.clickEnabled = enabled end
function frameMethods:SetTexture(path)
    self.texture, self.atlas = path, nil
    return true
end
function frameMethods:SetAtlas(atlas) self.atlas, self.texture = atlas, nil end
function frameMethods:SetScript(event, callback) self.scripts[event] = callback end
function frameMethods:GetScript(event) return self.scripts[event] end
function frameMethods:RegisterEvent(event) self.events[event] = true end
for _, method in ipairs({
    "SetAllPoints", "SetSize", "RegisterForClicks", "SetMouseMotionEnabled", "SetPassThroughButtons",
    "SetColorTexture", "SetTextColor", "SetShadowColor", "SetShadowOffset", "ClearAllPoints",
}) do
    frameMethods[method] = function() end
end

local tooltipVisible
GameTooltip = {
    SetOwner = function(self, frame) self.owner = frame end,
    IsOwned = function(self, frame) return self.owner == frame end,
    SetText = function(self, text) self.lines = { text } end,
    AddLine = function(self, line) table.insert(self.lines, line) end,
    Show = function() tooltipVisible = true end,
    Hide = function(self) self.owner = nil; tooltipVisible = false end,
}

local mouseX, mouseY = 12, 15
function GetCursorPosition() return mouseX, mouseY end
local combat = false
function InCombatLockdown() return combat end

local nativeUpdate = 0
local watchType, objective, ready, preferOptional = nil, "Collect lenses: 1/3", false, false
local questLogEntries = {
    { questID = 123, title = "A mission" },
    { questID = 789, title = "Location unavailable" },
}
Enum = { UIMapType = { Zone = 3 } }
C_Texture = { GetAtlasInfo = function(atlas) return atlas ~= "unavailable" and {} or nil end }
C_Map = {
    GetMapChildrenInfo = function() return { { mapID = 37 } } end,
    GetBestMapForUnit = function()
        assert(not combat, "guard restricted player map reads")
        return 37
    end,
    GetMapInfo = function() return { name = "Test zone" } end,
}
C_QuestLog = {
    GetQuestsOnMap = function(mapID)
        nativeUpdate = nativeUpdate + 1
        if mapID == 37 then
            return { { questID = 123, x = 0.25, y = 0.25 } }
        end
    end,
    GetTitleForQuestID = function() return "A mission" end,
    ReadyForTurnIn = function() return ready end,
    GetQuestWatchType = function(id) return id == 123 and watchType or nil end,
    GetQuestObjectives = function(id)
        if id == 123 then return { { finished = ready, text = objective } } end
    end,
    GetNumQuestLogEntries = function() return #questLogEntries end,
    GetInfo = function(index) return questLogEntries[index] end,
}
C_QuestLine = {
    GetAvailableQuestLines = function(mapID)
        if mapID == 37 then
            return { { questID = 321, x = 0.3, y = 0.3, questName = "An offered mission" } }
        end
    end,
}

local namespace = {}
assert(loadfile("WorldTerrain/Pins.lua"))("WorldTerrain", namespace)
local events = lastFrame

local called = 0
local clicks = 0
local verifyNPCMerge
local shiftDown
function IsShiftKeyDown() return shiftDown end
namespace.RegisterPinProvider("Optional", function(context, emit)
    assert(context.regionKey == "Azeroth" and context.continentID == 0 and context.playerMapID == 37)
    assert(context.regionMapID == 1415 and context.gridBounds and context.centerX == 0.5)
    called = called + 1
    emit({ kind = ready and "end" or "quest", questID = 123, x = 0.25, y = 0.25, mapID = 37,
        label = "Duplicate", priority = preferOptional and 10 or 0, npcID = verifyNPCMerge and 999 or nil,
        onClick = verifyNPCMerge and function() clicks = clicks + 1 end or nil })
    local location = verifyNPCMerge and 0.25 or 0.2
    emit({ kind = "npc", npcID = 789, x = location, y = location, grid = true, label = "A merchant" })
    emit({ kind = "quest", questID = 456, x = 0.25, y = 0.25, mapID = 9, label = "Other region" })
    emit({ kind = "route", x = 0.7, y = 0.7, grid = true, label = "Current step",
        onClick = function() clicks = clicks + 1 end, actionLabel = "Set waypoint" })
end)
namespace.RegisterPinProvider("Atlas", function(_, emit)
    if verifyNPCMerge then
        emit({ kind = "end", questID = 123, npcID = 789, x = 0.25, y = 0.25, grid = true, label = "Verified merchant" })
    end
end)
namespace.RegisterPinProvider("Questie", function(_, emit)
    emit({ kind = ready and "end" or "quest", questID = 123, x = 0.25, y = 0.25, mapID = 37,
        texture = "QuestieSampleIcon", label = "Questie sample", priority = -10 })
end)
namespace.RegisterPinProvider("Broken optional", function() error("provider unavailable") end)

local viewer = newFrame()
function viewer:GetAnnotationLayer() return viewer end
function viewer:GetVisibleTerrainBounds() return 0, 0, 1, 1 end
function viewer:GetSize() return 560, 430 end
local span = 5
function viewer:GetViewSpan() return span end
function viewer:ProjectMapPoint(x, y) return x * 560, y * 430 end
local inspected
function viewer:FocusMapPoint(x, y, width) inspected = { x, y, width } end
local renderedModels
function namespace.CreateNPCModelLayer(owner)
    assert(owner == viewer)
    return {
        Draw = function(_, placed) renderedModels = placed end,
        Clear = function() renderedModels = nil end,
    }
end

local mapProjectionCalls = 0
local function toGrid(region, mapID, x, y)
    mapProjectionCalls = mapProjectionCalls + 1
    if region.continentID == 0 and (mapID == 37 or mapID == 1415) then
        return x, y
    end
end

local layer = namespace.CreatePinLayer(viewer, toGrid, {
    pinKinds = { quest = "Quest", start = "Start", ["end"] = "Turn-in", npc = "NPC", route = "Guide" },
    pinNearby = "Nearby", pinMore = "And %d more", pinWatched = "Watched quest",
    pinInspect = "Inspect NPC", pinInspectShift = "Shift-click to inspect NPC",
    pinFocusQuest = "Center on this quest", pinFocusQuestShift = "Shift-click to center on this quest",
})
local region = { key = "Azeroth", continentID = 0, uiMapID = 1415, zones = { { 37 } } }
layer:SetRegion(region, 37)
layer:Update(0.2)
assert(called == 1 and #layer.pins == 4, "deduplicate identical locations and filter different continents")
assert(nativeUpdate == 2 and #layer.unknown == 1 and layer.unknown[1] == "Location unavailable",
    "report unlocated native missions without treating an unrelated NPC ID as its position")
assert(layer:Intersects(130, 100, 150, 120), "zone label overlap check should find a marker")
local route
for _, frame in ipairs(layer.frames) do
    if frame.pin and frame.pin.kind == "route" then
        route = frame
    elseif frame.pin and frame.pin.kind == "npc" and not frame.pin.modelNPC then
        assert(not frame.clickEnabled, "non-actionable markers allow drags through")
    end
end
assert(route and route.clickEnabled)
route.scripts.OnEnter(route)
assert(tooltipVisible and GameTooltip.lines[1] == "Current step" and GameTooltip.lines[3] == "Set waypoint")
route.scripts.OnMouseDown(route, "LeftButton")
mouseX = mouseX + 15
route.scripts.OnClick(route)
assert(clicks == 0, "drag cannot activate a waypoint")
route.scripts.OnMouseDown(route, "LeftButton")
route.scripts.OnClick(route)
assert(clicks == 1, "explicit action should run on left click")

local previousProjections = mapProjectionCalls
layer:Update(0.2)
assert(mapProjectionCalls == previousProjections, "stationary camera should reuse zone projections")
assert(called == 1, "same view reuses marker data")
layer:Update(2.1)
assert(mapProjectionCalls > previousProjections and called == 1,
    "native map availability should be rechecked without rebuilding unchanged marker data")
combat = true
namespace.InvalidatePins()
layer:Update(0.2)
assert(called == 1, "restricted combat does not fetch new marker data")
combat = false
layer:Update(0.2)
assert(called == 2, "resume marker refresh after combat")

local function questFrame()
    for _, frame in ipairs(layer.frames) do
        if frame.pin and frame.pin.questID == 123 then return frame end
    end
end
local function notify(event)
    assert(events.events[event], "expected quest state event registration")
    events.scripts.OnEvent(events, event, 123)
    layer:Update(0.2)
end
local function tooltipContains(expected)
    local frame = assert(questFrame())
    frame.scripts.OnEnter(frame)
    for _, line in ipairs(GameTooltip.lines) do
        if line == expected then return true end
    end
    return false
end
local basePriority = assert(questFrame()).pin.priority
assert(questFrame().icon.texture == "QuestieSampleIcon" and questFrame().pin.source == "WoW",
    "a duplicate keeps the native quest metadata and the Questie pin art")
local quest = assert(questFrame())
assert(quest.clickEnabled and tooltipContains("Center on this quest"))
quest.scripts.OnMouseDown(quest, "LeftButton")
mouseX = mouseX + 15
quest.scripts.OnClick(quest)
assert(not inspected, "drag cannot center on a quest pin")
quest.scripts.OnMouseDown(quest, "LeftButton")
quest.scripts.OnClick(quest)
assert(inspected[1] == 0.25 and inspected[2] == 0.25 and inspected[3] == 0.48,
    "plain quest click focuses its known location")
span = 0.25
quest.scripts.OnMouseDown(quest, "LeftButton")
quest.scripts.OnClick(quest)
assert(inspected[3] == 0.25, "quest focus must keep an already closer view")
span, inspected = 5, nil
watchType = 1
notify("QUEST_WATCH_LIST_CHANGED")
assert(questFrame().pin.priority > basePriority and tooltipContains("Watched quest"), "ordinary watch should raise priority and show a tooltip indicator")
watchType, objective, preferOptional = 0, "Collect lenses: 2/3", true
notify("QUEST_LOG_UPDATE")
assert(questFrame().pin.source == "Optional" and questFrame().pin.watched and tooltipContains(objective),
    "optional-provider merging must preserve automatic watch and live objective progress")
watchType, preferOptional = nil, false
notify("QUEST_WATCH_LIST_CHANGED")
assert(questFrame().pin.priority == basePriority and not tooltipContains("Watched quest"),
    "unwatch should leave the active mission without its watch indicator or priority")
ready = true
notify("QUEST_LOG_UPDATE")
assert(questFrame().pin.kind == "end" and tooltipContains("Turn-in · WoW"), "completed objectives should show the turn-in")

local function npcIsVisible()
    for _, frame in ipairs(layer.frames) do
        if frame.shown and frame.pin and frame.pin.kind == "npc" and frame.pin.npcID == 789 then
            return frame
        end
    end
end
local hasCandidate
for _, visible in ipairs(renderedModels or {}) do
    if visible.pin.npcID == 789 then hasCandidate = visible end
end
assert(layer.hasNPCModels and hasCandidate and hasCandidate.pin.x == 0.2
    and hasCandidate.pin.y == 0.2 and npcIsVisible(), "NPC model pool must receive only projected ranked pins")
local npc = npcIsVisible()
assert(npc.clickEnabled)
npc.scripts.OnEnter(npc)
assert(GameTooltip.lines[#GameTooltip.lines] == "Inspect NPC")
npc.scripts.OnMouseDown(npc, "LeftButton")
mouseY = mouseY + 12
npc.scripts.OnClick(npc)
assert(not inspected, "drag must never inspect an NPC")
npc.scripts.OnMouseDown(npc, "LeftButton")
npc.scripts.OnClick(npc)
assert(inspected[1] == 0.2 and inspected[2] == 0.2 and inspected[3] == 0.12,
    "plain NPC click must center a 64-yard view on the pin")
namespace.TogglePinLayer("npcModels")
layer:Update(0.2)
assert(not renderedModels and npcIsVisible() and not npcIsVisible().clickEnabled,
    "turning off models must leave an ordinary tooltip-only NPC marker")
namespace.TogglePinLayer("npcModels")
namespace.TogglePinLayer("npcs")
layer:Update(0.2)
assert(not renderedModels and not npcIsVisible(), "NPC filter must hide models and markers")
namespace.TogglePinLayer("npcs")
layer:Update(0.2)
assert(renderedModels and npcIsVisible(), "restoring the NPC filter must restore projected candidates")
verifyNPCMerge, preferOptional = true, true
notify("QUEST_LOG_UPDATE")
local merged, stacked
for _, candidate in ipairs(renderedModels or {}) do
    if candidate.pin.kind == "end" then merged = candidate.pin end
    if candidate.pin.kind == "npc" and candidate.pin.npcID == 789 then stacked = candidate.pin end
end
assert(merged and merged.npcID == 789 and merged.modelNPC and merged.source == "Optional",
    "merging labels must preserve the verified model subject instead of an unverified quest hint")
assert(stacked and not npcIsVisible(), "a quest marker must not hide its collapsed NPC candidate")
local interactive = questFrame()
local priorClicks = clicks
inspected = nil
interactive.scripts.OnMouseDown(interactive, "LeftButton")
interactive.scripts.OnClick(interactive)
assert(clicks == priorClicks + 1 and not inspected, "ordinary click must keep the original provider action")
assert(tooltipContains("Shift-click to inspect NPC"))
shiftDown = true
interactive.scripts.OnMouseDown(interactive, "LeftButton")
interactive.scripts.OnClick(interactive)
assert(clicks == priorClicks + 1 and inspected[1] == 0.25 and inspected[2] == 0.25,
    "shift-click must inspect the verified NPC without triggering the provider")
shiftDown = false
verifyNPCMerge, preferOptional = false, false
notify("QUEST_LOG_UPDATE")

span = 12
layer:Update(0.2)
for _, frame in ipairs(layer.frames) do
    assert(not frame.shown or frame.pin.kind ~= "npc", "wide views hide NPC locations")
end
namespace.TogglePinLayer("quests")
assert(not WorldTerrainSettings.layers.quests)
layer:Update(0.2)
assert(#layer.pins == 2 and #layer.unknown == 0, "quest filter hides native and optional quest locations")
layer:Clear()
assert(not renderedModels, "map hide must clear model instances")
for _, frame in ipairs(layer.frames) do
    assert(not frame.shown, "switching to 2D removes all markers")
end
C_Map.GetMapChildrenInfo = function() error("terrain-only regions do not have a native map ID") end
layer:SetRegion({ key = "UnusedTerrain", continentID = 42 }, nil)
layer:Update(0.2)
assert(#layer.pins == 0 and layer.visibleCount == 0, "terrain-only regions remain usable")
print("WorldTerrain pin integration checks passed")
