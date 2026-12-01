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
    local inspected = {}
    packed.VisitObjectMaterials(offset + 14, true, function(fileID, opaque)
        assert(not opaque, "packed cutout blending must take precedence over the building default")
        inspected[#inspected + 1] = fileID
    end)
    assert(inspected[1] == near.textureIDs[1] and #inspected == 1)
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
do
    fixture(40, 2)
    fixture(41, 2)
    fixture(42, 2)
    fixture(43, 2)
    fixture(offset + 40, 3)
    ns.objectModels[42].radius = 0.25
    ns.objectTiles.Fixture[0] = placement(40, 120) .. placement(42, 120)
    ns.objectTiles.Fixture[1] = placement(41, 0)
    ns.objectTiles.Fixture[6] = placement(43, 120)
    local view = {
        span = 0.65, scale = 1000, halfWidth = 440, halfHeight = 265,
    }
    local nearby = { candidates = {}, candidatePool = {}, points = {} }
    local function projectOpening(_, x, y, height)
        local screenY = x >= 1 and 570 or view.halfHeight - y * view.scale + 130 + height
        return view.halfWidth + (x - 0.62) * view.scale, screenY, -y
    end
    local drawn = {}
    ns.AppendScenery(nearby, "Fixture", view, 0, 0, 2, 1, false, 20, projectOpening,
        function(count, _, _, _, _, id)
            drawn[id] = true
            return count + 1
        end, nil, true)
    assert(reads[41] and not drawn[41], "the nearby offscreen placement must be ranked but not drawn")
    reads = {}
    local inspected = {}
    ns.VisitObjectMaterials = function(id, opaque, visit)
        assert(opaque, "the legacy building default must use opaque materials")
        if models[id] then return visit(id, opaque) end
    end
    local function collect(id, opaque)
        assert(opaque)
        inspected[id] = true
    end
    ns.VisitNearbySceneryMaterials(nearby, "Fixture", view, true, collect)
    assert(inspected[40] and inspected[offset + 40] and inspected[41],
        "opening should prepare both model qualities and ranked scenery outside the first view")
    assert(not inspected[42] and not inspected[43] and not reads[40] and not reads[41],
        "opening should skip tiny and distant placements without decoding geometry")
    local calls = 0
    ns.VisitNearbySceneryMaterials(nearby, "Fixture", view, true, function()
        calls = calls + 1
        return false
    end)
    assert(calls == 1, "scenery preparation must honor a full texture queue")
    ns.VisitNearbySceneryMaterials(nearby, "Other", view, true, function()
        error("a region change must not queue stale scenery textures")
    end)
    ns.AppendScenery(nearby, "Fixture", view, 0, 0, 2, 1, false, 0, projectOpening,
        function(count) return count + 1 end, nil, true)
    ns.VisitNearbySceneryMaterials(nearby, "Fixture", view, true, function()
        error("a disabled scenery draw must not queue stale textures")
    end)
    ns.objectTiles.Fixture = {}
end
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
    local saved1, saved2 = township[1], township[2]
    local normalTree = 202056
    for _, crown in ipairs({ 202050, 202057, 202058 }) do
        township[1] = placement(crown, 120)
        township[2] = placement(normalTree, 132)
        fixture(crown, 8, 60, "m2")
        fixture(normalTree, 2, 30, "m2")
        drawn, total = draw(2, 0.5, false, 8)
        assert(not drawn[crown] and not reads[crown], "giant flat crown " .. crown .. " must stay hidden")
        assert(drawn[normalTree] == 2 and total == 2, "normal trees must use the faces that a giant crown would take")
    end
    township[1], township[2] = saved1, saved2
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

-- High detail keeps buildings ahead of props both still and while dragging,
-- letting leftover faces go to props without reserving a still-only prop share
-- during a tight drag.
for id = 1, 3 do
    fixture(id, 100, nil, "m2")
    fixture(id + 3, 300, 10)
    ns.objectModels[offset + id], ns.objectModels[offset + id + 3] = nil, nil
end
drawn, total = draw(6, 0.5, false, 500, true)
assert(total == 500 and (drawn[4] or drawn[5] or drawn[6]) == 300, "a still view must draw a building first")
drawn, total = draw(6, 0.5, true, 500, true)
assert(total == 500 and (drawn[4] or drawn[5] or drawn[6]) == 300,
    "high-detail dragging must prioritize buildings over props")
drawn, total = draw(6, 0.5, true, 300, true)
assert(total == 300 and (drawn[4] or drawn[5] or drawn[6]) == 300 and not drawn[1],
    "high-detail dragging must not reserve faces for props when a building fits")
drawn, total = draw(6, 0.5, true, 500, false)
assert(total == 300 and drawn[1] == 100 and drawn[2] == 100 and drawn[3] == 100,
    "standard-detail dragging must keep props in their ranked order")

-- High-detail dragging retains buildings even when crowded past the old 42-object cap.
do
    local crowd = {}
    fixture(701, 20, 45, "m2")
    fixture(702, 40, 10, "wmo")
    for index = 1, 45 do
        crowd[index] = placement(701, 120)
    end
    crowd[46] = placement(702, 240)
    ns.objectTiles.Fixture[0] = table.concat(crowd)
    camera.span = 0.5
    local crowdDrawn = {}
    local crowdTotal = ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, true, 60, project,
        function(sum, _, _, _, _, key)
            crowdDrawn[key] = (crowdDrawn[key] or 0) + 1
            return sum + 1
        end, nil, true)
    assert(crowdDrawn[702] == 40 and crowdDrawn[701] == 20 and crowdTotal == 60,
        "high-detail dragging must keep a distant building past 42 crowded props")
end

-- A cheap large building can go ahead of a nearer expensive one, only in high detail.
fixture(1, 600)
fixture(2, 30)
ns.objectModels[offset + 1], ns.objectModels[offset + 2] = nil, nil
drawn = draw(2, 0.5, false, 610, true)
assert(drawn[2] == 30 and not drawn[1], "faces should go to the building that shows more for its cost")
drawn = draw(2, 0.5, false, 610)
assert(drawn[1] == 600 and not drawn[2], "standard detail must keep its original priority")
-- A large harbor dock (value ~1) must outrank a closer small high-face tower (value < 0.5)
-- in high detail without penalizing standard detail.
do
    local saved1, saved2 = township[1], township[2]
    township[1] = placement(1, 120)
    township[2] = placement(2, 180)
    fixture(1, 360, 20)
    fixture(2, 400, 100)
    drawn = draw(2, 0.5, true, 420, true)
    assert(drawn[2] == 400 and not drawn[1],
        "high detail must favor a large dock over a closer small expensive tower")
    drawn = draw(2, 0.5, true, 420, false)
    assert(drawn[1] == 360 and not drawn[2],
        "standard detail must keep its distance-first priority")
    township[1], township[2] = saved1, saved2
end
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

-- An oversized placement can pass the center/radius test while all its
-- triangles sit outside the viewport. It must avoid material/lighting work.
do
    local id = 123
    fixture(id, 4, 30)
    ns.objectTiles.Fixture[0] = placement(id, 120)
    local function drawAtRightEdge(offset)
        return ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, false, 12,
            function(view, x, y, z)
                local sx, sy, depth = project(view, x, y, z)
                return sx + view.halfWidth + offset, sy, depth
            end,
            function(count)
                return count + 1
            end)
    end
    assert(drawAtRightEdge(30) == 0 and reads[id], "offscreen triangles must not reach the draw callback")
    assert(drawAtRightEdge(-10) == 4, "triangles crossing the viewport edge must be retained")
