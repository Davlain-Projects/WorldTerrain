local methods = {}
methods.__index = methods

local function widget(parent, layer, sublevel)
    return setmetatable({
        parent = parent,
        layer = layer,
        sublevel = sublevel,
        width = 880,
        height = 530,
        visible = true,
        scripts = {},
        textures = {},
        children = {},
    }, methods)
end

function CreateFrame(_, _, parent)
    local frame = widget(parent)
    if parent then
        parent.children[#parent.children + 1] = frame
    end
    return frame
end

function methods:CreateTexture(_, layer, _, sublevel)
    local texture = widget(self, layer, sublevel)
    texture.blendMode = "BLEND"
    texture.vertices = {}
    self.textures[#self.textures + 1] = texture
    return texture
end

function methods:CreateFontString()
    return widget(self)
end

function methods:SetSize(width, height)
    self.width, self.height = width, height
end

function methods:SetPoint(...)
    self.point = { ... }
end

function methods:SetColorTexture(...)
    self.color = { ... }
    self.file = nil
end
function methods:SetVertexColor(...)
    self.color = { ... }
    self.gradient = nil
    self.gradientAlpha = nil
end
function CreateColor(r, g, b, a)
    return {
        r = r, g = g, b = b, a = a,
        SetRGBA = function(self, r, g, b, a)
            self.r, self.g, self.b, self.a = r, g, b, a
        end,
    }
end
function methods:SetGradient(orientation, left, right)
    assert(orientation == "HORIZONTAL")
    assert(left.r == left.g and left.g == left.b and right.r == right.g and right.g == right.b)
    self.gradient = { left.r, right.r }
    self.gradientAlpha = { left.a, right.a }
    local mean = (2 * left.r + right.r) / 3
    self.color = { mean, mean, mean, (2 * left.a + right.a) / 3 }
end
function methods:SetTexture(file, horizontal, vertical, filter)
    if file == 890103 and filter == "TRILINEAR" then
        error("Filter unavailable in this fixture")
    end
    self.textureAsset = file
    if type(file) == "string" then
        file = tonumber(file:match("(%d+)$"))
        if file == 890202 or file == 890302 or file == 56791 then return false end
    elseif file == 56792 then
        return false
    end
    self.file = file
    self.wrapHorizontal, self.wrapVertical, self.filter = horizontal, vertical, filter
    self.textureLoads = (self.textureLoads or 0) + 1
    return file ~= 999
end
function methods:SetTexCoord(...) self.uv = { ... } end
function methods:SetBlendMode(mode) self.blendMode = mode end
function methods:SetText(value) self.text = value end
function methods:SetTextColor() end
function methods:SetClipsChildren(value) self.clips = value end
function methods:SetAllPoints() end
function methods:EnableMouse() end
function methods:EnableMouseWheel() end
function methods:SetSnapToPixelGrid() end
function methods:SetTexelSnappingBias() end
function methods:SetFrameLevel(value) self.level = value end
function methods:GetFrameLevel() return self.level or 0 end
function methods:GetSize() return self.width, self.height end
function methods:GetWidth() return self.width end
function methods:GetHeight() return self.height end
function methods:GetLeft() return 0 end
function methods:GetBottom() return 0 end
function methods:GetEffectiveScale() return 1 end
function methods:SetScript(event, handler) self.scripts[event] = handler end
function methods:IsVisible() return self.visible end
function methods:Show() self.visible = true end
function methods:Hide() self.visible = false end

function methods:SetVertexOffset(index, x, y)
    assert(x == x and y == y and math.abs(x) < 1e6 and math.abs(y) < 1e6, "invalid vertex")
    self.vertices[index] = { x, y }
end

local mouseX, mouseY, mouseButton = 440, 265
function GetCursorPosition() return mouseX, mouseY end
function IsMouseButtonDown(button) return mouseButton == button end

local function heightBytes(height)
    local unsigned = height % 65536
    return string.char(unsigned % 256, math.floor(unsigned / 256))
end

local function fixture(samples, altitude)
    local data = {}
    for row = 0, samples - 1 do
        for column = 0, samples - 1 do
            data[#data + 1] = heightBytes(altitude(column, row))
        end
    end
    return table.concat(data)
end

local tileKey = 21 * 64 + 14
local ns = {
    samples = 5,
    terrain = {
        hill = {
            tiles = { [tileKey] = fixture(5, function(col, row) return -15 + col * 20 + row * 4 end) },
            bounds = { [tileKey] = { -15, 81 } },
        },
        flat = {
            tiles = { [tileKey] = fixture(5, function() return -50 end) },
        },
    },
}
assert(loadfile("WorldTerrain/SceneObjects.lua"))("WorldTerrain", ns)
assert(loadfile("WorldTerrain/Viewer.lua"))("WorldTerrain", ns)
local viewer = ns.CreateViewer(CreateFrame("Frame"))
assert(viewer.overlayLevel > viewer:GetFrameLevel() + 12288 / 64,
    "map panels must stay above every frame that can hold faces")
local centerX, centerY = 14.5 / 64, 21.5 / 64

local function update()
    local callback = viewer.scripts.OnUpdate
    if callback then
        callback(viewer, 1 / 20)
    end
end

local function getFaces(subject)
    local faces = {}
    for _, child in ipairs((subject or viewer).children) do
        for _, texture in ipairs(child.textures) do
            if texture.visible and #texture.vertices == 4 and texture.width == 1 and texture.height == 1 then
                local vertices = texture.vertices
                faces[#faces + 1] = table.concat({
                    vertices[1][1], vertices[1][2], vertices[2][1], vertices[2][2],
                    vertices[3][1], vertices[3][2], vertices[4][1], vertices[4][2],
                }, ",")
            end
        end
    end
    return faces
end

local function terrainTextures()
    local textures = {}
    for _, child in ipairs(viewer.children) do
        for _, texture in ipairs(child.textures) do
            if texture.visible and #texture.vertices == 4 and texture.width == 1 then
                textures[#textures + 1] = texture
            end
        end
    end
    return textures
end

local function geometry()
    return table.concat(getFaces(), "\n")
end

assert(viewer:SetTerrain("flat", centerX, centerY, 1))
update()
assert(#getFaces() == 32, "near view should render each cell's two faces")
local flat = geometry()
assert(viewer:SetTerrain("hill", centerX, centerY, 1))
update()
local hill = geometry()
assert(hill ~= flat, "elevation changed only color instead of geometry")
local x, y = viewer:ProjectMapPoint(14.75 / 64, 21.25 / 64)
local expectedScale = math.min(880, 530 * 1.65)
local expectedY = 265 + (0.25 * math.sin(math.rad(62)) + 16 / (1600 / 3) * math.cos(math.rad(62))) * expectedScale
assert(x and math.abs(x - (440 + expectedScale * 0.25)) < 1e-5, "east should project screen right")
assert(y and math.abs(y - expectedY) < 1e-5, "north and altitude should project screen up at true scale")
assert(not viewer:ProjectMapPoint(0, 0), "a label on a missing tile should stay hidden")
local left, top, right, bottom = viewer:GetVisibleTerrainBounds()
assert(left == 14/64 and top == 21/64 and right == 15/64 and bottom == 22/64,
    "visible bounds should match the tile used by the mesh")

local redraws = 0
viewer.OnViewChanged = function()
    redraws = redraws + 1
end

viewer:Rotate(math.pi / 3, -0.2)
update()
local tilted = geometry()
assert(tilted ~= hill and #tilted > 0, "rotation should change geometry")
assert(redraws == 1, "view callback should follow changed terrain geometry")
viewer:SetMarker(centerX, centerY)
update()
assert(geometry() == tilted, "moving marker changed the terrain mesh")
assert(redraws == 1, "moving only the marker triggered a full redraw")
viewer:Zoom(1.2)
update()
assert(geometry() ~= tilted, "zoom should change geometry")
viewer:ResetView()
update()
assert(geometry() == hill, "reset should restore selected view")

mouseX, mouseY = x, y
viewer.scripts.OnMouseWheel(viewer, 1)
viewer.scripts.OnMouseWheel(viewer, 1)
update()
local zoomedX, zoomedY = viewer:ProjectMapPoint(14.75 / 64, 21.25 / 64)
assert(math.abs(zoomedX - x) < 1e-5 and math.abs(zoomedY - y) < 1e-5, "queued zoom drifted from the cursor")
assert(viewer:GetViewSpan() < 1 / 1.31, "queued wheel ticks did not compound")

viewer:ResetView()
update()
mouseButton = "RightButton"
viewer.scripts.OnMouseDown(viewer, mouseButton)
mouseX, mouseY = mouseX - 60, mouseY + 45
update()
local pannedX, pannedY = viewer:ProjectMapPoint(14.75 / 64, 21.25 / 64)
assert(math.abs(pannedX - (x - 60)) < 1e-5 and math.abs(pannedY - (y + 45)) < 1e-5,
    "panning should move projected features with the cursor")
local centerAfterX, centerAfterY = viewer:GetViewCenter()
assert(math.abs(centerAfterX - (centerX + 60 / (expectedScale * 64))) < 1e-6
    and math.abs(centerAfterY - (centerY + 45 / (expectedScale * math.sin(math.rad(62)) * 64))) < 1e-6,
    "the center for returning to the native map must use the panned world coordinates")
viewer.scripts.OnMouseUp(viewer, mouseButton)

mouseButton = "LeftButton"
viewer.scripts.OnMouseDown(viewer, mouseButton)
mouseX, mouseY = mouseX + 30, mouseY - 12
update()
assert(geometry() ~= hill, "drag should rotate the view")
viewer.scripts.OnMouseUp(viewer, mouseButton)
mouseButton = nil

local sample = fixture(5, function() return -515 end)
ns.terrain.global = { tiles = {}, bounds = {} }
for index = 0, 64 * 64 - 1 do
    ns.terrain.global.tiles[index] = sample
    ns.terrain.global.bounds[index] = { -515, -515 }
end
assert(viewer:SetTerrain("global"))
update()
assert(#getFaces() == 8192, "overview should preserve every tile at world scale")

-- The overview exhausted the finer mesh budget. On a later zoom the cached
-- coarse step must not suppress detail that fits the new viewport.
do
    local warm = ns.CreateViewer(CreateFrame("Frame"))
    local cold = ns.CreateViewer(CreateFrame("Frame"))
    assert(warm:SetTerrain("global"))
    warm.scripts.OnUpdate(warm, 1/20)
    assert(warm:FocusMapPoint(0.51, 0.49, 2))
    assert(cold:SetTerrain("global", 0.51, 0.49, 2))
    warm.scripts.OnUpdate(warm, 1/20)
    cold.scripts.OnUpdate(cold, 1/20)
    local a, b = getFaces(warm), getFaces(cold)
    assert(#a > 0 and #a == #b and table.concat(a, "|") == table.concat(b, "|"),
        "a previously rejected grid must be re-evaluated at the new camera")
end
viewer:Zoom(10000)
viewer:Rotate(-math.pi / 4, -math.pi)
update()
assert(#getFaces() > 0 and #getFaces() <= 8192, "close tilted view exceeded the geometry budget")
local yaw, elevation, pixelsPerYard = viewer:GetCameraOrientation()
assert(math.abs(viewer:GetViewSpan() * (1600/3) - 40) < 1e-5
    and math.abs(pixelsPerYard - expectedScale/40) < 1e-5 and yaw and elevation,
    "camera's close bound or actor scale no longer uses physical ground dimensions")
assert(viewer:FocusMapPoint(0.35, 0.55, 0.12))
update()
local focusedX, focusedY = viewer:GetViewCenter()
local focusedYaw, focusedElevation = viewer:GetCameraOrientation()
assert(focusedX == 0.35 and focusedY == 0.55 and viewer:GetViewSpan() == 0.12
    and focusedYaw == yaw and focusedElevation == elevation, "NPC focus must preserve camera orientation")
assert(not viewer:FocusMapPoint(-1, 0.55, 0.12), "invalid coordinates should not change the view")

local centerOffset = heightBytes(math.floor(800 / 3 * 32 + 0.5))
local zeroRotation = heightBytes(0)
local house = {
    vertices = { -20,-20,0, 20,-20,0, 20,-20,80, -20,-20,80, 20,20,80, -20,20,80 },
    faces = { 1,2,3, 1,3,4, 4,3,5, 4,5,6 },
    colors = { 0xBD8556 },
    materials = string.char(1,1,1,1),
    textureIDs = { 56789 },
    uvs = { 0,0, 2,0, 2,1, 0,0, 2,1, 0,1, 0,1, 2,1, 2,2, 0,1, 2,2, 0,2 },
}
ns.samples = 17
ns.terrain.scenery = {
    tiles = { [tileKey] = fixture(17, function() return -50 end) },
    textures = { [tileKey] = 23456 },
    groundTextures = { [tileKey] = 23457 },
}
ns.objectModels = { [65]={ kind="wmo", radius=90 } }
ns.GetObjectModel = function(id) if id == 65 then return house end end
ns.objectTiles = { scenery = {
    [tileKey] = string.char(65,0,0,0) .. centerOffset .. centerOffset .. heightBytes(-50 * 8)
        .. zeroRotation .. zeroRotation .. zeroRotation .. heightBytes(1024),
} }
assert(viewer:SetTerrain("scenery", centerX, centerY, 1))
viewer:Rotate(0.3, 0)
update()
local buildings, ground, minimap, alphaRamps = 0, 0, 0, 0
local groundNodes = {}
for _, texture in ipairs(terrainTextures()) do
    if texture.file == 56789 then
        buildings = buildings + 1
        assert(texture.blendMode == "DISABLE" and texture.filter == "TRILINEAR",
            "opaque scenery should ignore specular alpha and use mipmapped filtering")
    end
    if texture.file == 23457 then
        ground = ground + 1
        local l = texture.gradientAlpha and texture.gradientAlpha[1] or texture.color[4]
        local r = texture.gradientAlpha and texture.gradientAlpha[2] or texture.color[4]
        if l ~= r then alphaRamps = alphaRamps + 1 end
        local vertices = texture.vertices
        local points = {
            { vertices[1][1], vertices[1][2]+1, l },
            { vertices[2][1], vertices[2][2], l },
            { vertices[3][1]+1, vertices[3][2]+1, r },
        }
        for _, point in ipairs(points) do
            local key = string.format("%.5f,%.5f", point[1], point[2])
            assert(not groundNodes[key] or math.abs(groundNodes[key]-point[3]) < 1e-5,
                "ground patch has an opacity jump at a shared vertex")
            groundNodes[key] = point[3]
        end
    end
    if texture.file == 23456 then minimap = minimap + 1 end
end
assert(buildings == 4, "house walls and roof did not produce projected mesh faces")
assert(ground > 0 and minimap > ground, "clean ground should cover the house footprint only")
assert(alphaRamps > 1, "nearby building footprint should feather continuously at its boundaries")
assert(viewer:ProjectMapPoint(centerX, centerY), "a roof hid an annotation on the terrain below")

viewer:Rotate(0, math.rad(28))
update()
assert(not viewer:ProjectNPCPoint(centerX, centerY), "opaque roof did not hide the model on the interior floor")
assert(viewer:ProjectNPCPoint(centerX, centerY, 85), "projection blocked an actor above the rooftop")
assert(viewer:ProjectMapPoint(centerX, centerY), "scenery occlusion incorrectly hid the pin fallback")
viewer:Rotate(0, -math.rad(28))
update()

local SCENERY = "Interface\\AddOns\\WorldTerrain\\SceneryMaterials\\"
ns.sceneryMaterials = { [56789] = 1, [56791] = 1, [56792] = 2, [56793] = 2 }
for _, fixture in ipairs({
    { 56789, "Interface\\AddOns\\WorldTerrain\\SceneryMaterials\\56789" },
    { 56791, 56791 },
    { 56792, "Interface\\AddOns\\WorldTerrain\\SceneryMaterials\\56792" },
    { 56793, 56793 },
}) do
    house.textureIDs[1] = fixture[1]
    viewer:Rotate(0.02, 0)
    update()
    local bound
    for _, texture in ipairs(terrainTextures()) do
        if texture.file == fixture[1] then
            bound = texture
            break
        end
    end
    assert(bound and bound.textureAsset == fixture[2] and bound.filter == "TRILINEAR"
        and bound.blendMode == "DISABLE", "scenery asset fallback changed precedence, filter or opacity")
end
-- A texture shared by walls and cutouts has a separate copy without alpha.
house.textureIDs[1] = 56789
ns.sceneryOpaque = { [56789] = "o" }
local function boundHouseAsset(mode)
    house.blendModes = { mode }
    viewer:Rotate(0.02, 0)
    update()
    for _, texture in ipairs(terrainTextures()) do
        if texture.file == 56789 or texture.textureAsset == SCENERY .. "56789o" then
            return texture.textureAsset
        end
    end
end
assert(boundHouseAsset("DISABLE") == SCENERY .. "56789o", "opaque walls must use the copy without alpha")
assert(boundHouseAsset("ALPHAKEY") == SCENERY .. "56789", "cutouts must keep their original alpha")
assert(boundHouseAsset("DISABLE") == SCENERY .. "56789o", "switching back to opaque must rebind the texture")
ns.sceneryOpaque = nil
ns.sceneryMaterials = nil

house.blendModes = { "ALPHAKEY" }
viewer:Rotate(-0.02, 0)
update()
local cutouts = 0
for _, texture in ipairs(terrainTextures()) do
    if texture.file == 56789 then
        cutouts = cutouts + 1
        assert(texture.blendMode == "BLEND" and texture.filter == "TRILINEAR",
            "cutouts must preserve the rendered map behind transparent texels")
    end
end
assert(cutouts > 0, "cutout material should retain its texture")
house.blendModes = nil

local placement = ns.objectTiles.scenery[tileKey]
ns.objectTiles.scenery[tileKey] = placement:sub(1, 12) .. heightBytes(9000) .. placement:sub(15)
local scene = { candidates = {}, candidatePool = {}, points = {} }
local camera = { span = 1, halfWidth = 440, halfHeight = 265, scale = 800 }
ns.AppendScenery(scene, "scenery", camera, 14, 21, 15, 22, false, 10,
    function(_, wx, wy)
        return 440 + (wx - 14.5) * 800, 265 - (wy - 21.5) * 800, -wy
    end,
    function(count) return count + 1 end)
local roofCorner = scene.points[3]
local east = (roofCorner.worldX - 14.5) * (1600 / 3)
local south = (roofCorner.worldY - 21.5) * (1600 / 3)
assert(math.abs(east - 20) < 0.02 and math.abs(south - 20) < 0.02 and roofCorner.height == 30,
    "placement rotation, horizontal axes and positive height did not match the verified game convention")
ns.objectTiles.scenery[tileKey] = placement

local builtGeometry = geometry()
viewer:Rotate(math.pi / 3, -0.3)
update()
assert(geometry() ~= builtGeometry, "object mesh did not rotate with terrain")
viewer:SetObjectsEnabled(false)
update()
for _, texture in ipairs(terrainTextures()) do
    assert(texture.file ~= 56789, "scenery toggle left building texture active")
    assert(texture.file == 23456, "scenery toggle did not restore the original minimap everywhere")
end
viewer:SetObjectsEnabled(true)
update()

-- The clean image shows the seabed, so it must not replace visible water.
local function cleanFaces(region, water)
    ns.terrain[region] = {
        tiles = ns.terrain.scenery.tiles,
        textures = ns.terrain.scenery.textures,
        groundTextures = ns.terrain.scenery.groundTextures,
        water = water,
    }
    ns.objectTiles[region] = ns.objectTiles.scenery
    assert(viewer:SetTerrain(region, centerX, centerY, 1))
    update()
    local count = 0
    for _, texture in ipairs(terrainTextures()) do
        if texture.file == 23457 and (texture.gradientAlpha or texture.color[4] > 0) then
            count = count + 1
        end
    end
    return count
end
local dryGround = cleanFaces("dry", nil)
assert(dryGround > 0, "a dry house lost its clean ground")
assert(cleanFaces("flooded", { [tileKey] = string.rep("\255", 512) }) == 0,
    "clean ground replaced visible water around a dock")
local shore = cleanFaces("shore", { [tileKey] = string.rep("\255\255\255\255\0\0\0\0", 64) })
assert(shore > 0 and shore < dryGround, "only the dry side of the shore should use clean ground")
assert(cleanFaces("badWater", { [tileKey] = "\255" }) == dryGround, "invalid water data changed the map")

ns.terrain.noCleanTexture = {
    tiles = ns.terrain.scenery.tiles,
    textures = ns.terrain.scenery.textures,
    groundTextures = { [tileKey] = 999 },
}
ns.objectTiles.noCleanTexture = ns.objectTiles.scenery
assert(viewer:SetTerrain("noCleanTexture", centerX, centerY, 1))
update()
for _, texture in ipairs(terrainTextures()) do
    assert(texture.file == 23456 or texture.file == 56789 or texture.color[4] == 0,
        "an unavailable clean-ground texture covered minimap art with a fallback polygon")
end

ns.samples = 5
local tiled = fixture(5, function() return 40 end)
ns.terrain.textured = { tiles = { [tileKey] = tiled }, textures = { [tileKey] = 12345 } }
ns.terrain.textureMissing = { tiles = { [tileKey] = tiled }, textures = { [tileKey] = 999 } }
assert(viewer:SetTerrain("textured", centerX, centerY, 1))
update()
local loaded = 0
for _, texture in ipairs(terrainTextures()) do
    assert(texture.file == 12345, "native minimap asset was not bound")
    local vertices, uv = texture.vertices, texture.uv
    local sceneX = { vertices[1][1], vertices[2][1], vertices[3][1] + 1, vertices[4][1] + 1 }
    local sceneY = { vertices[1][2] + 1, vertices[2][2], vertices[3][2] + 1, vertices[4][2] }
    assert(#uv == 8, "four texture corners must follow face geometry")
    for vertex = 1, 4 do
        local u = 0.5 + (sceneX[vertex] - 440) / expectedScale
        local v = 0.5 - (sceneY[vertex] - 265) / (expectedScale * math.sin(math.rad(62)))
        assert(math.abs(u - uv[2 * vertex - 1]) < 1e-5 and math.abs(v - uv[2 * vertex]) < 1e-5,
            "tile texture was mirrored, rotated or cropped incorrectly")
    end
    loaded = loaded + texture.textureLoads
end
viewer:Rotate(0, 0.02)
update()
local reloaded = 0
for _, texture in ipairs(terrainTextures()) do
    reloaded = reloaded + texture.textureLoads
end
assert(reloaded == loaded, "changing pitch needlessly rebound unchanged source textures")

local scheduledRelease
C_Timer = {
    After = function(delay, callback)
        assert(delay > 0, "closed-map asset release should allow quick reopens")
        scheduledRelease = callback
    end,
}
viewer:Hide()
viewer.scripts.OnHide(viewer)
viewer:Show()
assert(scheduledRelease)
scheduledRelease()
assert(terrainTextures()[1].file == 12345, "asset released after viewer had already opened again")
viewer:Hide()
viewer.scripts.OnHide(viewer)
scheduledRelease()
assert(not terrainTextures()[1].file, "long-hidden viewer kept native assets bound")
viewer:Show()
update()
assert(terrainTextures()[1].file == 12345, "opening the viewer did not restore native assets")

assert(viewer:SetTerrain("textureMissing", centerX, centerY, 1))
update()
for _, texture in ipairs(terrainTextures()) do
    assert(not texture.file, "missing native asset did not restore fallback fill")
    assert(texture.uv[1] == 0 and texture.uv[2] == 1 and texture.uv[3] == 0 and texture.uv[4] == 1,
        "fallback inherited the previous terrain texture coordinates")
end

local detailSamples = 0
ns.SampleTerrainDetail = function(region, key, u, v)
    assert(region == "textured" and key == tileKey and u >= 0 and u < 1 and v >= 0 and v < 1)
    detailSamples = detailSamples + 1
    return 890101, 890102, 0.35, 128, 64
end
assert(viewer:SetTerrain("textured", centerX, centerY, 20))
update()
assert(detailSamples == 0, "world view began loading close-up materials")
assert(viewer:SetTerrain("textured", centerX, centerY, 0.4))
update()
local surfaces = {}
for _, texture in ipairs(terrainTextures()) do
    local fileID = texture.file
    surfaces[fileID] = texture
    if fileID ~= 12345 then
        assert(texture.wrapHorizontal == "REPEAT" and texture.wrapVertical == "REPEAT"
            and texture.filter == "TRILINEAR", "native terrain detail needs repeated mipmapped UVs")
    end
end
assert(detailSamples > 0 and surfaces[12345] and surfaces[890101] and surfaces[890102],
    "close geometry should retain map art and both sampled materials")
for _, index in ipairs({ 1, 3, 5, 7 }) do
    assert(surfaces[890101].uv[index] == 128 * surfaces[12345].uv[index],
        "layer one's texture scale lost its world-ground alignment")
    assert(surfaces[890102].uv[index] == 64 * surfaces[12345].uv[index],
        "crossfade layer did not retain its own scale")
end
local primary, secondary, original = surfaces[890101], surfaces[890102], surfaces[12345]
assert(primary.blendMode == "DISABLE" and primary.color[4] == 1 and secondary.color[4] == 0.35,
    "primary terrain material should ignore the native specular channel and leave a meaningful second layer")
assert(original.color[4] >= 0.70 and original.color[4] < 0.98,
    "material mix must leave a visible contribution from the original map")

ns.bundledTerrainMaterials = { [890201] = true, [890202] = true }
ns.SampleTerrainDetail = function() return 890201, 890202, 0.35, 128, 128 end
viewer:Rotate(0.04, 0)
update()
local localTexture, nativeFallback
for _, texture in ipairs(terrainTextures()) do
    if texture.file == 890201 then localTexture = texture end
    if texture.file == 890202 then nativeFallback = texture end
end
assert(localTexture and localTexture.textureAsset == "Interface\\AddOns\\WorldTerrain\\Materials\\890201"
    and localTexture.filter == "TRILINEAR", "enabled local terrain material bound the wrong asset")
assert(nativeFallback and nativeFallback.textureAsset == 890202 and nativeFallback.filter == "TRILINEAR",
    "a missing local material must fall back to the native texture at its real UV scale")

ns.bundledTerrainMaterials = { [890301] = true, [890302] = true }
ns.bundledTerrainDetailGrain = true
ns.SampleTerrainDetail = function() return 890301, 890302, 0.35, 128, 128 end
viewer:Rotate(0.04, 0)
update()
local grainTexture, grainBase
for _, texture in ipairs(terrainTextures()) do
    if texture.file == 890301 then grainTexture = texture end
    if texture.file == 12345 then grainBase = texture end
    assert(texture.file ~= 890302, "a missing grain asset mistakenly used colored native diffuse")
end
assert(grainTexture and grainBase and grainTexture.blendMode == "BLEND"
    and grainTexture.color[4] < 0.75 and grainBase.color[4] == 1,
    "neutral grain should blend over fully visible map art without changing its colors or coordinates")
ns.bundledTerrainDetailGrain = nil

ns.SampleTerrainDetail = function() return 890103, 999, 0.4, 128, 128 end
viewer:Rotate(0.04, 0)
update()
local fallback
for _, texture in ipairs(terrainTextures()) do
    if texture.file == 890103 then fallback = texture end
    assert(texture.file or texture.color[4] == 0, "missing detail material overpainted map art")
end
assert(fallback and fallback.wrapHorizontal == "REPEAT" and fallback.wrapVertical == "REPEAT",
    "falling back to the default filter must preserve ground texture wrapping")

ns.SampleTerrainDetail = function() return 999, nil, 0, 128 end
viewer:Rotate(0.04, 0)
update()
for _, texture in ipairs(terrainTextures()) do
    assert(texture.file == 12345 and texture.color[4] == 1 and texture.uv[1] <= 1,
        "unavailable terrain detail changed the original map's visibility or UVs")
end

ns.samples = 17
ns.SampleTerrainDetail = nil
ns.terrain.ridge = {
    tiles = { [tileKey] = fixture(17, function(x, y)
        return math.floor(165 * math.exp(-((x - 8) ^ 2 + (y - 7) ^ 2) / 19))
    end) },
    textures = { [tileKey] = 34567 },
}
assert(viewer:SetTerrain("ridge", centerX, centerY, 1))
viewer:Rotate(0, math.rad(28))
update()
local shades = 0
for _, texture in ipairs(terrainTextures()) do
    assert(texture.file == 34567, "terrain lighting must preserve the original minimap asset")
    if texture.gradient then
        shades = shades + 1
        assert(texture.gradient[1] >= .70 and texture.gradient[2] <= 1, "hillshade crushed or clipped tones")
    end
    local vertices, uv = texture.vertices, texture.uv
    local pointX = { vertices[1][1], vertices[2][1], vertices[3][1]+1 }
    local pointY = { vertices[1][2]+1, vertices[2][2], vertices[3][2]+1 }
    for corner = 1, 3 do
        assert(math.abs(uv[2*corner-1] - (0.5+(pointX[corner]-440)/expectedScale)) < 1e-5
            and math.abs(uv[2*corner] - (0.5-(pointY[corner]-265)/expectedScale)) < 1e-5,
            "orienting the shade ramp must retain terrain texture registration")
    end
end
assert(shades > 20, "rounded terrain still uses only hard per-face lighting")
assert(viewer:SetTerrain("ridge", centerX, centerY, 60))
update()
for _, texture in ipairs(terrainTextures()) do
    assert(not texture.gradient, "world-scale draw should keep the original lightweight shading")
end

ns.terrain.sharedSlope = {
    tiles = {
        [tileKey] = fixture(17, function(x, y) return 10 * x + 2 * y end),
        [tileKey + 1] = fixture(17, function(x, y) return 10 * (x + 16) + 2 * y end),
    },
    textures = { [tileKey] = 34567, [tileKey + 1] = 34568 },
}
assert(viewer:SetTerrain("sharedSlope", 15/64, centerY, 0.65))
viewer:Rotate(0, math.rad(28))
update()
local leftTile, rightTile, lowest, highest = 0, 0, 1, 0
for _, texture in ipairs(terrainTextures()) do
    if texture.file == 34567 then leftTile = leftTile + 1 end
    if texture.file == 34568 then rightTile = rightTile + 1 end
    lowest, highest = math.min(lowest, texture.color[1]), math.max(highest, texture.color[1])
end
assert(leftTile > 0 and rightTile > 0 and highest - lowest < 1e-5,
    "lighting a continuous slope must not introduce a seam between terrain tiles")

assert(not viewer:SetTerrain("missing"))
update()
assert(#getFaces() == 0, "missing terrain should clear old faces")

local precision = {
    samples = 5,
    heightUnit = 0.125,
    terrain = {
        fractional = {
            tiles = { [tileKey] = fixture(5, function(col) return -15 + col * 2 end) },
            bounds = { [tileKey] = { -15 * 0.125, -7 * 0.125 } },
        },
    },
}
assert(loadfile("WorldTerrain/Viewer.lua"))("WorldTerrain", precision)
local precisionViewer = precision.CreateViewer(CreateFrame("Frame"))
assert(precisionViewer:SetTerrain("fractional", centerX, centerY, 1))
precisionViewer.scripts.OnUpdate(precisionViewer, 1 / 20)
local _, fractionalY = precisionViewer:ProjectMapPoint(14.75 / 64, centerY)
-- The sampled point is two eighths of a yard above the view center.
local fractionalExpected = 265 + 0.25 * math.cos(math.rad(62)) * expectedScale / (1600 / 3)
assert(fractionalY and math.abs(fractionalY - fractionalExpected) < 1e-5,
    "fractional heights must stay in the same physical coordinates as map points")

-- Switching views must keep the same place in the middle of the window.
do
    local slope = ns.CreateViewer(CreateFrame("Frame"))
    local function redraw() slope.scripts.OnUpdate(slope, 1 / 20) end
    local function pan(button, dx, dy)
        mouseX, mouseY, mouseButton = 440, 265, button
        slope.scripts.OnMouseDown(slope, button)
        mouseX, mouseY = 440 + dx, 265 + dy
        slope.scripts.OnUpdate(slope, 1 / 20)
        mouseButton = nil
        slope.scripts.OnMouseUp(slope, button)
        redraw()
    end
    assert(slope:SetTerrain("sharedSlope", 14.4 / 64, 21.5 / 64, 0.3))
    slope:Rotate(0, math.rad(-30))
    redraw()

    slope:SetViewMode("2d")
    redraw()
    pan("LeftButton", -900, 0)
    local x, y = slope:GetViewCenter()
    slope:SetViewMode("3d")
    redraw()
    local screenX, screenY = slope:ProjectMapPoint(x, y)
    assert(screenX and math.abs(screenX - 440) < 0.5 and math.abs(screenY - 265) < 0.5,
        "the place centered in 2D must stay centered in 3D")

    pan("RightButton", 700, 0)
    local pickedX, pickedY = slope:PickMapPoint(440, 265)
    assert(pickedX, "the tilted view must show terrain in its center")
    slope:SetViewMode("2d")
    redraw()
    x, y = slope:GetViewCenter()
    assert(math.abs(x - pickedX) < 1e-5 and math.abs(y - pickedY) < 1e-5,
        "the place centered in 3D must stay centered in 2D")
    slope:SetViewMode("3d")
    redraw()
    local backX, backY = slope:PickMapPoint(440, 265)
    assert(math.abs(backX - pickedX) < 1e-5 and math.abs(backY - pickedY) < 1e-5,
        "returning to 3D without moving must restore the same view")
end

-- Rendered city images follow the real camera and stay below pins.
do
    local savedCreate, layer = CreateFrame
    local savedClear = methods.ClearAllPoints
    function methods:ClearAllPoints() end
    function methods:AddMaskTexture(mask) self.cityMask = mask end
    local savedShown = methods.SetShown
    function methods:SetShown(shown) if shown then self:Show() else self:Hide() end end
    function methods:CreateMaskTexture()
        layer = { holder = self.parent }
        return setmetatable({}, { __index = function() return function() return true end end })
    end
    ns.cityViews = { { name = "fixture", region = "sharedSlope", x = 14.9, y = 21.5, height = -20,
        width = 780, tall = 450, radius = 325, pitch = 35, columns = 1, rows = 1, directions = 16 } }
    assert(loadfile("WorldTerrain/CityViews.lua"))("WorldTerrain", ns)
    local cityViewer = ns.CreateViewer(CreateFrame("Frame"))
    local function redraw() cityViewer.scripts.OnUpdate(cityViewer, 1 / 20) end
    assert(cityViewer:SetTerrain("sharedSlope", 15 / 64, 21.5 / 64, 1))
    cityViewer:Rotate(0.5, 0)
    redraw()
    local yaw, pitch = cityViewer:GetCameraOrientation()
    assert(math.abs(yaw - math.pi / 8) < 1e-6 and math.abs(pitch - math.rad(35)) < 1e-6,
        "a still camera near a city must use the nearest rendered direction")
    assert(layer and layer.holder.level > 12288 / 64 and layer.holder.level < cityViewer.overlayLevel - 10,
        "city images must be above every face and below the HUD")

    mouseX, mouseY, mouseButton = 440, 265, "LeftButton"
    cityViewer.scripts.OnMouseDown(cityViewer, "LeftButton")
    mouseX = 470
    cityViewer.scripts.OnUpdate(cityViewer, 1 / 20)
    local turning = cityViewer:GetCameraOrientation()
    assert(math.abs(turning) < 1e-6, "dragging must go to the nearest rendered direction")
    mouseButton = nil
    cityViewer.scripts.OnMouseUp(cityViewer, "LeftButton")
    redraw()
    local released = cityViewer:GetCameraOrientation()
    assert(math.abs(released) < 1e-6, "releasing must keep the rendered direction")
    cityViewer:SetViewMode("2d")
    redraw()
    assert(select(2, cityViewer:GetCameraOrientation()) == math.pi / 2, "city images must not affect the 2D view")
    ns.cityViews, ns.SnapCityView, ns.DrawCityView, ns.HideCityView, ns.ReleaseCityView = nil, nil, nil, nil, nil
    methods.CreateMaskTexture, methods.AddMaskTexture, methods.ClearAllPoints = nil, nil, savedClear
    methods.SetShown = savedShown
    CreateFrame = savedCreate
end

-- 2D / 3D autonomous camera mode, AlignNorth, PickMapPoint, and ProjectWorldPoint
assert(viewer:SetTerrain("sharedSlope", 15 / 64, centerY, 0.65))
viewer:Rotate(0.4, -0.25)
update()
local yaw3D, pitch3D = viewer:GetCameraOrientation()
assert(viewer:GetViewMode() == "3d" and math.abs(yaw3D - 0.4) < 1e-5)

local modeNotified
viewer.OnViewModeChanged = function(_, m) modeNotified = m end
assert(viewer:SetViewMode("2d") == "2d" and modeNotified == "2d")
update()
local yaw2D, pitch2D = viewer:GetCameraOrientation()
assert(yaw2D == 0 and math.abs(pitch2D - math.pi / 2) < 1e-5, "2D mode must lock top-down north camera")

-- Left-drag in 2D mode must pan instead of orbiting
local cxBefore, cyBefore = viewer:GetViewCenter()
mouseX, mouseY, mouseButton = 440, 265, "LeftButton"
viewer.scripts.OnMouseDown(viewer, "LeftButton")
mouseX, mouseY = 500, 310
viewer.scripts.OnUpdate(viewer, 1 / 20)
mouseButton = nil
viewer.scripts.OnMouseUp(viewer, "LeftButton")
update()
local yawAfter2D, pitchAfter2D = viewer:GetCameraOrientation()
local cxAfter, cyAfter = viewer:GetViewCenter()
assert(yawAfter2D == 0 and math.abs(pitchAfter2D - math.pi / 2) < 1e-5, "left-drag in 2D must not rotate camera")
assert(cxAfter ~= cxBefore or cyAfter ~= cyBefore, "left-drag in 2D must pan the map")

-- Returning to 3D restores the saved tilt/yaw and AlignNorth resets yaw only
assert(viewer:SetViewMode("3d") == "3d")
update()
local restoredYaw, restoredPitch = viewer:GetCameraOrientation()
assert(math.abs(restoredYaw - 0.4) < 1e-5 and math.abs(restoredPitch - pitch3D) < 1e-5,
    "switching back to 3D must restore saved orientation")
viewer:AlignNorth()
update()
local northYaw, northPitch = viewer:GetCameraOrientation()
assert(northYaw == 0 and math.abs(northPitch - pitch3D) < 1e-5, "AlignNorth must zero yaw while keeping pitch")

-- PickMapPoint maps center screen coordinates back to the camera center
local pickX, pickY = viewer:PickMapPoint(440, 265)
local curCX, curCY = viewer:GetViewCenter()
assert(pickX and math.abs(pickX - curCX) < 0.01 and math.abs(pickY - curCY) < 0.01,
    "PickMapPoint at screen center should match view center")

-- ProjectWorldPoint projects off-terrain water coordinates while ProjectMapPoint rejects them
assert(viewer:SetTerrain("sharedSlope", 14.1 / 64, centerY, 2))
update()
local offX, offY = viewer:ProjectWorldPoint(13.5 / 64, centerY, 0)
assert(offX and offY, "ProjectWorldPoint should project off-terrain sea points")
assert(not viewer:ProjectMapPoint(13.5 / 64, centerY, true), "ProjectMapPoint must still require terrain")

-- Updating player facing does not trigger a terrain redraw
viewer:SetMarker(14.5 / 64, centerY, 0.5)
local beforeFacingRedraws = redraws
viewer:SetMarker(14.5 / 64, centerY, 1.2)
assert(redraws == beforeFacingRedraws, "updating player facing must not trigger a terrain redraw")

-- High-detail mode toggle, redraw scheduling, and 3D vs 2D lighting balance
assert(viewer:IsHighDetail() == false, "raw viewer defaults to baseline detail")
local beforeHighRedraws = redraws
viewer:SetHighDetail(true)
assert(viewer:IsHighDetail() == true)
update()
assert(redraws > beforeHighRedraws, "enabling highDetail must schedule a terrain redraw")
-- Only a still, high-detail 3D view may use the larger scenery budget.
do
    local append, budget, dragging = ns.AppendScenery
    ns.AppendScenery = function(_, _, _, _, _, _, _, isDragging, limit)
        dragging, budget = isDragging, limit
        return 0
    end
    local down = IsMouseButtonDown
    viewer:SetHighDetail(false)
    update()
    assert(budget and budget <= 2400 and not dragging, "standard detail must keep its scenery budget")
    viewer:SetHighDetail(true)
    update()
    assert(budget > 4600 and budget <= 8500 and not dragging, "a still 3D view must have room for a city")
    IsMouseButtonDown = function() return true end
    viewer.scripts.OnMouseDown(viewer, "LeftButton")
    viewer:SetHighDetail(false)
    viewer:SetHighDetail(true)
    viewer.scripts.OnUpdate(viewer, 1)
    assert(dragging and budget <= 2600, "dragging must keep the light scenery budget")
    IsMouseButtonDown = function() return false end
    viewer.scripts.OnMouseUp(viewer, "LeftButton")
    IsMouseButtonDown = down
    update()
    assert(not dragging and budget > 4600, "releasing the map must restore the detailed city")
    ns.AppendScenery = append
end
viewer:SetViewMode("2d")
update()
viewer:SetViewMode("3d")
viewer:SetHighDetail(false)
assert(viewer:IsHighDetail() == false)
update()

-- Orthographic 2D mode integration: switching to 2D hides 3D faces, preserves ProjectMapPoint for pins, pans/zooms smoothly, and returns to 3D cleanly
function methods:ClearAllPoints() end
assert(loadfile("WorldTerrain/PaintedMap.lua"))("WorldTerrain", ns)
assert(viewer:SetTerrain("scenery", centerX, centerY, 2))
viewer:SetMapStyle("auto")
viewer:SetViewMode("2d")
update()
local p2x, p2y = viewer:ProjectMapPoint(centerX, centerY)
assert(p2x and p2y, "ProjectMapPoint must still project pins in orthographic 2D mode when 3D faces are hidden")
local bLeft, bTop, bRight, bBottom = viewer:GetVisibleTerrainBounds()
assert(bLeft and bRight > bLeft and bBottom > bTop, "GetVisibleTerrainBounds must remain valid in orthographic 2D mode")
viewer:Zoom(1.4)
update()
viewer:SetViewMode("3d")
update()
assert(viewer:ProjectMapPoint(centerX, centerY), "switching back from orthographic 2D to 3D must restore 3D projection")

print("Renderer checks passed")
