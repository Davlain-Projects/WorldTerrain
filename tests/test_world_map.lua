-- Run with the Forever profile of wow-ui-sim using --no-saved-vars --exec-lua @<this file> dump-tree.
-- The actual addon is loaded by the simulator from its TOC and XML manifests.
local map = WorldMapFrame
local toggle = assert(WorldTerrainToggle, "WorldTerrain failed to attach to the native map")
local overlay = assert(WorldTerrainOverlay)
local selector = assert(WorldTerrainRegion)
local objects = assert(WorldTerrainObjects)
-- The 70707 simulator implements the World Map but omits this native close callback.
C_Map.CloseWorldMapInteraction = C_Map.CloseWorldMapInteraction or function() end
-- Its mock quest log also invokes an incomplete gamepad handler on refresh.
local refreshQuestLog = map.RefreshQuestLog
map.RefreshQuestLog = function() end
local viewer
for _, child in ipairs({ overlay:GetChildren() }) do
    if child.SetTerrain then
        viewer = child
        break
    end
end
assert(viewer, "terrain viewport is missing")

local function update()
    viewer:GetScript("OnUpdate")(viewer, 1 / 20)
end

local function hasTerrainFaces()
    for _, frame in ipairs({ viewer:GetChildren() }) do
        for _, region in ipairs({ frame:GetRegions() }) do
            if region:IsObjectType("Texture") and region:IsVisible() and region:GetWidth() == 1 then
                local x, y = region:GetVertexOffset(1)
                if math.abs(x) + math.abs(y) > 1 then
                    return true
                end
            end
        end
    end
    return false
end

local function selectMap(mapID)
    -- Keep the canvas art on the simulator's built-in map because its map
    -- art data does not cover the fixture IDs. Exercise the installed hook.
    map.mapID = mapID
    map:OnMapChanged()
end

assert(not map:IsShown(), "expected a fresh simulator session")
ToggleWorldMap()
assert(map:IsVisible() and toggle:IsVisible(), "native world map and toggle should be visible")
assert(toggle:GetText() == "3D" and not overlay:IsShown(), "native map must open in 2D")
local startMapID = map:GetMapID()

selectMap(1414)
toggle:Click()
assert(overlay:IsVisible() and toggle:GetText() == "2D", "3D mode did not open")
update()
assert(hasTerrainFaces(), "Kalimdor dataset did not produce terrain")

