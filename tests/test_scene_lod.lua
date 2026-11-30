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

local function fixture(id, faces, radius, kind)
    ns.objectModels[id] = { faceCount = faces, kind = kind or "wmo", radius = radius or 30 }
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

-- Giant flat crowns would cover whole zones. They must not be drawn or use
-- the faces of other objects, which still appear after them.
do
    local crown = 202050
    local saved = township[1]
    township[1] = placement(crown, 120)
    fixture(crown, 8, 60, "m2")
    fixture(2, 2, 30, "m2")
    drawn, total = draw(2, 0.5, false, 8)
    assert(not drawn[crown] and not reads[crown], "a giant flat crown must stay hidden")
    assert(drawn[2] == 2 and total == 2, "other props must use the faces that it would take")
    township[1] = saved
    fixture(2, 2)
end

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

-- High detail: buildings go first, and spare faces are shared with props.
for id = 1, 3 do
    fixture(id, 10, nil, "m2")
    fixture(offset + id, 12, nil, "m2")
end
-- These buildings are small enough to score below the props in standard detail.
for id = 4, 6 do
    fixture(id, 10, 10)
    fixture(offset + id, 14, 10)
end
drawn, total = draw(6, 0.5, false, 34, true)
assert(total == 30 and drawn[4] == 10 and drawn[5] == 10 and drawn[6] == 10 and not drawn[1],
    "props must not take the faces that buildings need")
drawn, total = draw(6, 0.5, false, 55, true)
assert(drawn[offset + 4] == 14 and drawn[offset + 5] == 14 and drawn[offset + 6] == 14 and not reads[offset + 1],
    "buildings may use their share of the spare faces")
drawn, total = draw(6, 0.5, false, 56, true)
assert(drawn[offset + 4] == 14 and drawn[1] == 10 and not reads[offset + 1],
    "building detail must leave room for props, and props must not be upgraded in a full view")
drawn, total = draw(6, 0.5, false, 90, true)
assert(total == 78 and drawn[offset + 1] == 12 and drawn[offset + 6] == 14, "a roomy view upgrades props as well")
drawn, total = draw(6, 0.5, false, 25)
assert(total == 20 and drawn[1] == 10 and drawn[2] == 10 and not drawn[4], "standard detail keeps its original order")

-- Buildings that could use every face still leave a share for props.
for id = 4, 6 do
    fixture(id, 33, 10)
    ns.objectModels[offset + id] = nil
end
do
    drawn, total = draw(6, 0.5, false, 100, true)
    local buildings = (drawn[4] and 1 or 0) + (drawn[5] and 1 or 0) + (drawn[6] and 1 or 0)
    assert(buildings == 2 and total <= 100, "a crowded city must leave faces for props")
    for id = 1, 3 do
        assert(drawn[id] or drawn[offset + id], "upgrading a prop must not push another out")
    end
end

-- Without a cost bonus, buildings go first only in a still view.
for id = 1, 3 do
    fixture(id, 100, nil, "m2")
    fixture(id + 3, 300, 10)
    ns.objectModels[offset + id], ns.objectModels[offset + id + 3] = nil, nil
end
drawn, total = draw(6, 0.5, false, 500, true)
assert(total == 500 and (drawn[4] or drawn[5] or drawn[6]) == 300, "a still view must draw a building first")
drawn, total = draw(6, 0.5, true, 500, true)
assert(total == 300 and drawn[1] == 100 and drawn[2] == 100 and drawn[3] == 100,
    "dragging must keep props in their ranked order")

-- A cheap large building can go ahead of a nearer expensive one, only in high detail.
fixture(1, 600)
fixture(2, 30)
ns.objectModels[offset + 1], ns.objectModels[offset + 2] = nil, nil
drawn = draw(2, 0.5, false, 610, true)
assert(drawn[2] == 30 and not drawn[1], "faces should go to the building that shows more for its cost")
drawn = draw(2, 0.5, false, 610)
assert(drawn[1] == 600 and not drawn[2], "standard detail must keep its original priority")
-- For the same number of faces, the larger building shows more of the city.
fixture(1, 300)
fixture(2, 300, 300)
drawn = draw(2, 0.5, false, 310, true)
assert(drawn[2] == 300 and not drawn[1], "priority must consider the size gained for each face")
for id = 1, 6 do
    fixture(id, 2)
    fixture(offset + id, 3)
end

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