end

-- A close view can reuse the packed records that may enter its field of
-- view at any heading. The current heading must still choose what to draw.
do
    local pivot, entering, distant = 120, 173, 420
    local yardsPerTile = 1600 / 3
    local minPitch = math.rad(18)
    local orbit = {
        x = pivot / yardsPerTile, y = pivot / yardsPerTile, height = 0,
        yaw = math.pi / 2, pitch = math.rad(62), span = 0.2,
        scale = 4400, halfWidth = 440, halfHeight = 80,
    }
    local orbitScene = { candidates = {}, candidatePool = {}, points = {} }
    fixture(201, 2, 8)
    fixture(202, 2, 8)
    fixture(203, 2, 8)
    ns.objectTiles.Fixture[0] = placement(201, pivot) .. placement(202, entering) .. placement(203, distant)

    local projectedDistant
    local function projectOrbit(view, x, y, height)
        if x == distant / yardsPerTile and y == pivot / yardsPerTile and height == 0 then
            projectedDistant = projectedDistant + 1
        end
        local dx, dy = x - view.x, y - view.y
        local right = dx * math.cos(view.yaw) + dy * math.sin(view.yaw)
        local forward = dx * math.sin(view.yaw) - dy * math.cos(view.yaw)
        local up = forward * math.sin(view.pitch) + (height - view.height) / yardsPerTile * math.cos(view.pitch)
        return view.halfWidth + right * view.scale, view.halfHeight + up * view.scale, forward
    end

    local function drawOrbit()
        projectedDistant = 0
        local visible = {}
        ns.AppendScenery(orbitScene, "Fixture", orbit, 0, 0, 1, 1, false, 12, projectOrbit,
            function(count, _, _, _, _, id)
                visible[id] = true
                return count + 1
            end, nil, false, minPitch)
        return visible
    end

    local visible = drawOrbit()
    assert(visible[201] and not visible[202] and not visible[203])
    orbit.yaw = 0
    visible = drawOrbit()
    assert(visible[201] and visible[202] and not visible[203], "turning must consider newly visible objects")
    assert(projectedDistant == 0, "turning nearby should not reproject objects outside every heading")
    orbit.x, orbit.pitch = distant / yardsPerTile, minPitch
    visible = drawOrbit()
    assert(visible[203] and not visible[201], "changing the orbit center must discard stale bounds")
    ns.objectTiles.Fixture[0] = placement(201, distant)
    visible = drawOrbit()
    assert(visible[201] and not visible[203], "replacement placement data must invalidate the tile list")

    orbit.x, orbit.yaw, orbit.pitch = pivot / yardsPerTile, math.pi / 2, math.rad(62)
    ns.objectTiles.Fixture[0] = placement(202, 149)
    assert(not drawOrbit()[202])
    orbit.pitch = minPitch
    assert(drawOrbit()[202], "the orbit list must cover the reach at the lowest pitch")

    orbit.yaw, orbit.pitch = 0, math.rad(62)
    ns.objectTiles.Fixture[0] = string.rep(placement(202, pivot + 5), 2050) .. placement(201, pivot)
    assert(drawOrbit()[201])
    assert(drawOrbit()[201], "an oversized list must fall back to the full packed tile")