-- Exercise the installed overlay telemetry with observable native queries.
do
    local bestMap, playerPos, worldPos = C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition, C_Map.GetWorldPosFromMapPos
    local mapPos, mapAtPos, mapInfo = C_Map.GetMapPosFromWorldPos, C_Map.GetMapInfoAtPosition, C_Map.GetMapInfo
    local cursorPoint, playerLevel, setMarker = viewer.GetCursorMapPoint, UnitLevel, viewer.SetMarker
    local normalizedCursorX, normalizedCursorY = 0.45, 0.50
    local playerX, playerY, level = 0.42, 0.45, 10
    local positionCalls, playerMapCalls, zoneCalls, markerCalls = 0, 0, 0, 0
    local zoneA, zoneB = 1411, 1413
    local reverseZones = false
    local worldSize = 64 * 1600 / 3
    C_Map.GetBestMapForUnit = function(unit)
        if unit == "player" then playerMapCalls = playerMapCalls + 1 end
        return 1414
    end
    C_Map.GetPlayerMapPosition = function(mapID, unit)
        if mapID == 1414 and unit == "player" then
            positionCalls = positionCalls + 1
            return CreateVector2D(playerX, playerY)
        end
        return playerPos(mapID, unit)
    end
    C_Map.GetWorldPosFromMapPos = function(mapID, pos)
        if mapID == 1414 then
            local x, y = pos:GetXY()
            return 1, CreateVector2D((0.5 - y) * worldSize, (0.5 - x) * worldSize)
        end
        return worldPos(mapID, pos)
    end
    C_Map.GetMapPosFromWorldPos = function(continent, point, mapID)
        if continent == 1 and (mapID == 1414 or mapID == zoneA or mapID == zoneB) then
            local north, west = point:GetXY()
            return mapID, CreateVector2D(0.5 - west / worldSize, 0.5 - north / worldSize)
        end
        return mapPos(continent, point, mapID)
    end
    C_Map.GetMapInfoAtPosition = function(mapID, x, y)
        if mapID == 1414 then
            zoneCalls = zoneCalls + 1
            return { mapID = (x < 0.5) ~= reverseZones and zoneA or zoneB }
        end
        return mapAtPos(mapID, x, y)
    end
    C_Map.GetMapInfo = function(mapID)
        if mapID == zoneA or mapID == zoneB then
            return { mapID = mapID, name = mapID == zoneA and "Telemetry West" or "Telemetry East",
                mapType = Enum.UIMapType.Zone }
        end
        return mapInfo(mapID)
    end
    viewer.GetCursorMapPoint = function() return normalizedCursorX, normalizedCursorY end
    UnitLevel = function(unit, ...)
        if unit == "player" then return level end
        return playerLevel(unit, ...)
    end
    viewer.SetMarker = function(self, ...)
        markerCalls = markerCalls + 1
        return setMarker(self, ...)
    end

    local banner = assert(WorldTerrainZoneBanner)
    local label
    for _, region in ipairs({ banner:GetRegions() }) do
        if region:IsObjectType("FontString") then label = region break end
    end
    assert(label)
    local function readCoords()
        for _, child in ipairs({ overlay:GetChildren() }) do
            for _, region in ipairs({ child:GetRegions() }) do
                local value = region:IsObjectType("FontString") and region:GetText()
                if value and value:find("Cursor:", 1, true) then return value end
            end
        end
    end
    local function tick(elapsed)
        overlay:GetScript("OnUpdate")(overlay, elapsed or 0.25)
    end

    tick()
    assert(label:GetText():find("Telemetry West", 1, true), "initial hover must show the zone")
    local initialCoords = assert(readCoords())
    assert(initialCoords:find("42.0, 45.0", 1, true), "initial player coordinates must be sampled")
    positionCalls, playerMapCalls, zoneCalls, markerCalls = 0, 0, 0, 0
    for _ = 1, 4 do tick() end
    print("WT_IDLE_SIM", "stationary", positionCalls, playerMapCalls, zoneCalls, markerCalls)
    assert(positionCalls == 4, "stationary overlay must sample player coordinates once per poll")
    assert(zoneCalls == 0, "unchanged pointer must not repeat expensive zone queries on every poll")
    assert(markerCalls == 0 and readCoords() == initialCoords, "idle UI should remain stable")

    local initialBanner = label:GetText()
    level = 60
    tick()
    assert(label:GetText() ~= initialBanner, "player level changes must update zone coloring")
    assert(zoneCalls == 0, "a player level change must not recalculate the zone under the pointer")

    playerX = 0.43
    tick()
    assert(markerCalls == 1 and readCoords():find("43.0, 45.0", 1, true), "moving must update the player marker and coordinates")

    normalizedCursorX = 0.56
    tick()
    assert(zoneCalls == 1 and label:GetText():find("Telemetry East", 1, true)
        and readCoords():find("56.0, 50.0", 1, true), "cursor movement must update zone and coordinates")

    -- Native metadata can arrive after opening even with a stationary cursor.
    reverseZones = true
    tick(2)
    assert(zoneCalls == 2 and label:GetText():find("Telemetry West", 1, true),
        "stationary zone metadata should be refreshed periodically")

    normalizedCursorX = nil
    local centerX = viewer:GetViewCenter()
    tick()
    local centerZone = centerX < 0.5 and "Telemetry East" or "Telemetry West"
    assert(zoneCalls == 3 and not readCoords() and label:GetText():find(centerZone, 1, true),
        "leaving the viewport must replace cursor coordinates with the camera-center zone")

    C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition, C_Map.GetWorldPosFromMapPos = bestMap, playerPos, worldPos
    C_Map.GetMapPosFromWorldPos, C_Map.GetMapInfoAtPosition, C_Map.GetMapInfo = mapPos, mapAtPos, mapInfo
    viewer.GetCursorMapPoint, UnitLevel, viewer.SetMarker = cursorPoint, playerLevel, setMarker
end

local kalimdorTitle = selector:GetText()
local overviewSpan = viewer:GetViewSpan()
assert(overviewSpan > 10, "expected a continent overview")

