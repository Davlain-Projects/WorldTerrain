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

-- TDD: Contrasted medallion backing for services/POIs, label backdrop, and city-zoom (span < 2.2) key-service label priority
do
    local prevChildren = C_Map.GetMapChildrenInfo
    C_Map.GetMapChildrenInfo = function() return {} end
    local cityNs = {}
    assert(loadfile("WorldTerrain/Pins.lua"))("WorldTerrain", cityNs)
    local citySpan = 1.6
    local cityViewer = newFrame()
    function cityViewer:GetAnnotationLayer() return cityViewer end
    function cityViewer:GetVisibleTerrainBounds() return 0, 0, 1, 1 end
    function cityViewer:GetSize() return 900, 600 end
    function cityViewer:GetViewSpan() return citySpan end
    function cityViewer:ProjectMapPoint(x, y) return x * 900, y * 600 end
    function cityViewer:FocusMapPoint() return true end

    cityNs.RegisterPinProvider("CityFixture", function(_, emit)
        -- 10 high-priority quest pins that would normally exhaust all 8 label slots
        for i = 1, 10 do
            emit({
                kind = "end", questID = 500 + i, grid = true,
                x = 0.08 + ((i - 1) % 2) * 0.42, y = 0.12 + math.floor((i - 1) / 2) * 0.16,
                label = "Quest " .. i, priority = 30,
            })
        end
        -- Key city services with custom textures (like Questie & WorldPOIs)
        emit({
            kind = "service", serviceType = "Auctioneer", grid = true, x = 0.30, y = 0.20,
            label = "Auctioneer Jaxon", description = "Casa de subastas",
            texture = [[Interface\Minimap\Tracking\Auctioneer]], priority = 18,
        })
        emit({
            kind = "service", serviceType = "Banker", grid = true, x = 0.30, y = 0.36,
            label = "Olivia Burnside", description = "Banco",
            texture = [[Interface\Minimap\Tracking\Banker]], priority = 16,
        })
        emit({
            kind = "service", serviceType = "Innkeeper", grid = true, x = 0.30, y = 0.52,
            label = "Innkeeper Allison", description = "Posada",
            texture = [[Interface\Minimap\Tracking\Innkeeper]], priority = 15,
        })
        emit({
            kind = "flight", grid = true, x = 0.30, y = 0.68,
            label = "Stormwind Flight", description = "Maestro de vuelo",
            texture = [[Interface\AddOns\WorldTerrain\Media\pin_flight_alliance.tga]], priority = 6,
        })
        -- A world POI dungeon pin
        emit({
            kind = "dungeon", grid = true, x = 0.78, y = 0.80,
            label = "Stockade", priority = 12,
        })
        -- Overlapping pin right next to Auctioneer's label to verify no label overlap
        emit({
            kind = "service", serviceType = "Repair", grid = true, x = 0.35, y = 0.20,
            label = "Blocked Repair", description = "Reparación",
            texture = [[Interface\Minimap\Tracking\Repair]], priority = 11,
        })
    end)

    local cityLayer = cityNs.CreatePinLayer(cityViewer, function() return 0.5, 0.5 end, {
        pinKinds = { service = "Servicio de ciudad", flight = "Maestro de vuelo", dungeon = "Mazmorra", ["end"] = "Entrega" },
        pinNearby = "Cerca", pinMore = "+%d", pinWatched = "Seguida",
    })
    cityLayer:SetRegion({ key = "Azeroth", continentID = 0, uiMapID = 1415, zones = {} }, 1415)
    cityLayer:Update(0.3)

    local byLabel = {}
    for _, frame in ipairs(cityLayer.frames) do
        if frame.shown and frame.pin then
            byLabel[frame.pin.label] = frame
        end
    end

    -- 1. Contrasted medallion backing must stay visible on service and world POI pins even with custom textures
    assert(byLabel["Olivia Burnside"] and byLabel["Olivia Burnside"].backing.shown,
        "service pins with custom texture must keep contrasted medallion backing")
    assert(byLabel["Stormwind Flight"] and byLabel["Stormwind Flight"].backing.shown,
        "flight POI pins with custom texture must keep contrasted medallion backing")
    assert(byLabel["Stockade"] and byLabel["Stockade"].backing.shown,
        "dungeon POI pins must keep contrasted medallion backing")

    -- 2. Label backdrop (labelBg) must exist and match label visibility
    assert(byLabel["Olivia Burnside"].labelBg, "pin frame must create a semitransparent labelBg backdrop")
    assert(byLabel["Olivia Burnside"].pin.serviceType == "Banker", "Pins.lua must preserve pin.serviceType")

    -- 3. At city zoom (span < 2.2), key services (Banker, Innkeeper, Flight) must get labels even with 10 high-priority quests
    assert(byLabel["Olivia Burnside"].label.shown and byLabel["Olivia Burnside"].labelBg.shown,
        "Banker must receive a visible label and labelBg at city zoom despite many quests")
    assert(byLabel["Innkeeper Allison"].label.shown and byLabel["Innkeeper Allison"].labelBg.shown,
        "Innkeeper must receive a visible label at city zoom")
    assert(byLabel["Stormwind Flight"].label.shown and byLabel["Stormwind Flight"].labelBg.shown,
        "Flight master must receive a visible label at city zoom")

    -- 4. Auctioneer has another pin at x=0.35 (45px to the right, inside its label width), so its label must NOT overlap that pin
    assert(not byLabel["Auctioneer Jaxon"].label.shown and not byLabel["Auctioneer Jaxon"].labelBg.shown,
        "a key service label must still respect pin collision and hide both label and labelBg")
    C_Map.GetMapChildrenInfo = prevChildren