end

-- Optional ground-height offset snaps grounded models to coarse terrain without
-- changing lighting or breaking calls that omit the callback.
do
    ns.objectTiles.Fixture[0] = township[1]
    camera.span = 0.5
    local baseHeight, baseY, baseLight
    ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, false, 12, project,
        function(sum, a, _, _, _, _, light)
            if not baseHeight then
                baseHeight, baseY, baseLight = a.height, a.y, light
            end
            return sum + 1
        end)
    local shiftedHeight, shiftedY, shiftedLight
    local calledX, calledY, calledH
    ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, false, 12, project,
        function(sum, a, _, _, _, _, light)
            if not shiftedHeight then
                shiftedHeight, shiftedY, shiftedLight = a.height, a.y, light
            end
            return sum + 1
        end, nil, false, nil,
        function(x, y, h)
            calledX, calledY, calledH = x, y, h
            return -12
        end)
    assert(calledX and calledY and calledH == 0, "adjustHeight must receive candidate world coords and height")
    assert(math.abs((shiftedHeight - baseHeight) - (-12)) < 1e-6,
        "adjustHeight must shift projected vertex height by the returned delta")
    assert(math.abs((shiftedY - baseY) - (-12)) < 1e-6,
        "adjustHeight must shift projected screen coordinates by the same delta")
    assert(math.abs(shiftedLight - baseLight) < 1e-6,
        "vertical height snapping must not alter face lighting")
end
-- Graphics option: object amount presets scale the candidate list. The default
-- ("high", or no options at all) keeps the tuned 96/64/44/24 limits.
do
    fixture(901, 1, 45, "m2")
    local crowd = {}
    for index = 1, 200 do crowd[index] = placement(901, 120) end
    ns.objectTiles.Fixture[0] = table.concat(crowd)
    camera.span = 0.5
    local function countDrawn(dragging, highDetail, options)
        return ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, dragging, 1000, project,
            function(sum) return sum + 1 end, nil, highDetail, nil, nil, options)
    end
    assert(countDrawn(false, true) == 96 and countDrawn(true, true) == 64, "default high-detail limits must not change")
    assert(countDrawn(false, false) == 44 and countDrawn(true, false) == 24, "default standard limits must not change")
    assert(countDrawn(false, true, { amount = "high" }) == 96 and countDrawn(true, true, { amount = "high" }) == 64,
        "the 'high' preset must reproduce the default behavior")
    assert(countDrawn(false, true, { amount = "low" }) < countDrawn(false, true, { amount = "medium" }),
        "the low preset must keep fewer objects than medium")
    assert(countDrawn(false, true, { amount = "medium" }) < 96, "medium must keep fewer objects than the default")
    assert(countDrawn(false, true, { amount = "ultra" }) > 96 and countDrawn(true, false, { amount = "ultra" }) > 24,
        "ultra must keep more objects than the default")
    assert(countDrawn(false, true, { amount = "bogus" }) == 96, "an unknown preset must fall back to the default")
    assert(ns.SceneryAmountFactor("high") == 1 and ns.SceneryAmountFactor(nil) == 1
        and ns.SceneryAmountFactor("low") < ns.SceneryAmountFactor("medium")
        and ns.SceneryAmountFactor("medium") < 1 and ns.SceneryAmountFactor("ultra") > 1,
        "the viewer scales its face budget by the same preset factors")
    ns.objectTiles.Fixture[0] = nil