local objectsOn = objects:GetText()
assert(objects:IsVisible() and viewer.SetObjectsEnabled, "scenery control is unavailable")
objects:Click()
update()
assert(WorldTerrainSettings.objects == false and objects:GetText() ~= objectsOn, "scenery setting did not turn off")
assert(overlay:IsVisible() and hasTerrainFaces(), "turning off scenery must preserve terrain")
toggle:Click()
toggle:Click()
assert(WorldTerrainSettings.objects == false and objects:GetText() ~= objectsOn, "scenery setting did not survive reopening the terrain view")
objects:Click()
assert(WorldTerrainSettings.objects == true and objects:GetText() == objectsOn, "scenery setting did not turn back on")

WorldTerrainZoomIn:Click()
update()
assert(viewer:GetViewSpan() < overviewSpan and hasTerrainFaces(), "zoom did not redraw terrain")
WorldTerrainReset:Click()
update()
assert(viewer:GetViewSpan() == overviewSpan, "reset did not restore the selected overview")

local graphicsOptions = assert(WorldTerrainOptions, "graphics options button is missing")
assert(graphicsOptions:IsVisible(), "graphics options button should be visible in toolbar")

local search = assert(WorldTerrainSearch, "quick search box is missing")
local searchClear = assert(WorldTerrainSearchClear, "search clear button is missing")
assert(search:IsVisible(), "quick search box should be visible in toolbar")
search:SetText("Deadmines")
-- The client delivers OnTextChanged after the calling script returns, as it
-- does for typed text; deliver it here to check the typed-query state.
search:GetScript("OnTextChanged")(search, true)
assert(searchClear:IsVisible(), "search clear button should appear when text is entered")
searchClear:Click()
assert(search:GetText() == "" and not searchClear:IsShown(), "search clear button did not clear query")

selectMap(1415)
update()
assert(selector:GetText() ~= kalimdorTitle and hasTerrainFaces(), "continent switch did not change terrain")
assert(map:GetMapID() == 1415, "3D must not navigate the native canvas")
local easternKingdomsTitle = selector:GetText()

local locations = { 2521, 2524, 1459, 1460, 1461 }
local seenTitles = { [kalimdorTitle] = true, [easternKingdomsTitle] = true }
for _, mapID in ipairs(locations) do
    selectMap(mapID)
    update()
    local title = selector:GetText()
    assert(not seenTitles[title], "opened the wrong location for map " .. mapID)
    assert(hasTerrainFaces(), "missing faces for map " .. mapID)
    seenTitles[title] = true
end
selectMap(1415)

toggle:Click()
assert(map:IsVisible() and map.ScrollContainer:IsVisible(), "2D toggle hid the native canvas")
assert(not overlay:IsShown() and toggle:GetText() == "3D", "2D mode did not open")
assert(map:GetMapID() == 1415, "2D toggle changed the map selection")

toggle:Click()
map.mapID = startMapID
ToggleWorldMap()
assert(not map:IsShown() and not overlay:IsShown() and toggle:GetText() == "3D",
    "closing the world map did not return to 2D")
ToggleWorldMap()
assert(map:IsVisible() and not overlay:IsShown(), "world map did not reopen in 2D")

-- Exercise the handoff contract with known map projections. The simulator
-- does not include these client map assignments or the loaded canvases.
local getMapInfo, getPosition, getWorldPoint = C_Map.GetMapInfo, C_Map.GetMapPosFromWorldPos, C_Map.GetWorldPosFromMapPos
local getWorldSize, getArtLayers = C_Map.GetMapWorldSize, C_Map.GetMapArtLayers
local getMapAtPosition = C_Map.GetMapInfoAtPosition
local setMapID, panAndZoom = map.SetMapID, map.InstantPanAndZoom
local menu = MenuUtil.CreateContextMenu
local canvas = map.ScrollContainer
local minZoom, maxZoom, extents = canvas.GetScaleForMinZoom, canvas.GetScaleForMaxZoom, canvas.CalculateScrollExtentsAtScale
local pan, canZoom, projected
local fixtures = {
    [1414] = { mapID = 1414, mapType = Enum.UIMapType.Continent },
    [1415] = { mapID = 1415, mapType = Enum.UIMapType.Continent },
    [1429] = { mapID = 1429, mapType = Enum.UIMapType.Zone },
}
C_Map.GetMapInfo = function(id)
    return fixtures[id] or getMapInfo(id)