end

-- TDD: WorldTerrainSearch in Map.lua (search across zones, 59 cityViews, zoneData POIs, active services; ES/EN accent-insensitive; narrow layout & combat safety)
do
    local saved = {
        CreateFrame = CreateFrame,
        GetLocale = GetLocale,
        WorldMapFrame = WorldMapFrame,
        MenuUtil = MenuUtil,
        hooksecurefunc = hooksecurefunc,
        CreateVector2D = CreateVector2D,
        WorldTerrainSettings = WorldTerrainSettings,
        WorldTerrainSearch = WorldTerrainSearch,
        WorldTerrainSearchResults = WorldTerrainSearchResults,
        WorldTerrainSearchClear = WorldTerrainSearchClear,
        WorldTerrainOverlay = WorldTerrainOverlay,
        WorldTerrainToggle = WorldTerrainToggle,
        C_Map = C_Map,
        GameFontNormal = GameFontNormal,
        GameFontHighlight = GameFontHighlight,
        GameFontDisable = GameFontDisable,
        GameFontHighlightSmall = GameFontHighlightSmall,
        GameFontNormalLarge = GameFontNormalLarge,
        GameFontNormalSmall = GameFontNormalSmall,
    }

    local mapMethods = {}
    mapMethods.__index = mapMethods
    local function newWidget(kind, name, parent)
        local w = setmetatable({
            kind = kind or "Frame", name = name, parent = parent,
            scripts = {}, hooks = {}, events = {}, shown = true,
            width = 920, height = 600, level = 10, text = "",
            points = {}, autoFocus = true, focused = false, enabled = true,
        }, mapMethods)
        if name then _G[name] = w end
        return w
    end
    function mapMethods:GetParent() return self.parent end
    function mapMethods:CreateTexture(name) return newWidget("Texture", name, self) end
    function mapMethods:CreateFontString(name) return newWidget("FontString", name, self) end
    function mapMethods:SetAllPoints() end
    function mapMethods:SetSize(w, h) self.width, self.height = w, h end
    function mapMethods:SetWidth(w) self.width = w end
    function mapMethods:SetHeight(h) self.height = h end
    function mapMethods:GetSize() return self.width, self.height end
    function mapMethods:GetWidth() return self.width end
    function mapMethods:GetHeight() return self.height end
    function mapMethods:SetPoint(...) self.points[#self.points + 1] = { ... } end
    function mapMethods:ClearAllPoints() self.points = {} end
    function mapMethods:SetFrameStrata(s) self.strata = s end
    function mapMethods:SetFrameLevel(l) self.level = l end
    function mapMethods:GetFrameLevel() return self.level end
    function mapMethods:EnableMouse(v) self.mouse = v end
    function mapMethods:SetMouseMotionEnabled() end
    function mapMethods:SetMouseClickEnabled() end
    function mapMethods:SetPassThroughButtons() end
    function mapMethods:SetMotionScriptsWhileDisabled() end
    function mapMethods:RegisterForClicks() end
    function mapMethods:SetFontString(fs) self.fs = fs end
    function mapMethods:GetFontString() return self.fs end
    function mapMethods:SetNormalFontObject() end
    function mapMethods:SetHighlightFontObject() end
    function mapMethods:SetDisabledFontObject() end
    function mapMethods:SetFontObject() end
    function mapMethods:SetNormalTexture(t) self.normalTex = newWidget("Texture", nil, self); self.normalTex.texture = t end
    function mapMethods:GetNormalTexture() return self.normalTex end
    function mapMethods:SetPushedTexture(t) self.pushedTex = newWidget("Texture", nil, self); self.pushedTex.texture = t end
    function mapMethods:GetPushedTexture() return self.pushedTex end
    function mapMethods:SetDisabledTexture(t) self.disabledTex = newWidget("Texture", nil, self); self.disabledTex.texture = t end
    function mapMethods:GetDisabledTexture() return self.disabledTex end
    function mapMethods:SetHighlightTexture() end
    function mapMethods:SetTexture(t) self.texture = t; return true end
    function mapMethods:SetTexCoord() end
    function mapMethods:SetAtlas(a) self.atlas = a end
    function mapMethods:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
    function mapMethods:SetVertexColor(r, g, b, a) self.vertexColor = { r, g, b, a } end
    function mapMethods:SetTextColor(r, g, b, a) self.textColor = { r, g, b, a } end
    function mapMethods:SetShadowColor() end
    function mapMethods:SetShadowOffset() end
    function mapMethods:SetJustifyH(j) self.justify = j end
    function mapMethods:SetWordWrap(v) self.wrap = v end
    function mapMethods:SetAlpha(a) self.alpha = a end
    function mapMethods:SetEnabled(v) self.enabled = v end
    function mapMethods:SetAutoFocus(v) self.autoFocus = v end
    function mapMethods:SetTextInsets(...) self.insets = { ... } end
    function mapMethods:SetMaxLetters(n) self.maxLetters = n end
    function mapMethods:ClearFocus() self.focused = false end
    function mapMethods:SetFocus() self.focused = true end
    function mapMethods:SetText(v)
        self.text = v or ""
        if self.kind == "EditBox" and self.scripts.OnTextChanged then
            self.scripts.OnTextChanged(self, true)
        end
    end
    function mapMethods:GetText() return self.text end
    function mapMethods:GetStringWidth() return #tostring(self.text or "") * 6 end
    function mapMethods:Show() self.shown = true end
    function mapMethods:Hide() self.shown = false end
    function mapMethods:SetShown(v) self.shown = not not v end
    function mapMethods:IsShown() return self.shown end
    function mapMethods:IsVisible() return self.shown end
    function mapMethods:SetScript(e, fn) self.scripts[e] = fn end
    function mapMethods:GetScript(e) return self.scripts[e] end
    function mapMethods:HookScript(e, fn) self.hooks[e] = fn end
    function mapMethods:RegisterEvent(e) self.events[e] = true end
    function mapMethods:UnregisterEvent(e) self.events[e] = nil end
    function mapMethods:UnregisterAllEvents() self.events = {} end

    CreateFrame = function(kind, name, parent) return newWidget(kind, name, parent) end
    GetLocale = function() return "esES" end
    hooksecurefunc = function() end
    MenuUtil = { CreateContextMenu = function() end }
    CreateVector2D = function(x, y) return { GetXY = function() return x, y end } end
    GameFontNormal, GameFontHighlight, GameFontDisable = {}, {}, {}
    GameFontHighlightSmall, GameFontNormalLarge, GameFontNormalSmall = {}, {}, {}
    WorldTerrainSettings = {}
    C_Map = {
        GetMapInfo = function(id)
            local names = {
                [1414] = { mapID = 1414, name = "Kalimdor", mapType = 2 },
                [1415] = { mapID = 1415, name = "Reinos del Este", mapType = 2 },
                [1429] = { mapID = 1429, name = "Bosque de Elwynn", mapType = 3 },
                [1453] = { mapID = 1453, name = "Ciudad de Ventormenta", mapType = 3 },
                [1454] = { mapID = 1454, name = "Orgrimmar", mapType = 3 },
                [1411] = { mapID = 1411, name = "Durotar", mapType = 3 },
            }
            return names[id]
        end,
    }

    local mockMap = newWidget("Frame", "WorldMapFrame", nil)
    mockMap.ScrollContainer = newWidget("Frame", nil, mockMap)
    mockMap.BorderFrame = newWidget("Frame", nil, mockMap)
    mockMap.mapID = 1415
    function mockMap:GetMapID() return self.mapID end
    function mockMap:OnMapChanged() end

    local terrainCalls, focusCalls, sceneryCalls = {}, {}, {}
    local activePins = {
        { kind = "service", serviceType = "Auctioneer", label = "Subastador Wabang", description = "Casa de subastas", x = 0.62, y = 0.38 },
        { kind = "service", serviceType = "Banker", label = "Koma", description = "Banco", x = 0.61, y = 0.39 },
        { kind = "service", serviceType = "Innkeeper", label = "Gryshka", description = "Posada", x = 0.60, y = 0.40 },
        { kind = "service", serviceType = "Repair", label = "Sana", description = "Reparación", x = 0.59, y = 0.41 },
        { kind = "service", serviceType = "Mailbox", label = "Buzón de correo", description = "Buzón de correo", x = 0.58, y = 0.42 },
        { kind = "service", serviceType = "Class Trainer", label = "Sorek", description = "Instructor de clase", x = 0.57, y = 0.43 },
    }
    local mapNs = {
        terrain = {
            Azeroth = {
                uiMapID = 1415, continentID = 0, title = "Eastern Kingdoms", titleES = "Reinos del Este",
                tiles = { [1] = true },
                zones = { { 1429, 0.50, 0.77 }, { 1453, 0.47, 0.75 } },
            },
            Kalimdor = {
                uiMapID = 1414, continentID = 1, title = "Kalimdor",
                tiles = { [1] = true },
                zones = { { 1411, 0.63, 0.50 }, { 1454, 0.62, 0.44 } },
            },
        },
        cityViews = {
            { name = "theramore", region = "Kalimdor", x = 40.4375, y = 39.125, width = 780, radius = 325 },
            { name = "booty_bay", region = "Azeroth", x = 31.175, y = 58.94375, width = 660, radius = 270 },
        },
        CreateViewer = function(parent)
            local v = newWidget("Frame", nil, parent)
            v.overlayLevel = 210
            local hud = newWidget("Frame", nil, v)
            function v:GetAnnotationLayer() return hud end
            function v:SetTerrain(key, x, y, span) terrainCalls[#terrainCalls + 1] = { key, x, y, span } end
            function v:FocusMapPoint(x, y, span) focusCalls[#focusCalls + 1] = { x, y, span }; return true end
            function v:SetMarker() end
            function v:GetViewSpan() return 10 end
            function v:GetViewCenter() return 0.5, 0.5 end
            function v:SetViewMode() end
            function v:GetViewMode() return "3d" end
            function v:ResetView() end
            function v:Zoom() end
            function v:ProjectMapPoint(x, y) return x * 500, y * 500 end
            function v:SetSceneryOptions(options) sceneryCalls[#sceneryCalls + 1] = options end
            return v
        end,
        CreatePinLayer = function()
            return {
                pins = activePins, unknown = {}, visibleCount = #activePins,
                SetRegion = function() end, Draw = function() end, Update = function() end,
                Clear = function() end, Intersects = function() return false end,
            }
        end,
        IsPinLayerEnabled = function() return true end,
        TogglePinLayer = function() end,
        InvalidatePins = function() end,
    }
    assert(loadfile("WorldTerrain/ZoneData.lua"))("WorldTerrain", mapNs)
    assert(loadfile("WorldTerrain/WorldPOIs.lua"))("WorldTerrain", mapNs)
    assert(loadfile("WorldTerrain/Map.lua"))("WorldTerrain", mapNs)

    local search = assert(WorldTerrainSearch, "Map.lua must create WorldTerrainSearch EditBox")
    local results = assert(WorldTerrainSearchResults, "Map.lua must create WorldTerrainSearchResults dropdown")
    local clearBtn = assert(WorldTerrainSearchClear, "Map.lua must create WorldTerrainSearchClear button")
    assert(search.autoFocus == false, "WorldTerrainSearch must disable AutoFocus so M/WASD are never stolen")
    assert(results:GetFrameLevel() > 210, "WorldTerrainSearchResults must render above viewer.overlayLevel")

    -- Open WorldTerrain overlay on Azeroth
    WorldTerrainToggle.scripts.OnClick(WorldTerrainToggle)
    assert(WorldTerrainOverlay:IsShown(), "overlay should open on toggle")

    -- 1. Accent/case-insensitive cityView search across continents ("bahia" -> Booty Bay on Azeroth; "theramore" -> Kalimdor)
    search:SetText("theramore")
    assert(results:IsShown(), "typing a matching query must open results dropdown")
    assert(clearBtn:IsShown(), "clear button must appear when query is non-empty")
    terrainCalls, focusCalls = {}, {}
    search.scripts.OnEnterPressed(search)
    assert(#terrainCalls == 1 and terrainCalls[1][1] == "Kalimdor",
        "pressing Enter on a cross-continent cityView must switch region to Kalimdor")
    assert(math.abs(terrainCalls[1][2] - 40.4375 / 64) < 0.001 and math.abs(terrainCalls[1][3] - 39.125 / 64) < 0.001,
        "cityView selection must convert tile coords to normalized 0..1 grid coords")
    assert(not results:IsShown(), "selecting a result must hide the dropdown")

    -- 1b. Clicking a dropdown row directly also navigates across continents
    search:SetText("bahia")
    assert(results:IsShown(), "accent-insensitive 'bahia' must match Bahía del Botín / Booty Bay")
    terrainCalls, focusCalls = {}, {}
    WorldTerrainSearchRow1.scripts.OnClick(WorldTerrainSearchRow1)
    assert(#terrainCalls == 1 and terrainCalls[1][1] == "Azeroth",
        "clicking a cross-continent result row must switch region to Azeroth")
    assert(not results:IsShown(), "clicking a result row must hide the dropdown")

    -- 2. Same-region search for Spanish service roles ("subasta", "banco", "posada", "repar", "correo", "instructor")
    for _, roleQuery in ipairs({ "subasta", "banco", "posada", "repar", "correo", "instructor", "auction", "bank", "inn", "repair", "mail", "trainer" }) do
        focusCalls = {}
        search:SetText(roleQuery)
        assert(results:IsShown(), "service query '" .. roleQuery .. "' must find active service pin")
        search.scripts.OnEnterPressed(search)
        assert(#focusCalls == 1 and focusCalls[1][3] <= 0.6,
            "selecting active service for '" .. roleQuery .. "' must focus viewer closely")
    end

    -- 2b. Service keyword inference for pins without serviceType matches whole
    -- words or word prefixes only: "inn" must not hit "dinner", "mail" not "hermail".
    local infer = assert(mapNs.InferServiceKeywords, "Map.lua must expose InferServiceKeywords for tests")
    local function inferred(label, description)
        return infer({ kind = "service", label = label, description = description })
    end
    local function has(haystack, needle) return (" " .. haystack .. " "):find(" " .. needle .. " ", 1, true) ~= nil end
    assert(not has(inferred("Dinner Lady", "Cook"), "innkeeper"), "'dinner' must not infer Innkeeper")
    assert(not has(inferred("Spinner Grell", "Thread vendor"), "innkeeper"), "'spinner' must not infer Innkeeper")
    assert(not has(inferred("Hermail Ward", ""), "mailbox"), "'hermail' must not infer Mailbox")
    assert(not has(inferred("Abanco Pike", ""), "banker"), "'abanco' must not infer Banker")
    assert(inferred("Dinner Lady", "Cook") == "", "an unrelated NPC must not gain service keywords")
    assert(has(inferred("Innkeeper Allison", "Innkeeper"), "innkeeper"), "'Innkeeper' must infer Innkeeper")
    assert(has(inferred("Gryshka", "Posadera · <Innkeeper>"), "posada"), "'<Innkeeper>' and 'Posadera' must infer Innkeeper")
    assert(has(inferred("Lars", "The Inn"), "innkeeper"), "the word 'Inn' must infer Innkeeper")
    assert(has(inferred("Brom", "Tabernero"), "innkeeper"), "'Tabernero' must infer Innkeeper")
    assert(has(inferred("Jaxon", "Casa de subastas"), "auctioneer"), "'subastas' must infer Auctioneer")
    assert(has(inferred("Jaxon", "Auctioneer"), "auctioneer"), "'Auctioneer' must infer Auctioneer")
    assert(has(inferred("Koma", "Banco"), "banker"), "'Banco' must infer Banker")
    assert(has(inferred("Olivia", "<Banker>"), "banker"), "'<Banker>' must infer Banker")
    assert(has(inferred("Sana", "Reparación"), "repair"), "'Reparación' must infer Repair")
    assert(has(inferred("Sana", "Repair Vendor"), "repair"), "'Repair' must infer Repair")
    assert(has(inferred("Buzón de correo", ""), "mailbox"), "'Buzón' must infer Mailbox")
    assert(has(inferred("Mailbox", ""), "mailbox"), "'Mailbox' must infer Mailbox")
    assert(has(inferred("Sorek", "Instructor de guerreros"), "trainer"), "'Instructor' must infer trainers")
    assert(has(inferred("Woo Ping", "Weapon Master Trainer"), "trainer"), "'Trainer' must infer trainers")
    assert(has(inferred("Ilsa", "Maestro de armas"), "trainer"), "'Maestro' must infer trainers")
    assert(inferred("x", "y") ~= nil and infer({ serviceType = "Banker" }):find("banco", 1, true),
        "a known serviceType keeps its fixed keyword list")

    -- 3. Accent-insensitive search for dungeons, flights, transports, caves
    search:SetText("bahia")
    assert(results:IsShown(), "accent-insensitive 'bahia' must match Bahía del Botín / Booty Bay")
    search:SetText("Deadmines")
    assert(results:IsShown(), "dungeon search must match Deadmines from zoneData")
    search:SetText("Fargodeep")
    assert(results:IsShown(), "cave search must match Fargodeep Mine from zoneData")
    search:SetText("Menethil")
    assert(results:IsShown(), "flight/transport search must match Menethil from zoneData")

    -- 4. Escape closes results and clears focus; clear button clears text
    search:SetText("orgrimmar")
    assert(results:IsShown())
    search.scripts.OnEscapePressed(search)
    assert(not results:IsShown() and not search.focused, "Escape must close search dropdown and clear focus")
    clearBtn.scripts.OnClick(clearBtn)
    assert(search:GetText() == "" and not clearBtn:IsShown(), "clear button must empty query and hide itself")

    -- 5. Narrow layout (< 720px) moves search cleanly without overflowing/overlapping
    WorldTerrainOverlay.scripts.OnSizeChanged(WorldTerrainOverlay, 640)
    assert(search:GetWidth() >= 96 and search:GetWidth() <= 380, "narrow toolbar must size search box cleanly")

    -- 6. Combat lockdown safety: searching and selecting during combat must not error
    combat = true
    search:SetText("Orgrimmar")
    assert(results:IsShown())
    search.scripts.OnEnterPressed(search)
    combat = false

    -- 7. Graphics options (gear button): defaults, ES labels, persistence,
    -- immediate redraw, narrow layout and combat safety.
    local optionsButton = assert(WorldTerrainOptions, "Map.lua must create the WorldTerrainOptions toolbar button")
    local first = sceneryCalls[1]
    assert(first and first.amount == "high" and first.priority == "value" and first.stumps == false,
        "a fresh profile must apply the current graphics defaults")
    assert(#optionsButton.points > 0, "the options button must stay anchored in the narrow toolbar")
    local builder
    MenuUtil.CreateContextMenu = function(_, generator) builder = generator end
    local function openOptions()
        builder = nil
        optionsButton.scripts.OnClick(optionsButton)
        assert(builder, "the options button must open a menu")
        local entries = { titles = {}, radios = {}, checks = {} }
        local menu = {}
        function menu:CreateTitle(label) entries.titles[#entries.titles + 1] = label end
        function menu:CreateDivider() end
        function menu:CreateRadio(label, isSelected, setSelected, data)
            entries.radios[data] = { label = label, isSelected = isSelected, set = setSelected }
        end
        function menu:CreateCheckbox(label, isSelected, setSelected, data)
            entries.checks[#entries.checks + 1] = { label = label, isSelected = isSelected, set = setSelected, data = data }
        end
        builder(optionsButton, menu)
        return entries
    end
    local menu = openOptions()
    local titles = table.concat(menu.titles, "|")
    assert(titles:find("Cantidad de objetos", 1, true) and titles:find("Prioridad de edificios", 1, true),
        "the options menu must be localized")
    for _, key in ipairs({ "low", "medium", "high", "ultra", "value", "distance" }) do
        assert(menu.radios[key], "missing options radio " .. key)
    end
    assert(menu.radios.high.isSelected("high") and menu.radios.value.isSelected("value"),
        "defaults must be selected when the settings are empty")
    local stumpsCheck = menu.checks[1]
    assert(stumpsCheck and stumpsCheck.label:find("Vegetaci", 1, true) and not stumpsCheck.isSelected(stumpsCheck.data),
        "the vegetation stumps toggle must default to off")

    local calls = #sceneryCalls
    menu.radios.ultra.set("ultra")
    assert(WorldTerrainSettings.objectAmount == "ultra" and sceneryCalls[#sceneryCalls].amount == "ultra"
        and #sceneryCalls > calls, "choosing an amount must persist it and refresh the view")
    menu.radios.distance.set("distance")
    assert(WorldTerrainSettings.buildingPriority == "distance" and sceneryCalls[#sceneryCalls].priority == "distance",
        "choosing a priority must persist it and refresh the view")
    stumpsCheck.set(stumpsCheck.data)
    assert(WorldTerrainSettings.vegetationStumps == true and sceneryCalls[#sceneryCalls].stumps == true,
        "toggling stumps must persist it and refresh the view")
    menu = openOptions()
    assert(menu.radios.ultra.isSelected("ultra") and menu.radios.distance.isSelected("distance")
        and menu.checks[1].isSelected(menu.checks[1].data), "the menu must reflect the saved options")
    WorldTerrainSettings.objectAmount, WorldTerrainSettings.buildingPriority = "bogus", 7
    menu = openOptions()
    assert(menu.radios.high.isSelected("high") and menu.radios.value.isSelected("value"),
        "invalid saved values must read as the defaults")

    combat = true
    menu = openOptions()
    menu.radios.low.set("low")
    assert(sceneryCalls[#sceneryCalls].amount == "low", "graphics options touch no protected API and work in combat")
    combat = false

    -- Restore globals
    for k, v in pairs(saved) do _G[k] = v end
end

print("WorldTerrain pin integration checks passed")