end

-- Graphics option: building priority. "value" (default) is the high-detail
-- ranking; "distance" restores the earlier distance-first ranking.
do
    local saved1, saved2 = township[1], township[2]
    township[1] = placement(1, 120)
    township[2] = placement(2, 180)
    fixture(1, 360, 20)
    fixture(2, 400, 100)
    ns.objectModels[offset + 1], ns.objectModels[offset + 2] = nil, nil
    local function drawWith(options)
        reads = {}
        ns.objectTiles.Fixture[0] = township[1] .. township[2]
        camera.span = 0.5
        local seen = {}
        ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, true, 420, project,
            function(sum, _, _, _, _, key)
                seen[key] = (seen[key] or 0) + 1
                return sum + 1
            end, nil, true, nil, nil, options)
        return seen
    end
    local byValue = drawWith({ priority = "value" })
    assert(byValue[2] == 400 and not byValue[1], "value priority favors the large dock")
    local byDistance = drawWith({ priority = "distance" })
    assert(byDistance[1] == 360 and not byDistance[2], "distance priority keeps the closer building first")

    -- While dragging, distance priority does not move buildings ahead of props.
    for id = 1, 3 do
        fixture(id, 100, nil, "m2")
        fixture(id + 3, 300, 10)
        ns.objectModels[offset + id], ns.objectModels[offset + id + 3] = nil, nil
    end
    local function dragWith(options)
        ns.objectTiles.Fixture[0] = table.concat(township, "", 1, 6)
        camera.span = 0.5
        local seen = {}
        local sum = ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, true, 500, project,
            function(total, _, _, _, _, key)
                seen[key] = (seen[key] or 0) + 1
                return total + 1
            end, nil, true, nil, nil, options)
        return seen, sum
    end
    township[1], township[2] = saved1, saved2
    local seen, sum = dragWith({ priority = "distance" })
    assert(sum == 300 and seen[1] == 100 and seen[2] == 100 and seen[3] == 100,
        "distance priority keeps props in their ranked order while dragging")
    seen, sum = dragWith(nil)
    assert(sum == 500 and (seen[4] or seen[5] or seen[6]) == 300, "the default still drags buildings first")
    for id = 1, 6 do
        fixture(id, 2)
        fixture(offset + id, 3)
    end
end