end
C_Map.GetMapPosFromWorldPos = function(continentID, world, destination)
    if continentID == 0 and destination == 1429 then
        local northing, westing = world:GetXY()
        projected = { northing, westing }
        return destination, CreateVector2D(0.34, 0.68)
    end
    if (continentID == 0 and destination == 1415) or (continentID == 1 and destination == 1414) then
        return destination, CreateVector2D(0.51, 0.74)
    end
end
C_Map.GetWorldPosFromMapPos = function(uiMapID, point)
    if uiMapID == 1429 then
        local x, y = point:GetXY()
        return 0, CreateVector2D((0.5 - 0.77) * 102400 / 3 + (0.5 - y) * 2300,
            (0.5 - 0.52) * 102400 / 3 + (0.5 - x) * 3400)
    end
    return getWorldPoint(uiMapID, point)
end
C_Map.GetMapInfoAtPosition = function(id)
    return id == 1415 and fixtures[1429] or nil
end
C_Map.GetMapWorldSize = function()
    return 3400, 2300
end
C_Map.GetMapArtLayers = function()
    return { {} }
end
canvas.GetScaleForMinZoom = function() return 1 end
canvas.GetScaleForMaxZoom = function() return canZoom and 4 or 1 end
canvas.CalculateScrollExtentsAtScale = function(_, scale)
    local pad = 1 / (2 * scale)
    return pad, 1 - pad, pad, 1 - pad
end
map.SetMapID = function(self, id) self.mapID = id end
map.InstantPanAndZoom = function(_, scale, x, y, ignoreRatio)
    assert(ignoreRatio, "exact coordinates must not be interpolated toward the old center")
    pan = { scale, x, y }
end

local selections = {}
local function recordMenu()
    return {
        CreateButton = recordMenu,
        CreateRadio = function(_, _, _, onSelect, region)
            selections[region.key] = function() onSelect(region) end
        end,
    }
end
MenuUtil.CreateContextMenu = function(owner, generate)
    generate(owner, recordMenu())
end

map.mapID = 1415
toggle:Click()
toggle:Click()
assert(map:GetMapID() == 1415 and not pan, "untouched 3D must preserve the stock map and center")
canZoom = true
toggle:Click()
viewer:SetTerrain("Azeroth", 0.52, 0.77, 4)
toggle:Click()
assert(map:GetMapID() == 1429 and pan and pan[2] == 0.34 and pan[3] == 0.68,
    "2D must open the visible zone at the projected camera point")
assert(math.abs(projected[1] - (0.5 - 0.77) * 102400 / 3) < 0.001
    and math.abs(projected[2] - (0.5 - 0.52) * 102400 / 3) < 0.001, "inverse world coordinates transposed axes")

toggle:Click()
selector:Click()
assert(selections.Kalimdor)
selections.Kalimdor()
toggle:Click()
assert(map:GetMapID() == 1414, "explicit region selection must carry across to 2D")
assert(selections.AzsharaCrater, "manual terrain selection is missing")
pan = nil
toggle:Click()
selections.AzsharaCrater()
toggle:Click()
assert(map:GetMapID() == 1414 and not pan, "regions without a native canvas must leave 2D untouched")
pan, canZoom = nil, false
map.mapID = 1429
toggle:Click()
viewer:SetTerrain("Azeroth", 0.52, 0.77, 4)
toggle:Click()
assert(map:GetMapID() == 1429 and not pan, "camera handoff must respect locked 2D zoom")

map.SetMapID, map.InstantPanAndZoom = setMapID, panAndZoom
canvas.GetScaleForMinZoom, canvas.GetScaleForMaxZoom, canvas.CalculateScrollExtentsAtScale = minZoom, maxZoom, extents
C_Map.GetMapInfo, C_Map.GetMapPosFromWorldPos, C_Map.GetWorldPosFromMapPos = getMapInfo, getPosition, getWorldPoint
C_Map.GetMapWorldSize, C_Map.GetMapArtLayers = getWorldSize, getArtLayers
C_Map.GetMapInfoAtPosition = getMapAtPosition
MenuUtil.CreateContextMenu = menu
map.mapID = startMapID
map.RefreshQuestLog = refreshQuestLog

print("WorldTerrain integration passed")
