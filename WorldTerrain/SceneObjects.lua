local _, ns = ...

local WORLD_TILES = 64
local TILE_YARDS = 1600 / 3
local RECORD_SIZE = 18
local MAX_SCENERY_SPAN = 12
local PROP_SPAN = 3
local NEAR_MODEL_SPAN = 2
local NEAR_MODEL_OFFSET = 4294967296
local MAX_NEAR_OBJECTS = 4
local ORBIT_RECORD_LIMIT = 2048
local ORBIT_TILE_LIMIT = 128
-- Buildings that cover more ground for each face show more of a city.
-- Yards of radius, divided by the square root of the face count.
local BASE_VALUE = 4
local MIN_VALUE = 0.5
local MAX_VALUE = 3
-- Keep some trees and props even when a city could use every face.
local PROP_SHARE = 0.1
local DEFAULT_COLOR = 0x9A8C73
-- Trees with giant, flat crowns. From above they look like solid blocks and
-- cover towns and most of some zones, such as Moonglade and Teldrassil.
local GIANT_CROWNS = {
    [201902] = true, [201915] = true, [201936] = true, [201938] = true,
    [202050] = true, [202057] = true, [202058] = true, [202271] = true,
    [202858] = true, [7549686] = true,
}
local TO_RADIANS = math.pi / 18000
local min, max, floor, abs = math.min, math.max, math.floor, math.abs
local cos, sin, sqrt = math.cos, math.sin, math.sqrt
local byte, sub = string.byte, string.sub

-- Graphics options. "high" is the tuned default; the other presets scale the
-- ranked object list here and the scenery face budget in Viewer.lua, which
-- still clamps every draw to its own face caps.
local AMOUNT_FACTORS = { low = 0.4, medium = 0.7, high = 1, ultra = 1.5 }
local MIN_CANDIDATES = 8

function ns.SceneryAmountFactor(amount)
    return AMOUNT_FACTORS[amount] or 1
end

-- Optional cut stumps for vegetation: a short six-sided bark prism with a
-- lighter cut top. One unit is the stump radius, in yards once placed.
local STUMP_SIDES = 6
local STUMP_SINK, STUMP_TOP = 0.35, 1.1
local STUMP_RADIUS_SHARE = 0.12
local STUMP_MIN_RADIUS, STUMP_MAX_RADIUS = 0.35, 2.5
local STUMP_BARK, STUMP_CUT = 0x5B4330, 0xB89668
-- No rotation: a stump stays upright whatever the tree's tilt was.
local STUMP_RECORD = string.rep("\0", 18)