-- Graphics option: vegetation stumps. Each tree or bush becomes a short
-- low-poly trunk at the same place, without decoding the original model.
do
    local tree, rock, house, crown = 801, 802, 803, 202050
    fixture(tree, 60, 12, "m2")
    fixture(offset + tree, 90, 12, "m2")
    fixture(rock, 6, 12, "m2")
    fixture(house, 8, 30, "wmo")
    fixture(crown, 8, 60, "m2")
    ns.objectModels[tree].vegetation = true
    ns.objectModels[crown].vegetation = true
    ns.objectVegetationTagged = true
    ns.objectTiles.Fixture[0] = placement(tree, 120) .. placement(rock, 132) .. placement(house, 144)
        .. placement(crown, 150)
    camera.span = 0.5
    local function drawStumps(options, adjust)
        reads = {}
        local byColor, heights, sum = {}, {}, 0
        sum = ns.AppendScenery(scene, "Fixture", camera, 0, 0, 1, 1, false, 400, project,
            function(total, a, b, c, _, color)
                byColor[color] = (byColor[color] or 0) + 1
                if color ~= rock and color ~= house and color ~= tree and color ~= offset + tree then
                    for _, point in ipairs({ a, b, c }) do heights[#heights + 1] = point.height end
                end
                return total + 1
            end, nil, true, nil, adjust, options)
        return byColor, heights, sum
    end
    local plain = drawStumps(nil)
    assert((plain[tree] or plain[offset + tree]) and plain[rock] == 6 and plain[house] == 8,
        "stumps are off by default")
    local cut, heights, sum = drawStumps({ stumps = true }, function() return -5 end)
    assert(not cut[tree] and not cut[offset + tree] and not reads[tree] and not reads[offset + tree],
        "a stumped tree must not decode or draw its original model")
    assert(cut[rock] == 6 and cut[house] == 8, "rocks and buildings must keep their own models")
    assert(not cut[crown] and not reads[crown], "giant crowns stay hidden")
    local stumpFaces = sum - 14
    assert(stumpFaces == ns.STUMP_FACES and stumpFaces > 0 and stumpFaces <= 20 and stumpFaces < 60,
        "a stump uses far fewer faces than the tree, got " .. stumpFaces)
    local colors = 0
    for color in pairs(cut) do
        if color ~= rock and color ~= house then colors = colors + 1 end
    end
    assert(colors == 2, "a stump has bark sides and a lighter cut top")
    local low, high = math.huge, -math.huge
    for _, h in ipairs(heights) do low, high = math.min(low, h), math.max(high, h) end
    assert(low < -5 and low > -5 - 2 and high > -5 and high < -5 + 4,
        "the stump must sit on the snapped ground with a short trunk, got " .. low .. ".." .. high)

    -- Materials of stumped vegetation are not queued for loading.
    local queued = {}
    local savedVisit = ns.VisitObjectMaterials
    ns.VisitObjectMaterials = function(id, _, visit) queued[id] = true; return visit(id, true) end
    ns.VisitNearbySceneryMaterials(scene, "Fixture", camera, true, function() end)
    assert(not queued[tree] and not queued[offset + tree] and queued[rock] and queued[house],
        "stumped vegetation must not preload its textures")

    -- Untagged (older) data falls back to the packed cutout-foliage heuristic.
    ns.objectVegetationTagged = nil
    ns.objectModels[tree].vegetation = nil
    ns.HasCutoutFoliage = function(id) return id == tree end
    cut = drawStumps({ stumps = true })
    assert(not cut[tree] and not reads[tree] and cut[rock] == 6, "untagged data uses the foliage heuristic")
    ns.HasCutoutFoliage = nil
    ns.VisitObjectMaterials = savedVisit
    ns.objectTiles.Fixture[0] = nil
end

-- Untagged packs: a prop counts as foliage when at least 30% of its
-- faces use cutout (alpha-keyed) materials. Only packed blend modes can tell.
do
    local data = {}
    assert(loadfile("WorldTerrain/SceneData.lua"))("WorldTerrain", data)
    local function pack(id, kind, faceMaterials, blends)
        local faces = #faceMaterials
        data.objectModels[id] = { kind = kind, radius = 4, vertexCount = 3, faceCount = faces, materialCount = 2,
            vertexStep = 1 / 32, uvStep = 1 / 4096 }
        data.objectModelBytes[id] = string.rep("\0", 18) .. string.rep("\0", 6 * faces) .. string.rep("\0", 6)
            .. faceMaterials .. string.rep("\0", 8) .. string.rep("\0", 12 * faces) .. (blends or "")
    end
    pack(1, "m2", "\1\2\2\2", "\0\1")
    pack(2, "m2", "\1\1\1\2", "\0\1")
    pack(3, "m2", "\1\2\2\2", "\0\0")
    pack(4, "m2", "\1\2\2\2")
    pack(5, "wmo", "\1\2\2\2", "\0\1")
    assert(data.HasCutoutFoliage(1) == true, "a prop that is mostly cutout leaves is foliage")
    assert(data.HasCutoutFoliage(2) == false, "a few cutout faces do not make a prop foliage")
    assert(data.HasCutoutFoliage(3) == false, "opaque props are not foliage")
    assert(data.HasCutoutFoliage(4) == false, "legacy packs without blend modes are never guessed")
    assert(data.HasCutoutFoliage(5) == false, "buildings are never foliage")
    assert(data.HasCutoutFoliage(6) == false, "unknown models are not foliage")
    assert(data.GetObjectModel(1).faceCount == 4, "the fixture must stay a valid packed model")
end

print("Scene near-detail budget and baseline fallback checks passed")
