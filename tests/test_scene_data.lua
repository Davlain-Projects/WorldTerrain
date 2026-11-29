local root = assert(arg[1], "expected path to generated fixture")
local ns = {}
local manifest = assert(io.open(root .. "/Objects.xml"))
local source = manifest:read("*a")
manifest:close()
for file in source:gmatch('<Script file="([^"]+)"/>') do
    assert(loadfile(root .. "/" .. file))("WorldTerrain", ns)
end

assert(ns.objectBuildingsFirst)
assert(ns.objectMaxRadius > 4.5)
assert(ns.objectModels[14].kind == "wmo" and ns.objectModels[14].vertices == nil)
local model = assert(ns.GetObjectModel(14))
assert(model == ns.GetObjectModel(14), "expected lazy cache")
assert(#model.vertices == 12 and #model.faces == 6 and #model.uvs == 12)
assert(model.vertices[1] == -4 and model.vertices[9] == 9.375)
assert(model.faces[1] == 1 and model.faces[6] == 4)
local redMaterial, matteMaterial = model.materials:byte(1, 2)
assert(model.colors[redMaterial] == 0x0b1621 and model.textureIDs[redMaterial] == 4200000000)
assert(model.colors[matteMaterial] == 0x28323c and model.textureIDs[matteMaterial] == 0)
assert(model.uvs[1] == -0.125 and model.uvs[4] == 1.5)
assert(model.blendModes == nil, "legacy blobs keep their object-kind defaults")
assert(ns.GetObjectModel(888) == nil)

local translucent = assert(ns.GetObjectModel(77))
local modes = { "DISABLE", "ALPHAKEY", "BLEND" }
assert(translucent.materialCount == #modes, "identical RGB and file ID can use different blending")
for index, mode in ipairs(modes) do
    local material = translucent.materials:byte(index)
    assert(translucent.textureIDs[material] == 4200000000)
    assert(translucent.blendModes[material] == mode)
end
local tile = ns.objectTiles.Fixture[129]
assert(#tile == 36)
local function short(offset)
    local low, high = tile:byte(offset, offset + 1)
    return low + high * 256
end
local function signed(offset)
    local value = short(offset)
    return value >= 32768 and value - 65536 or value
end
assert(short(1) == 14 and short(19) == 77, "building must be first")
assert(short(5) == 40 and short(7) == 496)
assert(signed(9) == -22 and signed(11) == -9000 and signed(13) == -100 and signed(15) == -75)
assert(short(17) == 512)

assert(loadfile(root .. "/SceneObjects.lua"))("WorldTerrain", ns)
local tileYards = 1600 / 3
local originX, originY = 1 + 1.25 / tileYards, 2 + 15.5 / tileYards
local camera = { span = 0.5, halfWidth = 440, halfHeight = 265, scale = 3000 }
local drawnModes = {}
local function project(_, x, y, height)
    return 440 + (x - originX) * camera.scale, 265 - (y - originY) * camera.scale + height * 2, -y
end
local total = ns.AppendScenery({ candidates = {}, candidatePool = {}, points = {} },
    "Fixture", camera, 1, 2, 2, 3, false, 20, project,
    function(count, _, _, _, fileID, _, _, blendMode)
        if fileID == 4200000000 then
            drawnModes[blendMode] = (drawnModes[blendMode] or 0) + 1
        end
        return count + 1
    end)
assert(total == 5)
assert(drawnModes.DISABLE == 2 and drawnModes.ALPHAKEY == 1 and drawnModes.BLEND == 1)
print("Scene data, alpha mode dispatch and 18-byte placement checks passed")