local function buildStump()
    local vertices, faces, materials = {}, {}, {}
    for side = 0, STUMP_SIDES - 1 do
        local angle = (side + 0.5) * 2 * math.pi / STUMP_SIDES
        local x, y = cos(angle), sin(angle)
        vertices[#vertices + 1], vertices[#vertices + 2], vertices[#vertices + 3] = x, y, -STUMP_SINK
        vertices[#vertices + 1], vertices[#vertices + 2], vertices[#vertices + 3] = x, y, STUMP_TOP
    end
    local function face(a, b, c, material)
        faces[#faces + 1], faces[#faces + 2], faces[#faces + 3] = a, b, c
        materials[#materials + 1] = string.char(material)
    end
    for side = 0, STUMP_SIDES - 1 do
        local nextSide = (side + 1) % STUMP_SIDES
        local bottom, top = side * 2 + 1, side * 2 + 2
        local nextBottom, nextTop = nextSide * 2 + 1, nextSide * 2 + 2
        face(bottom, nextBottom, nextTop, 1)
        face(bottom, nextTop, top, 1)
    end
    for side = 1, STUMP_SIDES - 2 do
        face(2, side * 2 + 2, side * 2 + 4, 2)
    end
    return {
        kind = "m2", radius = 1, vertexCount = #vertices / 3, faceCount = #faces / 3, materialCount = 2,
        vertices = vertices, faces = faces, materials = table.concat(materials),
        colors = { STUMP_BARK, STUMP_CUT }, blendModes = { "DISABLE", "DISABLE" },
    }
end
local STUMP_MODEL = buildStump()
ns.STUMP_FACES = STUMP_MODEL.faceCount

-- Generated data from tools/pack_objects.py tags vegetation by model name.
-- Older data has no tags, so fall back to models whose packed faces are
-- mostly cutout foliage (SceneData.lua). Results are cached per model.
local vegetationCache, vegetationModels = {}, nil
local function isVegetation(id)
    local models = ns.objectModels
    if vegetationModels ~= models or vegetationCache.tagged ~= ns.objectVegetationTagged then
        vegetationCache, vegetationModels = { tagged = ns.objectVegetationTagged }, models
    end
    local cached = vegetationCache[id]
    if cached ~= nil then return cached end
    local info = models and models[id]
    local result = false
    if info and info.kind == "m2" then
        if ns.objectVegetationTagged then
            result = info.vegetation == true
        elseif ns.HasCutoutFoliage then
            result = ns.HasCutoutFoliage(id) == true
        end
    end
    vegetationCache[id] = result
    return result
end

local function signed16(value)
    return value < 32768 and value or value - 65536
end

local function uint16(bytes, offset)
    local low, high = byte(bytes, offset, offset + 1)
    return low + 256 * high
end

local function keepCandidate(scene, limit, score, id, bytes, offset, x, y, height, scale)
    local candidates = scene.candidates
    local index = #candidates + 1
    local candidate
    if index > limit then
        index = limit
        candidate = candidates[index]
        if score <= candidate.score then
            return
        end
    else
        candidate = scene.candidatePool[index]
        if not candidate then
            candidate = {}
            scene.candidatePool[index] = candidate
        end
    end
    while index > 1 and candidates[index - 1].score < score do
        candidates[index] = candidates[index - 1]
        index = index - 1
    end
    candidate.score, candidate.id, candidate.bytes, candidate.offset = score, id, bytes, offset
    candidate.x, candidate.y, candidate.height, candidate.scale = x, y, height, scale
    candidate.nearID, candidate.nearFaces = nil, nil
    candidates[index] = candidate
end

local function getOrbitCache(scene, camera, tiles, highDetail, minimumPitch)
    local cache = scene.orbitPlacements
    if not cache or cache.tiles ~= tiles or cache.models ~= ns.objectModels or cache.highDetail ~= highDetail
        or cache.buildingsFirst ~= ns.objectBuildingsFirst or cache.minimumPitch ~= minimumPitch
        or cache.x ~= camera.x or cache.y ~= camera.y or cache.height ~= camera.height
        or cache.halfWidth ~= camera.halfWidth or cache.halfHeight ~= camera.halfHeight
        or cache.scale ~= camera.scale then
        cache = {
            tiles = tiles, models = ns.objectModels, highDetail = highDetail, buildingsFirst = ns.objectBuildingsFirst,
            x = camera.x, y = camera.y, height = camera.height, scale = camera.scale,
            halfWidth = camera.halfWidth, halfHeight = camera.halfHeight, minimumPitch = minimumPitch,
            sinPitch = sin(minimumPitch), cosPitch = cos(minimumPitch), lists = {}, tilesCached = 0, count = 0,
        }
        scene.orbitPlacements = cache
    end
    return cache
end

local function insideOrbit(cache, x, y, height, radius)
    -- Yaw preserves horizontal distance. Include the placement's radius and
    -- bound the forward reach at the lowest possible pitch in either direction.
    local dx, dy = x - cache.x, y - cache.y
    local right = (cache.halfWidth + radius) / cache.scale
    local forward = ((cache.halfHeight + radius) / cache.scale
        + abs(height - cache.height) / TILE_YARDS * cache.cosPitch) / cache.sinPitch
    return dx * dx + dy * dy <= right * right + forward * forward + 1e-8
end

local function scanPlacements(scene, camera, left, top, right, bottom, tiles, limit, project, highDetail, minimumPitch, byValue)
    -- Value priority (default) favors buildings that show more per face.
    -- Distance priority keeps the earlier distance-first ranking.
    local buildingWeight = (highDetail and byValue) and 4 or 2
    local minimumValue = byValue and MIN_VALUE or 1
    local propSpan = highDetail and 5.5 or PROP_SPAN
    local drawProps = camera.span <= propSpan
    local minBuildingRadius = highDetail and 4 or 6
    local minPropRadius = highDetail and 6 or 9
    local overhang = min(3, 1 + floor((ns.objectMaxRadius or 0) / TILE_YARDS))
    local size = camera.scale / TILE_YARDS
    local relevanceLimit = min(camera.halfWidth, camera.halfHeight) * 0.24
    local models = ns.objectModels
    local cache = minimumPitch and getOrbitCache(scene, camera, tiles, highDetail, minimumPitch)
    for row = max(0, top - overhang), min(WORLD_TILES - 1, bottom - 1 + overhang) do
        for column = max(0, left - overhang), min(WORLD_TILES - 1, right - 1 + overhang) do
            local tile = row * WORLD_TILES + column
            local bytes = tiles[tile]
            if bytes then
                local drawTileProps = drawProps and row >= top - 1 and row <= bottom
                    and column >= left - 1 and column <= right
                local key, source, collected
                if cache then
                    key = tile * 2 + (drawTileProps and 1 or 0)
                    local list = cache.lists[key]
                    if list and list.source == bytes then
                        bytes = list.bytes or bytes
                    elseif list or cache.tilesCached < ORBIT_TILE_LIMIT then
                        if not list then
                            cache.tilesCached = cache.tilesCached + 1
                        elseif list.bytes then
                            cache.count = cache.count - #list.bytes / RECORD_SIZE
                        end
                        collected, source = {}, bytes
                    end
                end
                for offset = 1, #bytes - RECORD_SIZE + 1, RECORD_SIZE do
                    local id0, id1, id2, id3 = byte(bytes, offset, offset + 3)
                    local id = id0 + 256 * (id1 + 256 * (id2 + 256 * id3))
                    local model = models[id]
                    local isBuilding = model and model.kind == "wmo"
                    if model and not isBuilding and not drawTileProps and ns.objectBuildingsFirst then
                        break
                    end
                    if model and (isBuilding or drawTileProps) and not GIANT_CROWNS[id] then
                        local scaleLow, scaleHigh = byte(bytes, offset + 16, offset + 17)
                        local scale = (scaleLow + 256 * scaleHigh) / 1024
                        local radius = model.radius * scale * size
                        if radius >= (isBuilding and minBuildingRadius or minPropRadius) then
                            local xLow, xHigh, yLow, yHigh, heightLow, heightHigh =
                                byte(bytes, offset + 4, offset + 9)
                            local x = column + (xLow + 256 * xHigh) / (32 * TILE_YARDS)
                            local y = row + (yLow + 256 * yHigh) / (32 * TILE_YARDS)
                            local height = signed16(heightLow + 256 * heightHigh) / 8
                            if collected and insideOrbit(cache, x, y, height, radius) then
                                if cache.count + #collected == ORBIT_RECORD_LIMIT then
                                    collected = false
                                else
                                    collected[#collected + 1] = sub(bytes, offset, offset + RECORD_SIZE - 1)
                                end
                            end
                            local screenX, screenY = project(camera, x, y, height)
                            local dx, dy = screenX - camera.halfWidth, screenY - camera.halfHeight
                            if abs(dx) <= camera.halfWidth + radius and abs(dy) <= camera.halfHeight + radius then
                                local distance = (dx / camera.halfWidth) ^ 2 + (dy / camera.halfHeight) ^ 2
                                -- Keep buildings near the camera target ahead
                                -- of distant meshes with oversized bounds.
                                local score = min(radius, relevanceLimit) * (isBuilding and buildingWeight or 1)
                                    / (1 + 5 * distance)
                                if highDetail and isBuilding and (model.faceCount or 0) > 0 then
                                    local value = model.radius * scale / (BASE_VALUE * sqrt(model.faceCount))
                                    score = score * max(minimumValue, min(MAX_VALUE, value))
                                end
                                keepCandidate(scene, limit, score, id, bytes, offset, x, y, height, scale)
                            end
                        end
                    end
                end
                if collected ~= nil then
                    if collected then cache.count = cache.count + #collected end
                    -- Overflow falls back to reading the full tile for this orbit.
                    cache.lists[key] = { source = source, bytes = collected and table.concat(collected) }
                end
            end
        end
    end
end

-- Visit materials from the placements already ranked by the opening draw.
-- Some can become visible as the camera turns even if they had no drawn
-- faces from the opening angle. Reuse its scan and avoid geometry decoding.
function ns.VisitNearbySceneryMaterials(scene, regionKey, camera, highDetail, visit)
    if scene.regionKey ~= regionKey or not ns.VisitObjectMaterials then return end

    local seen = {}
    local seenOpaque, seenTranslucent = {}, {}
    local function uniqueMaterial(fileID, opaque)
        local materials = opaque and seenOpaque or seenTranslucent
        if materials[fileID] then return end
        materials[fileID] = true
        return visit(fileID, opaque)
    end
    local nearSpan = highDetail and 4 or NEAR_MODEL_SPAN
    local stumps = scene.vegetationStumps
    for _, placement in ipairs(scene.candidates) do
        local id = placement.id
        if not seen[id] and not (stumps and isVegetation(id)) then
            local opaque = ns.objectModels[id].kind == "wmo"
            if ns.VisitObjectMaterials(id, opaque, uniqueMaterial) == false then return end
            if camera.span <= nearSpan
                and ns.VisitObjectMaterials(id + NEAR_MODEL_OFFSET, opaque, uniqueMaterial) == false then return end
            seen[id] = true
        end
    end
end

local function planNearModels(candidates, camera, budget, highDetail, propReserve, stumps)
    local models = ns.objectModels
    local pixelScale = camera.scale / TILE_YARDS
    local wmoMin = highDetail and 28 or 48
    local propMin = highDetail and 20 or 32
    local maxNear = highDetail and 24 or MAX_NEAR_OBJECTS
    local reserveShare = highDetail and 0.60 or 0.4
    local hasUpgrade
    for _, candidate in ipairs(candidates) do
        local base = models[candidate.id]
        local near = models[candidate.id + NEAR_MODEL_OFFSET]
        local minimumRadius = base.kind == "wmo" and wmoMin or propMin
        if near and near.faceCount and base.faceCount and near.kind == base.kind
            and near.faceCount > base.faceCount and not (stumps and isVegetation(candidate.id))
            and base.radius * candidate.scale * pixelScale >= minimumRadius then
            hasUpgrade = true
            break
        end
    end
    if not hasUpgrade then return end

    -- Reserve every baseline object before spending triangles on detail.
    -- High detail reserves the buildings that fit, then shares what is left
    -- with props. Otherwise leave the baseline draw order in charge.
    local available, props = budget - propReserve, 0
    for _, candidate in ipairs(candidates) do
        local faces = models[candidate.id].faceCount
        if stumps and isVegetation(candidate.id) then
            faces = STUMP_MODEL.faceCount
        elseif not faces then
            local model = ns.GetObjectModel(candidate.id)
            faces = model and #model.faces / 3 or 0
        end
        candidate.reserved = true
        if not highDetail then
            available = available - faces
            if available <= 0 then return end
        elseif models[candidate.id].kind ~= "wmo" then
            props = props + faces
        elseif faces <= available then
            available = available - faces
        else
            candidate.reserved = false
        end
    end
    local spare = available + propReserve
    -- Upgrading one prop must not push another out of the view.
    local propRoom = highDetail and spare - props or math.huge
    if highDetail then
        available = max(min(spare - props, floor(budget * reserveShare)), floor(available * reserveShare))
    else
        available = min(available, floor(budget * reserveShare))
    end
    if available <= 0 then return end
    local upgrades = 0
    for _, candidate in ipairs(candidates) do
        local base = models[candidate.id]
        local nearID = candidate.id + NEAR_MODEL_OFFSET
        local near = models[nearID]
        local minimumRadius = base.kind == "wmo" and wmoMin or propMin
        if near and near.faceCount and base.faceCount and near.kind == base.kind
            and candidate.reserved and not (stumps and isVegetation(candidate.id))
            and base.radius * candidate.scale * pixelScale >= minimumRadius then
            local extra = near.faceCount - base.faceCount
            if extra > 0 and extra <= available and (base.kind == "wmo" or extra <= propRoom) then
                propRoom = propRoom - extra
                candidate.nearID, candidate.nearFaces = nearID, near.faceCount
                upgrades, available = upgrades + 1, available - extra
                if upgrades >= maxNear or available == 0 then return end
            end
        end
    end
end

-- Keep the relative order, but let every building go ahead of the props.
-- Return the faces that the props would use.
local function putBuildingsFirst(scene, stumps)
    local candidates, models = scene.candidates, ns.objectModels
    local props = scene.props or {}
    scene.props = props
    local buildings, count, faces = 0, 0, 0
    for index = 1, #candidates do
        local candidate = candidates[index]
        if models[candidate.id].kind == "wmo" then
            buildings = buildings + 1
            candidates[buildings] = candidate
        else
            count = count + 1
            props[count] = candidate
            faces = faces + (stumps and isVegetation(candidate.id) and STUMP_MODEL.faceCount
                or models[candidate.id].faceCount or 0)
        end
    end
    for index = 1, count do
        candidates[buildings + index] = props[index]
        props[index] = nil
    end
    return faces
end

local function projectVertices(points, candidate, model, camera, project, collectBounds, heightOffset)
    local bytes, offset = candidate.bytes, candidate.offset
    local rx = signed16(uint16(bytes, offset + 10)) * TO_RADIANS
    local ry = signed16(uint16(bytes, offset + 12)) * TO_RADIANS
    local rz = signed16(uint16(bytes, offset + 14)) * TO_RADIANS
    local cx, sx = cos(rx), sin(rx)
    local cy, sy = cos(ry), sin(ry)
    local cz, sz = cos(rz), sin(rz)
    local unitScale = candidate.scale / TILE_YARDS
    local baseHeight = candidate.height + (heightOffset or 0)
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge

    for index = 1, #model.vertices, 3 do
        local pointIndex = (index + 2) / 3
        local point = points[pointIndex]
        if not point then
            point = {}
            points[pointIndex] = point
        end
        local x, y, z = model.vertices[index], model.vertices[index + 1], model.vertices[index + 2]
        -- The client applies Rz(rotY) Ry(rotX) Rx(rotZ) in model space.
        -- The first two axes then swap to east and south in the map grid.
        local firstY, firstZ = cz * y - sz * z, sz * y + cz * z
        local secondX, secondZ = cx * x + sx * firstZ, -sx * x + cx * firstZ
        point.worldX = candidate.x + (sy * secondX + cy * firstY) * unitScale
        point.worldY = candidate.y + (cy * secondX - sy * firstY) * unitScale
        point.height = baseHeight + secondZ * candidate.scale
        point.x, point.y, point.forward = project(camera, point.worldX, point.worldY, point.height)
        if collectBounds then
            left, right = min(left, point.worldX), max(right, point.worldX)
            top, bottom = min(top, point.worldY), max(bottom, point.worldY)
        end
    end
    return left, top, right, bottom
end

local function faceLight(a, b, c)
    local x1, y1, z1 = (b.worldX - a.worldX) * TILE_YARDS, (b.worldY - a.worldY) * TILE_YARDS, b.height - a.height
    local x2, y2, z2 = (c.worldX - a.worldX) * TILE_YARDS, (c.worldY - a.worldY) * TILE_YARDS, c.height - a.height
    local nx, ny, nz = y1 * z2 - z1 * y2, z1 * x2 - x1 * z2, x1 * y2 - y1 * x2
    local length = sqrt(nx * nx + ny * ny + nz * nz)
    if length == 0 then
        return 0
    end
    -- The east/south/up basis is left-handed. A front-facing cross product
    -- points into the scene, so reverse it when evaluating the light.
    return (0.48 * nx + 0.43 * ny - 0.76 * nz) / length
end

local function placeModel(points, candidate, model, camera, project, putFace, remaining, count, putFootprint, heightOffset)
    local left, top, right, bottom = projectVertices(points, candidate, model, camera, project, putFootprint, heightOffset)
    local previous = count
    local width, height = camera.halfWidth * 2, camera.halfHeight * 2
    local textureIDs, uvs = model.textureIDs, model.uvs
    local colors, materials, blendModes = model.colors, model.materials, model.blendModes
    -- Legacy prototypes lack per-material modes. WMO alpha often stores
    -- lighting data, while older props rely on blending for leaves.
    local defaultBlend = ns.objectModels[candidate.id].kind == "wmo" and "DISABLE" or "BLEND"
    for index = 1, #model.faces, 3 do
        local a, b, c = points[model.faces[index]], points[model.faces[index + 1]], points[model.faces[index + 2]]
        local ax, ay, bx, by, cx, cy = a.x, a.y, b.x, b.y, c.x, c.y
        local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        -- Cheap conservative rejection before resolving UVs or calculating
        -- lighting. A triangle crossing an edge still reaches the renderer.
        if (area > 0.01 or area < -0.01)
            and (ax >= 0 or bx >= 0 or cx >= 0) and (ax <= width or bx <= width or cx <= width)
            and (ay >= 0 or by >= 0 or cy >= 0) and (ay <= height or by <= height or cy <= height) then
            local faceIndex = (index + 2) / 3
            local material = materials and byte(materials, faceIndex) or 1
            local fileID = textureIDs and textureIDs[material]
            if uvs and fileID and fileID > 0 then
                local coordinate = (faceIndex - 1) * 6 + 1
                a.u, a.v, b.u, b.v, c.u, c.v = unpack(uvs, coordinate, coordinate + 5)
                if not c.v then
                    fileID = nil
                end
            else
                fileID = nil
            end
            -- Use either winding for prototypes with open roof, bridge or
            -- foliage surfaces. Keep each texture coordinate with its vertex.
            if area < 0 then
                b, c = c, b
            end
            local blendMode = blendModes and blendModes[material] or defaultBlend
            count = putFace(count, a, b, c, fileID,
                colors and colors[material] or DEFAULT_COLOR, faceLight(a, b, c), blendMode)
        end
        if count >= remaining then
            break
        end
    end
    if count > previous and putFootprint then
        putFootprint(left, top, right, bottom)
    end
    return count
end

local stumpPlacement = { bytes = STUMP_RECORD, offset = 1 }

function ns.AppendScenery(scene, regionKey, camera, left, top, right, bottom, dragging, budget, project, putFace, putFootprint, highDetail, minimumPitch, adjustHeight, options)
    scene.regionKey = nil
    local byValue = not (options and options.priority == "distance")
    local stumps = options and options.stumps == true or false
    scene.vegetationStumps = stumps
    local tiles = regionKey and ns.objectTiles and ns.objectTiles[regionKey]
    local maxScenerySpan = highDetail and 18 or MAX_SCENERY_SPAN
    if not tiles or not ns.objectModels or not ns.GetObjectModel or camera.span > maxScenerySpan
        or left >= right or top >= bottom or budget < 1 then
        return 0
    end
    for index = #scene.candidates, 1, -1 do
        scene.candidates[index] = nil
    end
    local candidateLimit = dragging and (highDetail and 64 or 24) or (highDetail and 96 or 44)
    local amount = ns.SceneryAmountFactor(options and options.amount)
    if amount ~= 1 then
        candidateLimit = max(MIN_CANDIDATES, floor(candidateLimit * amount + 0.5))
    end
    -- The viewer supplies its pitch bound only during a close rotation.
    if dragging or camera.span > NEAR_MODEL_SPAN or (minimumPitch and camera.pitch < minimumPitch) then
        minimumPitch = nil
    end
    scanPlacements(scene, camera, left, top, right, bottom, tiles, candidateLimit, project, highDetail, minimumPitch, byValue)
    scene.regionKey = regionKey
    -- High detail with value priority keeps buildings ahead of props both
    -- still and while dragging; distance priority only does so when still.
    -- Only a still view reserves a share of faces for props.
    local propReserve = 0
    if highDetail and (byValue or not dragging) then
        local propFaces = putBuildingsFirst(scene, stumps)
        if not dragging then
            propReserve = min(propFaces, floor(budget * PROP_SHARE))
        end
    end
    local nearSpan = highDetail and 4.0 or NEAR_MODEL_SPAN
    if not dragging and camera.span <= nearSpan then
        planNearModels(scene.candidates, camera, budget, highDetail, propReserve, stumps)
    end
    local count = 0
    for _, candidate in ipairs(scene.candidates) do
        if stumps and isVegetation(candidate.id) then
            if STUMP_MODEL.faceCount <= budget - count then
                local baseInfo = ns.objectModels[candidate.id]
                local stump = stumpPlacement
                stump.id, stump.x, stump.y, stump.height = candidate.id, candidate.x, candidate.y, candidate.height
                stump.scale = min(STUMP_MAX_RADIUS,
                    max(STUMP_MIN_RADIUS, baseInfo.radius * candidate.scale * STUMP_RADIUS_SHARE))
                local heightOffset = adjustHeight and adjustHeight(candidate.x, candidate.y, candidate.height) or 0
                count = placeModel(scene.points, stump, STUMP_MODEL, camera, project, putFace, budget, count, nil, heightOffset)
            end
        else
            local model = candidate.nearID and ns.GetObjectModel(candidate.nearID)
            if not model or #model.faces ~= candidate.nearFaces * 3 then
                model = ns.GetObjectModel(candidate.id)
            end
            local baseInfo = ns.objectModels[candidate.id]
            local limit = baseInfo.kind == "wmo" and budget - propReserve or budget
            -- Preserve complete silhouettes when nearing the shared draw limit.
            if model and #model.faces / 3 <= limit - count then
                local footprint = baseInfo.kind == "wmo"
                    and (baseInfo.radius * candidate.scale <= 90) and putFootprint
                local heightOffset = adjustHeight and adjustHeight(candidate.x, candidate.y, candidate.height) or 0
                count = placeModel(scene.points, candidate, model, camera, project, putFace, budget, count, footprint, heightOffset)
            end
        end
    end
    return count
end
