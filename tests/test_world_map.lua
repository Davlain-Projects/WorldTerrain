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
