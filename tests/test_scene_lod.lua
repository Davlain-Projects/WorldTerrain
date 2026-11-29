local offset = 4294967296
if arg[1] then
    local root = arg[1]
    local manifest = assert(io.open(root .. "/Objects.xml"))
    local code = manifest:read("*a")
    manifest:close()
    local packed = {}
    for name in code:gmatch('<Script file="([^"]+)"/>') do
        assert(loadfile(root .. "/" .. name))("WorldTerrain", packed)
    end
    assert(packed.GetObjectModel(14).faceCount == 2)
    local near = assert(packed.GetObjectModel(offset + 14))
    assert(near.faceCount == 5 and near.blendModes[1] == "ALPHAKEY")
    assert(packed.GetObjectModel(offset + 77) == nil)
end

local function ushort(n)
    return string.char(n % 256, math.floor(n / 256) % 256)
end

local function placement(id, east)
    return ushort(id % 65536) .. ushort(math.floor(id / 65536))
        .. ushort(east * 32) .. ushort(120 * 32) .. string.rep("\0", 8) .. ushort(1024)
end

local ns = { objectTiles = { Fixture = {} }, objectModels = {}, objectBuildingsFirst = true }
local models, reads = {}, {}
ns.GetObjectModel = function(id)
    reads[id] = (reads[id] or 0) + 1
    return models[id]
end

local function fixture(id, faces, radius)
    ns.objectModels[id] = { faceCount = faces, kind = "wmo", radius = radius or 30 }
    local model = {
        vertices = { 0,0,0, 10,0,0, 0,10,0 }, faces = {}, materials = string.rep("\1", faces),
        colors = { id }, blendModes = { "DISABLE" }, textureIDs = { 0 },
    }
    for _ = 1, faces do
        model.faces[#model.faces + 1] = 1
        model.faces[#model.faces + 1] = 2
        model.faces[#model.faces + 1] = 3
    end
    models[id] = model
end

assert(loadfile(arg[2] or "WorldTerrain/SceneObjects.lua"))("WorldTerrain", ns)
local scene = { candidates = {}, candidatePool = {}, points = {} }
local township = {}
for id = 1, 6 do
    township[id] = placement(id, 120 + (id - 1) * 12)
    fixture(id, 2)
    fixture(offset + id, 3)
end
local camera = { span = 0.5, halfWidth = 440, halfHeight = 265, scale = 1650 }
local function project(view, x, y, height)
    return view.halfWidth + (x - 120 / (1600 / 3)) * view.scale,
        view.halfHeight - (y - 120 / (1600 / 3)) * view.scale + height, -y
end
local function draw(count, span, dragging, budget, highDetail)
    reads = {}
    ns.objectTiles.Fixture[0] = table.concat(township, "", 1, count)
    camera.span = span
    local drawn = {}
    local returned = ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, dragging, budget, project,
        function(total, _, _, _, _, key)
            drawn[key] = (drawn[key] or 0) + 1
            return total + 1
        end, nil, highDetail)
    assert(returned <= budget)
    return drawn, returned
end

local drawn, total = draw(6, 0.5, false, 40)
assert(total == 16, "six baseline objects plus at most four one-face upgrades")
for id = 1, 4 do assert(drawn[offset + id] == 3 and not drawn[id]) end
assert(drawn[5] == 2 and drawn[6] == 2)

drawn, total = draw(6, 2.5, false, 40)
assert(total == 12 and drawn[1] == 2 and not reads[offset + 1], "far uses baseline")
drawn, total = draw(6, 0.5, true, 40)
assert(total == 12 and drawn[1] == 2 and not reads[offset + 1], "dragging uses baseline")
drawn, total = draw(6, 0.5, false, 13)
assert(total == 13 and drawn[offset + 1] == 3 and drawn[6] == 2)
drawn, total = draw(6, 0.5, false, 12)
assert(total == 12 and drawn[1] == 2 and drawn[6] == 2 and not reads[offset + 1])
drawn, total = draw(6, 0.5, false, 11)
assert(total == 10 and drawn[1] == 2 and drawn[5] == 2 and not reads[offset + 1])

-- High-detail mode upgrades more nearby buildings and keeps scenery visible farther out
drawn, total = draw(6, 0.5, false, 40, true)
assert(total == 18, "high-detail upgrades all six nearby buildings (up to 10)")
for id = 1, 6 do assert(drawn[offset + id] == 3 and not drawn[id]) end
drawn, total = draw(6, 3.0, false, 40, true)
assert(total == 18, "high-detail retains near LOD out to span 3.5")
drawn, total = draw(6, 15.0, false, 40, false)
assert(total == 0, "baseline hides scenery beyond span 12")
drawn, total = draw(6, 15.0, false, 40, true)
assert(total == 12, "high-detail keeps buildings visible out to span 18")

fixture(offset + 1, 10)
drawn, total = draw(1, 0.5, false, 12)
assert(total == 2 and drawn[1] == 2 and not reads[offset + 1], "detail cannot spend more than its reserve")
fixture(1, 2, 10)
fixture(offset + 1, 3)
drawn, total = draw(1, 0.5, false, 12)
assert(total == 2 and not reads[offset + 1], "small projected object uses baseline")
fixture(1, 2)
models[offset + 1] = nil
drawn, total = draw(1, 0.5, false, 12)
assert(total == 2 and reads[offset + 1] and drawn[1] == 2, "missing near payload falls back to its base")
ns.objectModels[offset + 1] = nil
drawn, total = draw(1, 0.5, false, 12)
assert(total == 2 and not reads[offset + 1], "legacy single-LOD dataset")
print("Scene near-detail budget and baseline fallback checks passed")
