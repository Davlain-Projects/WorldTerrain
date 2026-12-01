-- Standalone Lua 5.1 regression suite for ZoneData, WorldPOIs, RouteOverlay, and ZoneCard.
local methods = {}
methods.__index = methods

local function widget(parent, kind)
    return setmetatable({
        parent = parent,
        kind = kind or "Frame",
        visible = true,
        width = 880,
        height = 530,
        scripts = {},
        textures = {},
        lines = {},
        children = {},
        text = "",
    }, methods)
end

function CreateFrame(kind, name, parent)
    local frame = widget(parent, kind)
    frame.name = name
    if name then
        _G[name] = frame
    end
    if parent then
        parent.children[#parent.children + 1] = frame
    end
    return frame
end

function methods:CreateTexture(_, layer)
    local t = widget(self, "Texture")
    t.layer = layer
    self.textures[#self.textures + 1] = t
    return t
end

function methods:CreateLine(_, layer)
    local l = widget(self, "Line")
    l.layer = layer
    self.lines[#self.lines + 1] = l
    return l
end

function methods:CreateFontString(_, layer, template)
    local fs = widget(self, "FontString")
    fs.layer, fs.template = layer, template
    return fs
end

function methods:SetSize(w, h) self.width, self.height = w, h end
function methods:SetWidth(w) self.width = w end
function methods:SetHeight(h) self.height = h end
function methods:GetSize() return self.width, self.height end
function methods:GetWidth() return self.width end
function methods:GetHeight() return self.height end
function methods:GetParent() return self.parent end
function methods:SetPoint(...) self.point = { ... } end
function methods:ClearAllPoints() self.point = nil end
function methods:SetAllPoints() end
function methods:SetFrameLevel(l) self.level = l end
function methods:GetFrameLevel() return self.level or 1 end
function methods:EnableMouse(v) self.mouse = v end
function methods:RegisterForClicks(...) self.clicks = { ... } end
function methods:SetMouseMotionEnabled(v) self.motion = v end
function methods:SetMouseClickEnabled(v) self.clickEnabled = v end
function methods:SetPassThroughButtons(...) self.passthrough = { ... } end
function methods:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
function methods:SetTexture(tex) self.texture = tex return true end
function methods:SetVertexColor(r, g, b, a) self.vertexColor = { r, g, b, a } end
function methods:SetAtlas(atlas) self.atlas = atlas end
function methods:SetThickness(t) self.thickness = t end
function methods:SetStartPoint(...) self.startPoint = { ... } end
function methods:SetEndPoint(...) self.endPoint = { ... } end
function methods:SetText(value) self.text = value end
function methods:GetText() return self.text end
function methods:GetStringWidth() return #tostring(self.text) * 6 end
function methods:SetTextColor(r, g, b, a) self.textColor = { r, g, b, a } end
function methods:SetShadowColor() end
function methods:SetShadowOffset() end
function methods:SetJustifyH(j) self.justify = j end
function methods:SetWordWrap(w) self.wrap = w end
function methods:SetScript(event, fn) self.scripts[event] = fn end
function methods:GetScript(event) return self.scripts[event] end
function methods:RegisterEvent() end
function methods:UnregisterEvent() end
function methods:UnregisterAllEvents() end
function methods:Show() self.visible = true end
function methods:Hide() self.visible = false end
function methods:SetShown(v) self.visible = not not v end
function methods:IsVisible() return self.visible end
function methods:IsShown() return self.visible end

local tooltipLines = {}
GameTooltip = {
    owner = nil,
    SetOwner = function(self, owner) self.owner = owner; tooltipLines = {} end,
    IsOwned = function(self, owner) return self.owner == owner end,
    SetText = function(_, text) tooltipLines[#tooltipLines + 1] = text end,
    AddLine = function(_, text) tooltipLines[#tooltipLines + 1] = text end,
    Show = function() end,
    Hide = function(self) self.owner = nil end,
}

local playerLevel = 22
local playerFaction = "Alliance"
function UnitLevel() return playerLevel end
function UnitFactionGroup() return playerFaction end
function GetLocale() return "esES" end
function GetCursorPosition() return 100, 100 end
function InCombatLockdown() return false end

local addon = {}
assert(loadfile("WorldTerrain/Pins.lua"))("WorldTerrain", addon)
assert(loadfile("WorldTerrain/ZoneData.lua"))("WorldTerrain", addon)
assert(loadfile("WorldTerrain/WorldPOIs.lua"))("WorldTerrain", addon)
assert(loadfile("WorldTerrain/ZoneCard.lua"))("WorldTerrain", addon)

-- 1. ZoneData integrity checks
local data = assert(addon.zoneData, "zoneData missing")
assert(data.zones[1429].min == 1 and data.zones[1429].max == 10 and data.zones[1429].territory == "alliance")
assert(data.zones[1453].city == true and data.zones[1453].territory == "alliance")
assert(data.zones[2548].min == 35 and data.zones[2548].max == 45, "Forever Riverglades levels missing")
assert(data.zones[2521].min == 1 and data.zones[2521].max == 12, "Forever Zephras Isle levels missing")
assert(#data.instances >= 30, "expected full dungeon/raid catalog")
assert(data.bosses[36] and #data.bosses[36] >= 6, "Deadmines bosses missing")
assert(#data.flights.links >= 100, "expected simplified flight network links")
assert(#data.transports >= 20 and #data.sailings >= 10, "expected boat/zeppelin transport routes")
assert(#data.caves >= 25, "expected deduplicated caves")
assert(#data.seas >= 4, "expected sea labels")

-- 2. Coordinate round-trip and level color bands
local ZoneInfo = assert(addon.ZoneInfo)
local azeroth = {
    key = "Azeroth",
    title = "Reinos del Este",
    uiMapID = 1415,
    continentID = 0,
    zones = { { 1429, 0.5, 0.7 }, { 1436, 0.45, 0.8 }, { 1453, 0.47, 0.75 } },
}
local swX, swY = ZoneInfo.WorldToGrid(azeroth, -8575.0, 854.168)
assert(swX and swY and swX > 0.45 and swX < 0.50 and swY > 0.74 and swY < 0.77, "Stormwind grid position out of range")
local backN, backW = ZoneInfo.GridToWorld(azeroth, swX, swY)
assert(math.abs(backN - (-8575.0)) < 0.01 and math.abs(backW - 854.168) < 0.01, "WorldToGrid/GridToWorld round-trip failed")

local rGray, gGray, bGray = ZoneInfo.LevelColor(1, 10, 22)
assert(rGray == gGray and gGray == bGray, "low-level zone should be gray")
local rGreen, gGreen = ZoneInfo.LevelColor(10, 20, 22)
assert(gGreen > rGreen, "easier zone should be green")
local rYellow, gYellow = ZoneInfo.LevelColor(18, 26, 22)
assert(rYellow > 0.9 and gYellow > 0.8, "at-level zone should be yellow")
local rRed, gRed = ZoneInfo.LevelColor(50, 58, 22)
assert(rRed > 0.9 and gRed < 0.5, "high-level zone should be red")

-- 3. Zone resolution and summary (Westfall -> Deadmines, Sentinel Hill, Jangolode Mine)
local wfX, wfY = ZoneInfo.WorldToGrid(azeroth, -10566.6665, 1266.6666)
local foundID, foundName, foundMeta = ZoneInfo.FindZoneAtPoint(azeroth, wfX, wfY)
assert(foundID == 1436 and foundName == "Westfall" and foundMeta.min == 10, "Westfall lookup failed")
local summary = ZoneInfo.GetZoneSummary(azeroth, 1436)
assert(summary and #summary.dungeons >= 1, "Westfall summary missing Deadmines")
local hasDeadmines, hasSentinel, hasJangolode
for _, d in ipairs(summary.dungeons) do
    if d.name == "Deadmines" and d.bosses and #d.bosses >= 6 then hasDeadmines = true end
end
for _, f in ipairs(summary.flights) do
    if f.name:find("Sentinel Hill", 1, true) then hasSentinel = true end
end
for _, c in ipairs(summary.caves) do
    if c.name == "Jangolode Mine" then hasJangolode = true end
end
assert(hasDeadmines and hasSentinel and hasJangolode, "Westfall encyclopedia summary incomplete")

-- 4. WorldPOIs pin provider + faction filtering + zoom threshold + tooltips
local hud = CreateFrame("Frame")
local focused
local currentSpan = 30
local viewer = {
    GetSize = function() return 880, 530 end,
    GetViewSpan = function() return currentSpan end,
    GetVisibleTerrainBounds = function() return 0, 0, 1, 1 end,
    GetAnnotationLayer = function() return hud end,
    IsVisible = function() return true end,
    ProjectMapPoint = function(_, x, y) return x * 800 + 40, y * 450 + 40 end,
    ProjectWorldPoint = function(_, x, y) return x * 800 + 40, y * 450 + 40 end,
    FocusMapPoint = function(_, x, y, span) focused = { x, y, span }; return true end,
    GetScript = function() end,
}

local pinText = {
    pinKinds = {
        quest = "Misión", start = "Inicio", ["end"] = "Entrega", npc = "PNJ", route = "Guía",
        dungeon = "Mazmorra", raid = "Banda", flight = "Maestro de vuelo", transport = "Transporte", cave = "Cueva",
    },
    pinWatched = "Seguida", pinInspect = "Ver", pinInspectShift = "Shift",
    pinFocusQuest = "Centrar", pinFocusQuestShift = "Shift", pinFocusLocation = "Clic para centrar",
    pinNearby = "Cerca", pinMore = "+%d",
}
local layer = addon.CreatePinLayer(viewer, function() return 0.5, 0.5 end, pinText)
layer:SetRegion(azeroth, 1415)
layer:Update(0.5)

local counts = {}
local hasHordeFlight = false
local hasDeadminesPin = false
for _, pin in ipairs(layer.pins) do
    counts[pin.kind] = (counts[pin.kind] or 0) + 1
    if pin.kind == "flight" and pin.label:find("Grom'gol", 1, true) then
        hasHordeFlight = true
    end
    if pin.kind == "dungeon" and pin.label == "Deadmines" then
        hasDeadminesPin = true
        assert(pin.details and #pin.details >= 2, "dungeon pin should carry level and boss details")
    end
end
assert((counts.dungeon or 0) >= 8 and (counts.raid or 0) >= 2, "Eastern Kingdoms dungeons and raids missing")
assert((counts.flight or 0) >= 12, "Alliance Eastern Kingdoms flights missing")
assert((counts.transport or 0) >= 6, "Eastern Kingdoms transports missing")
assert((counts.cave or 0) >= 10, "Eastern Kingdoms caves missing")
assert(hasDeadminesPin, "Deadmines dungeon pin missing")
assert(not hasHordeFlight, "Alliance filter should hide Horde-only flights by default")

-- Caves should be hidden at span=30 (CAVE_SPAN=24) and visible at span=16
local function countVisibleKind(kind)
    local n = 0
    for _, frame in ipairs(layer.frames) do
        if frame:IsVisible() and frame.pin and frame.pin.kind == kind then
            n = n + 1
        end
    end
    return n
end
assert(countVisibleKind("cave") == 0, "caves must stay hidden at wide continent zoom")
currentSpan = 16
layer:Draw()
assert(countVisibleKind("cave") > 0, "caves should appear when zoomed in")

-- Enabling showAllFactions reveals Horde flights too
WorldTerrainSettings = { showAllFactions = true }
addon.InvalidatePins()
layer:Update(0.5)
for _, pin in ipairs(layer.pins) do
    if pin.kind == "flight" and pin.label:find("Grom'gol", 1, true) then
        hasHordeFlight = true
    end
end
assert(hasHordeFlight, "showAllFactions should expose Horde flight masters")

-- 5. RouteOverlay draws flight and sailing segments and cleans up
local routes = addon.CreateRouteOverlay(viewer)
routes:SetRegion(azeroth)
routes:Draw()
local routeHost = hud.children[#hud.children]
local visibleLines = 0
for _, line in ipairs(routeHost.lines) do
    if line:IsVisible() then visibleLines = visibleLines + 1 end
end
assert(visibleLines > 20, "route overlay should render flight and sailing segments")
local projectWorldPoint = viewer.ProjectWorldPoint
local routeCalls = {}
for _, line in ipairs(routeHost.lines) do
    for _, method in ipairs({ "SetColorTexture", "SetThickness", "SetStartPoint", "SetEndPoint", "Show", "Hide" }) do
        local original = line[method]
        line[method] = function(self, ...)
            routeCalls[method] = (routeCalls[method] or 0) + 1
            original(self, ...)
        end
    end
end

local firstLine = routeHost.lines[1]
local originalX, originalY = firstLine.startPoint[3], firstLine.startPoint[4]
viewer.ProjectWorldPoint = function(_, x, y) return x * 800 + 41, y * 450 + 40 end
routes:Draw()
assert(routeCalls.SetStartPoint == visibleLines and routeCalls.SetEndPoint == visibleLines
    and math.abs(firstLine.startPoint[3] - originalX - 1) < 1e-8 and firstLine.startPoint[4] == originalY,
    "route endpoints should follow the camera")
assert(not routeCalls.SetColorTexture and not routeCalls.SetThickness and not routeCalls.Show,
    "a camera move must avoid resending unchanged line style or visibility")

routeCalls = {}
local originalAlpha = firstLine.color[4]
currentSpan = 11
routes:Draw()
assert(routeCalls.SetColorTexture == visibleLines and firstLine.color[4] < originalAlpha
    and not routeCalls.SetThickness and not routeCalls.Show,
    "zoom should still update every visible line's fade")

routeCalls = {}
viewer.ProjectWorldPoint = function(_, x, y) return x * 800 + 40, y * 450 + 600 end
routes:Draw()
for _, line in ipairs(routeHost.lines) do
    assert(not line:IsVisible(), "routes above the viewport must be clipped")
end
assert(routeCalls.Hide == visibleLines, "clipping must hide every outgoing visible line")
routeCalls = {}
routes:Draw()
assert(not routeCalls.Hide, "already hidden lines must stay hidden without more calls")

viewer.ProjectWorldPoint = projectWorldPoint
routes:Draw()
assert(routeCalls.Show == visibleLines and firstLine:IsVisible(), "returning routes must become visible")
routes:Clear()
visibleLines = 0
for _, line in ipairs(routeHost.lines) do
    if line:IsVisible() then visibleLines = visibleLines + 1 end
end
assert(visibleLines == 0, "route overlay Clear() must hide all lines")

-- 6. Floating ZoneCard populates, focuses dungeon on click, and collapses/expands
viewer.overlayLevel = 150
local card = addon.CreateZoneCard(hud, viewer)
assert(card.frame:GetFrameLevel() == 150, "the zone card must use the viewer's overlay level")
assert(card and card.frame)
card:SetZone(azeroth, 1436)
assert(card.frame:IsVisible(), "zone card should show for Westfall")
assert(card:GetCurrentMapID() == 1436)
local expandedHeight = card.frame:GetHeight()
assert(expandedHeight > 80, "expanded Westfall zone card should show dungeon/flight/cave sections")

-- Find the dungeon row button and click it
local clickedDungeon = false
for _, child in ipairs(card.frame.children) do
    for _, sub in ipairs(child.children) do
        if sub.dungeon and sub.dungeon.name == "Deadmines" then
            sub.scripts.OnClick(sub)
            clickedDungeon = true
            break
        end
    end
end
assert(clickedDungeon and focused and focused[3] == 1.4, "clicking dungeon row on ZoneCard must focus entrance")

-- Toggle collapse button on card header
local collapseBtn = card.frame.children[1]
collapseBtn.scripts.OnClick(collapseBtn)
assert(WorldTerrainSettings.zoneCardCollapsed == true and card.frame:GetHeight() < expandedHeight,
    "collapsing zone card should shrink to header height")
collapseBtn.scripts.OnClick(collapseBtn)
assert(WorldTerrainSettings.zoneCardCollapsed == false and card.frame:GetHeight() == expandedHeight,
    "expanding zone card should restore full height")

print("ZoneData, WorldPOIs, RouteOverlay, and ZoneCard checks passed")
