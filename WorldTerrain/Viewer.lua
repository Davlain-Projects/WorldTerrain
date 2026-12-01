local _, ns = ...

local WORLD_TILES = 64
local TILE_YARDS = 1600 / 3
local HEIGHT_UNIT = ns.heightUnit or 1
local MIN_SPAN = 0.075
local MAX_SPAN = WORLD_TILES * 2
local DEFAULT_PITCH = math.rad(62)
local MIN_PITCH = math.rad(18)
local MAX_PITCH = math.pi / 2
local MAX_FACES = 2 * WORLD_TILES * WORLD_TILES
local DETAIL_TARGET = 3000
local DRAG_TARGET = 1152
local HIGH_DETAIL_TARGET = 3600
local HIGH_DRAG_TARGET = 1600
local MAX_SCENERY_FACES = 2400
local DRAG_SCENERY_FACES = 1850
local HIGH_SCENERY_FACES = 4600
-- Use budgets that fit a movable 3D view even when the camera is still.
local VIEW_SCENERY_FACES = 1550
local VIEW_MAX_FACES = 1600
local HIGH_VIEW_SCENERY_FACES = 8500
local HIGH_VIEW_MAX_FACES = 12288
local HIGH_DRAG_SCENERY_FACES = 2600
local MAX_GROUND_OVERLAYS = 1000
local HIGH_GROUND_OVERLAYS = 1400
local FOOTPRINT_PADDING = 0.015
local FOOTPRINT_FEATHER = 0.036
local FOOTPRINT_RADIUS = FOOTPRINT_PADDING + FOOTPRINT_FEATHER
-- Maximum vertical offset from exact terrain for snapping scenery onto a coarse mesh.
-- Keeps grounded buildings seated on hills without pulling down genuinely aerial structures.
local GROUND_SNAP_LIMIT = 30
local WATER_CELLS = 64
local GROUND_START_PIXELS_PER_YARD = 0.55
local GROUND_FULL_PIXELS_PER_YARD = 1.12
local HIGH_GROUND_START_PIXELS_PER_YARD = 0.38
local MAX_DETAIL_OVERLAYS = 2600
local DRAG_DETAIL_OVERLAYS = 0
local HIGH_DETAIL_OVERLAYS = 2400
local HIGH_DRAG_DETAIL_OVERLAYS = 0
local DETAIL_START_PIXELS_PER_YARD = 1.45
local DETAIL_FULL_PIXELS_PER_YARD = 4.55
local DETAIL_MAX_OPACITY = 0.65
local HIGH_DETAIL_START_PIXELS_PER_YARD = 0.90
local HIGH_DETAIL_FULL_PIXELS_PER_YARD = 3.20
local HIGH_DETAIL_MAX_OPACITY = 0.78
local DETAIL_TEXTURE_PATH = "Interface\\AddOns\\WorldTerrain\\Materials\\"
local SCENERY_TEXTURE_PATH = "Interface\\AddOns\\WorldTerrain\\SceneryMaterials\\"
local MEDIA_PATH = "Interface\\AddOns\\WorldTerrain\\Media\\"
local RELIEF_CACHE_SIZE = 24576
local RELIEF_START_PIXELS_PER_TILE = 64
local RELIEF_FULL_PIXELS_PER_TILE = 128
local DRAG_INTERVAL = 1 / 30
local PICK_BIN_SIZE = 64
local RELEASE_DELAY = 15
local RETAINED_ASSET_LIMIT = 128
local RETAINED_TILE_LIMIT = 128
local INITIAL_TILE_LIMIT = 48
local PRELOAD_TILE_BATCH = 12
local PRELOAD_MATERIAL_BATCH = 4
local PRELOAD_TILT_MARGIN = math.rad(12)
local PRELOAD_DETAIL_LIMIT = 24
local PRELOAD_SCENERY_LIMIT = 24
local DRAW_LAYERS = { "BACKGROUND", "BORDER", "ARTWORK", "OVERLAY" }
local FACES_PER_LAYER = 16
local FACES_PER_FRAME = #DRAW_LAYERS * FACES_PER_LAYER
-- The native minimap textures have an opaque black matte beyond the coast.
local BACKGROUND_RED, BACKGROUND_GREEN, BACKGROUND_BLUE = 0, 0, 0

local abs, cos, sin = math.abs, math.cos, math.sin
local ceil, floor, sqrt = math.ceil, math.floor, math.sqrt
local min, max = math.min, math.max

local function clamp(value, low, high)
    if value < high then high = value end
    return high > low and high or low
end

local function finite(value)
    return type(value) == "number" and value == value and abs(value) < math.huge
end

local function readHeight(bytes, sample)
    local low, high = string.byte(bytes, 2 * sample + 1, 2 * sample + 2)
    return (low + (high < 128 and high or high - 256) * 256) * HEIGHT_UNIT
end

local function getTileBounds(bytes, samples, bounds)
    if type(bounds) == "table" and finite(bounds[1]) and finite(bounds[2]) and bounds[1] <= bounds[2] then
        return bounds[1], bounds[2]
    end
    local lowest, highest = math.huge, -math.huge
    for index = 0, samples * samples - 1 do
        local height = readHeight(bytes, index)
        lowest, highest = min(lowest, height), max(highest, height)
    end
    return lowest, highest
end

local function getViewBounds(bounds, terrain)
    if type(bounds) == "table" and finite(bounds[1]) and finite(bounds[2])
        and finite(bounds[3]) and finite(bounds[4])
        and bounds[1] >= terrain.left and bounds[2] >= terrain.top
        and bounds[3] <= terrain.right and bounds[4] <= terrain.bottom
        and bounds[1] < bounds[3] and bounds[2] < bounds[4] then
        return bounds
    end
    return { terrain.left, terrain.top, terrain.right, terrain.bottom }
end

local function getOverviewHeight(terrain)
    local low, high = math.huge, -math.huge
    local bounds = terrain.viewBounds
    for _, tile in ipairs(terrain.orderedTiles) do
        if tile.x >= bounds[1] and tile.x < bounds[3] and tile.y >= bounds[2] and tile.y < bounds[4] then
            -- The default camera faces north. Fit the elevation and
            -- north-south extents together in the projected vertical axis.
            low = min(low, -(tile.y + 1) * sin(DEFAULT_PITCH) + tile.low / TILE_YARDS * cos(DEFAULT_PITCH))
            high = max(high, -tile.y * sin(DEFAULT_PITCH) + tile.high / TILE_YARDS * cos(DEFAULT_PITCH))
        end
    end
    if low == math.huge then
        return 0, (bounds[4] - bounds[2]) * sin(DEFAULT_PITCH)
    end
    local y = (bounds[2] + bounds[4]) / 2
    local centerHeight = ((low + high) / 2 + y * sin(DEFAULT_PITCH)) * TILE_YARDS / cos(DEFAULT_PITCH)
    return centerHeight, high - low
end

local function prepareTerrain(entry, samples)
    if type(entry) ~= "table" or type(entry.tiles) ~= "table" or not finite(samples)
        or samples % 1 ~= 0 or samples < 2 or samples > 257 then
        return
    end
    local intervals = samples - 1
    local factor = intervals
    while factor % 2 == 0 do
        factor = factor / 2
    end
    if factor ~= 1 then
        return
    end

    local reliefNear = max(1, floor(intervals * 3 / 64))
    local reliefFar = max(reliefNear, floor(intervals * 9 / 64))
    local terrain = {
        intervals = intervals,
        samples = samples,
        orderedTiles = {},
        tiles = {},
        left = WORLD_TILES,
        top = WORLD_TILES,
        right = 0,
        bottom = 0,
        lowest = math.huge,
        highest = -math.huge,
        hasCleanGround = false,
        reliefNear = reliefNear,
        reliefFar = reliefFar,
        reliefHorizonScale = intervals / (sqrt(2) * reliefFar * TILE_YARDS),
    }
    local bounds = type(entry.bounds) == "table" and entry.bounds or {}
    local textures = type(entry.textures) == "table" and entry.textures or {}
    local groundTextures = type(entry.groundTextures) == "table" and entry.groundTextures or {}
    local water = type(entry.water) == "table" and entry.water or {}
    for tileKey, bytes in pairs(entry.tiles) do
        if finite(tileKey) and tileKey % 1 == 0 and tileKey >= 0 and tileKey < WORLD_TILES ^ 2
            and type(bytes) == "string" and #bytes == samples * samples * 2 then
            local x, y = tileKey % WORLD_TILES, floor(tileKey / WORLD_TILES)
            local low, high = getTileBounds(bytes, samples, bounds[tileKey])
            local fileID = textures[tileKey]
            if not finite(fileID) or fileID <= 0 or fileID % 1 ~= 0 then
                fileID = nil
            end
            local groundID = groundTextures[tileKey]
            if not finite(groundID) or groundID <= 0 or groundID % 1 ~= 0 or groundID == fileID then
                groundID = nil
            end
            local tile = { key = tileKey, x = x, y = y, bytes = bytes, low = low, high = high,
                order = #terrain.orderedTiles + 1, fileID = fileID, groundID = groundID }
            local mask = water[tileKey]
            if type(mask) == "string" and #mask == WATER_CELLS * WATER_CELLS / 8 then
                tile.water = mask
            end
            terrain.hasCleanGround = terrain.hasCleanGround or groundID ~= nil
            terrain.tiles[tileKey] = tile
            terrain.orderedTiles[#terrain.orderedTiles + 1] = tile
            terrain.left, terrain.top = min(terrain.left, x), min(terrain.top, y)
            terrain.right, terrain.bottom = max(terrain.right, x + 1), max(terrain.bottom, y + 1)
            terrain.lowest, terrain.highest = min(terrain.lowest, low), max(terrain.highest, high)
        end
    end
    if #terrain.orderedTiles > 0 then
        terrain.viewBounds = getViewBounds(entry.viewBounds, terrain)
        terrain.overviewHeight, terrain.overviewExtentY = getOverviewHeight(terrain)
        return terrain
    end
end

local function getHeightAt(terrain, x, y, step)
    if x < 0 or x > WORLD_TILES or y < 0 or y > WORLD_TILES then
        return
    end
    local tileX, tileY = min(floor(x), WORLD_TILES - 1), min(floor(y), WORLD_TILES - 1)
    local tile = terrain.tiles[tileY * WORLD_TILES + tileX]
    -- At a shared edge the tile on either side can supply the height.
    if not tile and x == tileX and tileX > 0 then
        tile = terrain.tiles[tileY * WORLD_TILES + tileX - 1]
    end
    if not tile and y == tileY and tileY > 0 then
        tile = terrain.tiles[(tileY - 1) * WORLD_TILES + tileX]
        if not tile and x == tileX and tileX > 0 then
            tile = terrain.tiles[(tileY - 1) * WORLD_TILES + tileX - 1]
        end
    end
    if not tile then
        return
    end

    step = step or 1
    local samples, intervals = terrain.samples, terrain.intervals / step
    local gridX, gridY = (x - tile.x) * intervals, (y - tile.y) * intervals
    local column, row = min(floor(gridX), intervals - 1), min(floor(gridY), intervals - 1)
    local dx, dy = gridX - column, gridY - row
    local offset = (row * samples + column) * step
    local southOffset = offset + samples * step
    local a, b = readHeight(tile.bytes, offset), readHeight(tile.bytes, offset + step)
    local c, d = readHeight(tile.bytes, southOffset), readHeight(tile.bytes, southOffset + step)
    -- Sample the same diagonal as the mesh.
    if dx + dy <= 1 then
        return a + (b - a) * dx + (c - a) * dy
    end
    return d + (c - d) * (1 - dx) + (b - d) * (1 - dy)
end

local function project(camera, x, y, height)
    local dx, dy = x - camera.x, y - camera.y
    local right = dx * camera.cosYaw + dy * camera.sinYaw
    local forward = dx * camera.sinYaw - dy * camera.cosYaw
    local up = forward * camera.sinPitch + (height - camera.height) / TILE_YARDS * camera.cosPitch
    return camera.halfWidth + right * camera.scale, camera.halfHeight + up * camera.scale, forward
end

local function unproject(camera, screenX, screenY, height)
    local right = (screenX - camera.halfWidth) / camera.scale
    local forward = ((screenY - camera.halfHeight) / camera.scale
        - (height - camera.height) / TILE_YARDS * camera.cosPitch) / camera.sinPitch
    return camera.x + right * camera.cosYaw + forward * camera.sinYaw,
        camera.y + right * camera.sinYaw - forward * camera.cosYaw
end

local function isTileVisible(camera, tile, halfExtentX, halfExtentY)
    local x, y = project(camera, tile.x + 0.5, tile.y + 0.5, (tile.low + tile.high) / 2)
    halfExtentY = halfExtentY
        + (tile.high - tile.low) / (2 * TILE_YARDS) * camera.cosPitch * camera.scale
    return x + halfExtentX >= 0 and x - halfExtentX <= camera.halfWidth * 2
        and y + halfExtentY >= 0 and y - halfExtentY <= camera.halfHeight * 2
end

local function faceLight(eastRise, southRise)
    return (0.48 * eastRise + 0.43 * southRise + 0.76)
        / sqrt(eastRise * eastRise + southRise * southRise + 1)
end

local function terrainColor(height, light)
    local lowland = clamp(height / 600, 0, 1)
    local stone = clamp((height - 500) / 1400, 0, 1)
    local snow = clamp((height - 1600) / 1500, 0, 1)
    local depth = clamp((-height - 4) / 380, 0, 1)
    local shade = 0.55 + 0.57 * clamp(light, -0.25, 1)

    local red = (0.29 + lowland * 0.19 + stone * 0.17 + snow * 0.26) * shade
    local green = (0.44 + lowland * 0.07 + stone * 0.07 + snow * 0.32) * shade
    local blue = (0.30 + lowland * 0.04 + stone * 0.16 + snow * 0.39) * shade
    return clamp(red + (BACKGROUND_RED - red) * depth, 0, 1),
        clamp(green + (BACKGROUND_GREEN - green) * depth, 0, 1),
        clamp(blue + (BACKGROUND_BLUE - blue) * depth, 0, 1)
end

local function placeFace(faces, pool, count, camera, a, b, c, eastRise, southRise, fileID, modelColor, light, blendMode)
    local ax, ay, bx, by, cx, cy = a.x, a.y, b.x, b.y, c.x, c.y
    local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
    if area <= 0.01 then
        return count
    end
    local left, right = ax, ax
    if bx < left then left = bx elseif bx > right then right = bx end
    if cx < left then left = cx elseif cx > right then right = cx end
    local bottom, top = ay, ay
    if by < bottom then bottom = by elseif by > top then top = by end
    if cy < bottom then bottom = cy elseif cy > top then top = cy end
    if right < 0 or left > camera.halfWidth * 2 or top < 0 or bottom > camera.halfHeight * 2 then
        return count
    end
    count = count + 1
    local face = pool[count]
    if not face then
        face = {}
        pool[count] = face
    end
    face.ax, face.ay, face.az = ax, ay, a.height
    face.bx, face.by, face.bz = bx, by, b.height
    face.cx, face.cy, face.cz = cx, cy, c.height
    face.au, face.av = a.u, a.v
    face.bu, face.bv = b.u, b.v
    face.cu, face.cv = c.u, c.v
    face.fileID = fileID
    face.modelColor = modelColor
    face.blendMode = blendMode
    face.terrainTile, face.surface, face.detail, face.painted = nil, nil, nil, nil
    face.fallbackFileID, face.opacity, face.opacityRight, face.partialShape = nil, nil, nil, nil
    face.detailLayer, face.detailStrength = nil, nil
    face.reliefLeft, face.reliefRight = nil, nil
    face.left, face.right, face.bottom, face.top = left, right, bottom, top
    face.area = area
    -- Screen lines run along the same ground direction for every rendered
    -- point. For a regular height field, ground-forward order resolves
    -- occlusion even when the near mountain's silhouette covers a far tile.
    face.depth = (a.forward + b.forward + c.forward) / 3
    face.index = count
    face.height = (a.height + b.height + c.height) / 3
    face.light = light or faceLight(eastRise, southRise)
    faces[count] = face
    return count
end

local function projectRow(points, camera, tile, terrain, row, firstColumn, lastColumn, step)
    local offset = row * terrain.samples
    local v = row / terrain.intervals
    local y = tile.y + v
    local index = 0
    for column = firstColumn, lastColumn, step do
        index = index + 1
        local point = points[index]
        if not point then
            point = {}
            points[index] = point
        end
        point.u, point.v = column / terrain.intervals, v
        point.relief = nil
        point.height = readHeight(tile.bytes, offset + column)
        point.x, point.y, point.forward = project(camera, tile.x + point.u, y, point.height)
    end
end

local function viewGroundBounds(camera, low, high)
    -- Invert the view at both ends of the tile's height range. Because the
    -- projection is affine, every point visible at an intermediate height
    -- lies within this conservative ground-plane rectangle.
    local horizontal = camera.halfWidth / camera.scale
    local vertical = camera.halfHeight / camera.scale
    local heightShift = camera.cosPitch / TILE_YARDS
    local front = (-vertical - (high - camera.height) * heightShift) / camera.sinPitch
    local back = (vertical - (low - camera.height) * heightShift) / camera.sinPitch
    local west, east = front * camera.sinYaw, back * camera.sinYaw
    local north, south = -front * camera.cosYaw, -back * camera.cosYaw
    local halfX, halfY = horizontal * abs(camera.cosYaw), horizontal * abs(camera.sinYaw)
    return camera.x + min(west, east) - halfX, camera.y + min(north, south) - halfY,
        camera.x + max(west, east) + halfX, camera.y + max(north, south) + halfY
end

local function visibleTileSamples(camera, tile, samples, step)
    local left, top, right, bottom = viewGroundBounds(camera, tile.low, tile.high)
    local cells = samples / step
    -- Include one extra cell on each side to retain faces exactly on a
    -- screen edge despite floating-point rounding.
    local epsilon = 1e-8
    local firstColumn = max(0, floor((left - tile.x) * cells - epsilon) * step)
    local lastColumn = min(samples, ceil((right - tile.x) * cells + epsilon) * step)
    local firstRow = max(0, floor((top - tile.y) * cells - epsilon) * step)
    local lastRow = min(samples, ceil((bottom - tile.y) * cells + epsilon) * step)
    return firstColumn, lastColumn, firstRow, lastRow
end

local function tileOrder(a, b)
    return a.order < b.order
end

local function selectVisibleTiles(state)
    local camera, terrain, visible = state.camera, state.terrain, state.visibleTiles
    local left, top, right, bottom = viewGroundBounds(camera, terrain.lowest, terrain.highest)
    -- Pad the inverse bounds by one tile. Projected boxes can touch the
    -- viewport even when individual ground points fail the inverse test.
    left = max(terrain.left, floor(left) - 1)
    top = max(terrain.top, floor(top) - 1)
    right = min(terrain.right - 1, floor(right) + 1)
    bottom = min(terrain.bottom - 1, floor(bottom) + 1)
    local halfX = (abs(camera.cosYaw) + abs(camera.sinYaw)) * camera.scale / 2
    local halfY = halfX * camera.sinPitch
    local count = 0
    local function add(tile)
        if tile and isTileVisible(camera, tile, halfX, halfY) then
            count = count + 1
            visible[count] = tile
        end
    end
    local sparse = (right - left + 1) * (bottom - top + 1) < #terrain.orderedTiles * 0.5
    if sparse then
        for y = top, bottom do
            local row = y * WORLD_TILES
            for x = left, right do
                add(terrain.tiles[row + x])
            end
        end
    else
        for _, tile in ipairs(terrain.orderedTiles) do
            add(tile)
        end
    end
    for index = count + 1, #visible do
        visible[index] = nil
    end
    if sparse then
        table.sort(visible, tileOrder)
    end
end

-- When the same fine grid overflowed on the last redraw, count visible
-- triangles before filling the face pool. Recheck at the current camera:
-- a pan or tilt can bring the finer grid back under budget.
local function visibleFace(a, b, c, w, h)
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) > 0.01
        and (a.x >= 0 or b.x >= 0 or c.x >= 0) and (a.x <= w or b.x <= w or c.x <= w)
        and (a.y >= 0 or b.y >= 0 or c.y >= 0) and (a.y <= h or b.y <= h or c.y <= h)
end

local shadeTerrainFace

local function buildFaces(state, step, budget, countOnly)
    local count = 0
    local camera, terrain = state.camera, state.terrain
    local faces, pool = state.faces, state.facePool
    local upper, lower = state.upperRow, state.lowerRow
    local width, height = camera.halfWidth * 2, camera.halfHeight * 2
    local cellYards = step / terrain.intervals * TILE_YARDS
    local left, top, right, bottom = WORLD_TILES, WORLD_TILES, 0, 0
    local relief = state.reliefStrength > 0

    for _, tile in ipairs(state.visibleTiles) do
        local firstColumn, lastColumn, firstRow, lastRow = visibleTileSamples(camera, tile, terrain.intervals, step)
        if firstRow < lastRow and firstColumn < lastColumn then
            local beforeTile = count
            projectRow(upper, camera, tile, terrain, firstRow, firstColumn, lastColumn, step)
            for row = firstRow + step, lastRow, step do
                projectRow(lower, camera, tile, terrain, row, firstColumn, lastColumn, step)
                for column = 1, (lastColumn - firstColumn) / step do
                    local a, b, c, d = upper[column], lower[column], upper[column + 1], lower[column + 1]
                    if countOnly then
                        if visibleFace(a, b, c, width, height) then count = count + 1 end
                        if visibleFace(b, d, c, width, height) then count = count + 1 end
                    else
                        local previous = count
                        count = placeFace(faces, pool, count, camera, a, b, c,
                            (c.height - a.height) / cellYards, (b.height - a.height) / cellYards, tile.fileID)
                        if count > previous then
                            local face = faces[count]
                            face.terrainTile = tile
                            if relief then shadeTerrainFace(state, tile, face, a, b, c) end
                        end
                        previous = count
                        count = placeFace(faces, pool, count, camera, b, d, c,
                            (d.height - b.height) / cellYards, (d.height - c.height) / cellYards, tile.fileID)
                        if count > previous then
                            local face = faces[count]
                            face.terrainTile = tile
                            if relief then shadeTerrainFace(state, tile, face, b, d, c) end
                        end
                    end
                    if count > budget then
                        return count, false
                    end
                end
                upper, lower = lower, upper
            end
            if count > beforeTile then
                left, top = min(left, tile.x), min(top, tile.y)
                right, bottom = max(right, tile.x + 1), max(bottom, tile.y + 1)
            end
        end
    end
    state.visibleLeft, state.visibleTop = left, top
    state.visibleRight, state.visibleBottom = right, bottom
    return count, true
end

local function adjoiningHeight(terrain, tile, column, row, fallback)
    local intervals = terrain.intervals
    local x, y = tile.x, tile.y
    if column < 0 then
        x, column = x - 1, column + intervals
    elseif column > intervals then
        x, column = x + 1, column - intervals
    end
    if row < 0 then
        y, row = y - 1, row + intervals
    elseif row > intervals then
        y, row = y + 1, row - intervals
    end
    if x == tile.x and y == tile.y then
        return readHeight(tile.bytes, row * terrain.samples + column)
    end
    if x >= 0 and x < WORLD_TILES and y >= 0 and y < WORLD_TILES then
        local neighbor = terrain.tiles[y * WORLD_TILES + x]
        if neighbor then
            return readHeight(neighbor.bytes, row * terrain.samples + column)
        end
    end
    return fallback
end

local function averageRelief(terrain, tile, column, row, radius, height)
    local west = adjoiningHeight(terrain, tile, column - radius, row, height)
    local east = adjoiningHeight(terrain, tile, column + radius, row, height)
    local north = adjoiningHeight(terrain, tile, column, row - radius, height)
    local south = adjoiningHeight(terrain, tile, column, row + radius, height)
    local distance = radius / terrain.intervals * TILE_YARDS
    return (east - west) / (2 * distance), (south - north) / (2 * distance),
        ((east + west + north + south) / 4 - height) / distance
end

local function reliefAt(state, tile, u, v, height)
    local terrain = state.terrain
    local column, row = u * terrain.intervals, v * terrain.intervals
    local key = row * terrain.samples + column
    local values = tile.reliefValues
    if values and values[key] then
        return values[key]
    end

    local near, far = terrain.reliefNear, terrain.reliefFar
    local dx, dy, bend = averageRelief(terrain, tile, column, row, near, height)
    local wideX, wideY, wideBend = averageRelief(terrain, tile, column, row, far, height)
    local light = faceLight(0.38 * dx + 0.62 * wideX, 0.38 * dy + 0.62 * wideY)
    local curvature = clamp(0.55 * bend + 0.75 * wideBend, -0.8, 1)
    local northwest = adjoiningHeight(terrain, tile, column - far, row - far, height)
    local horizon = (northwest - height) * terrain.reliefHorizonScale
    local shadow = 0.05 * clamp((horizon - 0.86) / 1.25, 0, 1)
    -- Preserve diffuse color. Emphasize recesses softly and keep crest
    -- highlights below clipping even on a steep edge.
    local shade = clamp(0.78 + 0.22 * clamp(light, 0, 1) - 0.068 * max(curvature, 0)
        + 0.033 * max(-curvature, 0) - shadow, 0.72, 1)

    local cursor = state.reliefCursor
    local oldTile = state.reliefTiles[cursor]
    if oldTile then
        oldTile.reliefValues[state.reliefKeys[cursor]] = nil
        oldTile.reliefCount = oldTile.reliefCount - 1
        if oldTile.reliefCount == 0 then
            oldTile.reliefValues = nil
        end
    end
    state.reliefTiles[cursor], state.reliefKeys[cursor] = tile, key
    state.reliefCursor = cursor % RELIEF_CACHE_SIZE + 1
    tile.reliefValues = tile.reliefValues or {}
    tile.reliefValues[key] = shade
    tile.reliefCount = (tile.reliefCount or 0) + 1
    return shade
end

local function cycleTriangle(face)
    face.ax, face.bx, face.cx = face.bx, face.cx, face.ax
    face.ay, face.by, face.cy = face.by, face.cy, face.ay
    face.az, face.bz, face.cz = face.bz, face.cz, face.az
    face.au, face.bu, face.cu = face.bu, face.cu, face.au
    face.av, face.bv, face.cv = face.bv, face.cv, face.av
end

local function pointRelief(state, tile, point)
    local shade = point.relief
    if not shade then
        shade = reliefAt(state, tile, point.u, point.v, point.height)
        point.relief = shade
    end
    return shade
end

function shadeTerrainFace(state, tile, face, first, second, third)
    local a = pointRelief(state, tile, first)
    local b = pointRelief(state, tile, second)
    local c = pointRelief(state, tile, third)
    local ab, bc, ca = abs(a - b), abs(b - c), abs(c - a)
    -- Two left corners share one endpoint of the gradient. Pair the
    -- closest shades and put the remaining vertex at the right.
    if bc < ab and bc <= ca then
        cycleTriangle(face)
        a, b, c = b, c, a
    elseif ca < ab then
        cycleTriangle(face)
        cycleTriangle(face)
        a, b, c = c, a, b
    end
    face.reliefLeft, face.reliefRight = (a + b) / 2, c
end

local function sortFaces(a, b)
    if a.depth == b.depth then
        return a.index < b.index
    end
    return a.depth > b.depth
end

-- Keep the depth-band number and the original pool slot in one exact Lua
-- integer. The bounds below keep the packed key within 52 significant bits.
local DEPTH_BANDS_PER_TILE = 2 ^ 24
local FACE_SLOT_STRIDE = 2 ^ 14
local MAX_PACKED_DEPTH = 2 ^ 14

local function orderFaces(state, count)
    local faces = state.faces
    if count < 128 or count >= FACE_SLOT_STRIDE then
        table.sort(faces, sortFaces)
        return
    end

    local keys, pool = state.faceDepthKeys, state.facePool
    for index = 1, count do
        local face = faces[index]
        local depth = face.depth
        -- Terrain, scenery and overlays fill matching pool slots in draw order.
        if face ~= pool[index] or not (abs(depth) < MAX_PACKED_DEPTH) then
            table.sort(faces, sortFaces)
            return
        end
        keys[index] = floor(-depth * DEPTH_BANDS_PER_TILE) * FACE_SLOT_STRIDE + index
    end
    for index = count + 1, #keys do
        keys[index] = nil
    end
    table.sort(keys)

    -- The numeric sort orders bands far-to-near without a Lua comparator.
    -- Recheck each shared band at full precision, including overlay tie ranks.
    local shared = state.sharedDepthFaces
    local index = 1
    while index <= count do
        local key = keys[index]
        local slot = key % FACE_SLOT_STRIDE
        local nextBand = key - slot + FACE_SLOT_STRIDE
        if index < count and keys[index + 1] < nextBand then
            local last = index + 1
            shared[1] = pool[slot]
            repeat
                shared[last - index + 1] = pool[keys[last] % FACE_SLOT_STRIDE]
                last = last + 1
            until last > count or keys[last] >= nextBand
            table.sort(shared, sortFaces)
            local previous
            for position = 1, last - index do
                local face = shared[position]
                if previous and previous.depth == face.depth and previous.index == face.index then
                    -- Duplicate keys are unordered by Lua's unstable sort.
                    -- Restore the original input for the same full sort.
                    for remaining = position, last - index do
                        shared[remaining] = nil
                    end
                    for slot = 1, count do
                        faces[slot] = pool[slot]
                    end
                    table.sort(faces, sortFaces)
                    return
                end
                faces[index + position - 1] = face
                shared[position] = nil
                previous = face
            end
            index = last
        else
            faces[index] = pool[slot]
            index = index + 1
        end
    end
end

local function addFootprint(state, left, top, right, bottom)
    for row = max(0, floor(top - FOOTPRINT_RADIUS)), min(WORLD_TILES - 1, floor(bottom + FOOTPRINT_RADIUS)) do
        for column = max(0, floor(left - FOOTPRINT_RADIUS)), min(WORLD_TILES - 1, floor(right + FOOTPRINT_RADIUS)) do
            local key = row * WORLD_TILES + column
            local tile = state.terrain.tiles[key]
            if tile and tile.groundID then
                local bin = state.groundFootprints[key]
                if not bin then
                    bin = { count = 0 }
                    state.groundFootprints[key] = bin
                end
                local offset = bin.count + 1
                bin[offset], bin[offset + 1], bin[offset + 2], bin[offset + 3] = left, top, right, bottom
                bin.count = offset + 3
                state.hasGroundFootprint = true
            end
        end
    end
end

local function groundOpacity(bin, x, y, strength)
    local opacity = 0
    for index = 1, bin.count, 4 do
        local dx = max(bin[index] - x, x - bin[index + 2], 0)
        local dy = max(bin[index + 1] - y, y - bin[index + 3], 0)
        local distanceSquared = dx * dx + dy * dy
        if distanceSquared <= FOOTPRINT_PADDING * FOOTPRINT_PADDING then
            return strength
        end
        if distanceSquared < FOOTPRINT_RADIUS * FOOTPRINT_RADIUS then
            local weight = (FOOTPRINT_RADIUS - sqrt(distanceSquared)) / FOOTPRINT_FEATHER
            opacity = max(opacity, weight * weight * (3 - 2 * weight))
        end
    end
    return opacity * strength
end

-- Check the water cells around a point. A point between cells touches several.
local function touchesWater(mask, u, v)
    local x, y = u * WATER_CELLS, v * WATER_CELLS
    for row = max(0, floor(y - 0.5)), min(WATER_CELLS - 1, floor(y + 0.5)) do
        for column = max(0, floor(x - 0.5)), min(WATER_CELLS - 1, floor(x + 0.5)) do
            local value = string.byte(mask, row * WATER_CELLS / 8 + floor(column / 8) + 1)
            if floor(value / 2 ^ (column % 8)) % 2 == 1 then
                return true
            end
        end
    end
    return false
end

local function vertexGroundOpacity(state, tile, bin, u, v)
    local terrain = state.terrain
    local key = (u + v * terrain.samples) * terrain.intervals
    local weights = state.groundWeights
    local weight = weights[key]
    if weight == nil then
        weight = groundOpacity(bin, tile.x + u, tile.y + v, state.groundStrength)
        -- The clean image shows the seabed instead of the water.
        if weight > 0 and tile.water and touchesWater(tile.water, u, v) then
            weight = 0
        end
        weights[key] = weight
    end
    return weight
end

local function addSurface(state, index, face, fileID, opacity, depthOffset, repeats)
    local pool = state.facePool
    local layer = pool[index] or {}
    pool[index] = layer
    layer.surface = face
    layer.terrainTile, layer.fallbackFileID = nil, nil
    layer.modelColor, layer.blendMode = nil, nil
    layer.fileID, layer.opacity, layer.detail = fileID, opacity, repeats ~= nil
    layer.opacityRight, layer.partialShape = nil, nil
    layer.loaded = false
    layer.index = face.index + depthOffset
    layer.depth, layer.height, layer.light = face.depth, face.height, face.light
    layer.reliefLeft, layer.reliefRight = face.reliefLeft, face.reliefRight
    -- Fractional phases maintain alignment with neighboring tiles even if
    -- a material's scale does not repeat an integer number of times.
    local tile = face.terrainTile
    local scale = repeats or 1
    local phaseU, phaseV = tile.x * scale % 1, tile.y * scale % 1
    layer.au, layer.av = face.au * scale + phaseU, face.av * scale + phaseV
    layer.bu, layer.bv = face.bu * scale + phaseU, face.bv * scale + phaseV
    layer.cu, layer.cv = face.cu * scale + phaseU, face.cv * scale + phaseV
    state.faces[index] = layer
    return layer
end

local function setGroundVertex(vertex, x, y, u, v, opacity, shade)
    vertex.x, vertex.y, vertex.u, vertex.v = x, y, u, v
    vertex.opacity, vertex.shade = opacity, shade
end

local function addGroundRamp(state, index, face, a, b, c, depthOffset)
    if (b.x - a.x) * (c.y - a.y) < (b.y - a.y) * (c.x - a.x) then
        a, b = b, a
    end
    local layer = addSurface(state, index, face, face.terrainTile.groundID, a.opacity, depthOffset)
    local shape = layer.groundShape or {}
    layer.groundShape, layer.partialShape = shape, shape
    shape.ax, shape.ay, shape.bx, shape.by, shape.cx, shape.cy = a.x, a.y, b.x, b.y, c.x, c.y
    layer.au, layer.av, layer.bu, layer.bv, layer.cu, layer.cv = a.u, a.v, b.u, b.v, c.u, c.v
    layer.opacityRight = c.opacity
    layer.reliefLeft = (a.shade + b.shade) * 0.5
    layer.reliefRight = c.shade
end

local function splitGroundFace(state, count, face)
    local a, b, c, join = unpack(state.groundVertices)
    local flatShade = 0.78 + 0.22 * clamp(face.light, 0, 1)
    local leftShade, rightShade = face.reliefLeft or flatShade, face.reliefRight or flatShade
    setGroundVertex(a, face.ax, face.ay, face.au, face.av, face.cleanA, leftShade)
    setGroundVertex(b, face.bx, face.by, face.bu, face.bv, face.cleanB, leftShade)
    setGroundVertex(c, face.cx, face.cy, face.cu, face.cv, face.cleanC, rightShade)
    if a.opacity > b.opacity then a, b = b, a end
    if b.opacity > c.opacity then b, c = c, b end
    if a.opacity > b.opacity then a, b = b, a end
    if a.opacity == b.opacity then
        addGroundRamp(state, count + 1, face, a, b, c, 0.5)
        return count + 1
    elseif b.opacity == c.opacity then
        addGroundRamp(state, count + 1, face, b, c, a, 0.5)
        return count + 1
    end

    -- Split at the middle opacity's isoline. Each child has two matching
    -- corners, so the native horizontal gradient is exact on all three
    -- original edges. The split remains on the same world plane and UVs.
    local weight = (b.opacity - a.opacity) / (c.opacity - a.opacity)
    setGroundVertex(join,
        a.x + (c.x - a.x) * weight, a.y + (c.y - a.y) * weight,
        a.u + (c.u - a.u) * weight, a.v + (c.v - a.v) * weight,
        b.opacity, a.shade + (c.shade - a.shade) * weight)
    addGroundRamp(state, count + 1, face, b, join, a, 0.48)
    addGroundRamp(state, count + 2, face, join, b, c, 0.5)
    return count + 2
end

local function replaceStampedGround(state, terrainCount, count, capacity)
    local faces = state.faces
    local affectedFaces, weights = state.affectedGroundFaces, state.groundWeights
    local required, affectedCount = 0, 0
    local currentTile
    for index = 1, terrainCount do
        local face = faces[index]
        local tile = face.terrainTile
        local bin = tile and state.groundFootprints[tile.key]
        if bin and bin.count > 0 and not state.unavailableTextures[tile.groundID] then
            if currentTile ~= tile then
                for key in pairs(weights) do
                    weights[key] = nil
                end
                currentTile = tile
            end
            local a = vertexGroundOpacity(state, tile, bin, face.au, face.av)
            local b = vertexGroundOpacity(state, tile, bin, face.bu, face.bv)
            local c = vertexGroundOpacity(state, tile, bin, face.cu, face.cv)
            if max(a, b, c) > 0 then
                affectedCount = affectedCount + 1
                affectedFaces[affectedCount] = index
                face.cleanA, face.cleanB, face.cleanC = a, b, c
                if min(a, b, c) < 1 then
                    required = required + ((a == b or b == c or c == a) and 1 or 2)
                    if required > capacity then
                        -- Keep the original map throughout the view instead
                        -- of drawing a patch with a clipped, hard boundary.
                        return count
                    end
                end
            end
        end
    end
    for index = 1, affectedCount do
        local face = faces[affectedFaces[index]]
        if min(face.cleanA, face.cleanB, face.cleanC) == 1 then
            face.fallbackFileID, face.fileID = face.fileID, face.terrainTile.groundID
        else
            count = splitGroundFace(state, count, face)
        end
    end
    return count
end

local function detailOpacity(state)
    if not ns.SampleTerrainDetail then
        return 0
    end
    local startScale = state.highDetail and HIGH_DETAIL_START_PIXELS_PER_YARD or DETAIL_START_PIXELS_PER_YARD
    local fullScale = state.highDetail and HIGH_DETAIL_FULL_PIXELS_PER_YARD or DETAIL_FULL_PIXELS_PER_YARD
    local maxOpacity = state.highDetail and HIGH_DETAIL_MAX_OPACITY or DETAIL_MAX_OPACITY
    local scale = state.camera.scale / TILE_YARDS
    local fade = clamp((scale - startScale) / (fullScale - startScale), 0, 1)
    return maxOpacity * fade * fade * (3 - 2 * fade)
end

local function validLayer(fileID, repeats)
    return finite(fileID) and fileID > 0 and fileID % 1 == 0 and finite(repeats) and repeats > 0 and repeats <= 4096
end

local function sameMaterialWeight(state, face, u, v)
    local first, second, weight = ns.SampleTerrainDetail(state.regionKey, face.terrainTile.key, u, v)
    weight = finite(weight) and clamp(weight, 0, 1) or 0
    if first == face.detailID then
        return 1 - weight
    elseif second == face.detailID then
        return weight
    end
    return 0
end

local function nativeDetailStrength(state, face, opacity)
    local u = (face.au + face.bu + face.cu) / 3
    local v = (face.av + face.bv + face.cv) / 3
    local confidence = min(
        sameMaterialWeight(state, face, (u + face.au) / 2, (v + face.av) / 2),
        sameMaterialWeight(state, face, (u + face.bu) / 2, (v + face.bv) / 2),
        sameMaterialWeight(state, face, (u + face.cu) / 2, (v + face.cv) / 2))
    return opacity * (0.08 + 0.27 * confidence)
end

local function addTerrainDetail(state, terrainCount, count, capacity, opacity)
    local faces, unavailable = state.faces, state.unavailableDetailTextures
    local primaryCount, secondaryCount = 0, 0
    for index = 1, terrainCount do
        local face = faces[index]
        face.detailID, face.detailID2 = nil, nil
        if face.area >= 4 then
            local u = (face.au + face.bu + face.cu) / 3
            local v = (face.av + face.bv + face.cv) / 3
            local first, second, secondWeight, repeats, repeats2 =
                ns.SampleTerrainDetail(state.regionKey, face.terrainTile.key, u, v)
            if validLayer(first, repeats) and not unavailable[first] then
                face.detailID, face.repeats = first, repeats
            elseif validLayer(second, repeats2) and not unavailable[second] then
                face.detailID, face.repeats = second, repeats2
            end
            if face.detailID then
                primaryCount = primaryCount + 1
                if second ~= face.detailID and validLayer(second, repeats2) and not unavailable[second]
                    and finite(secondWeight) and secondWeight >= 0.025 then
                    face.detailID2, face.repeats2 = second, repeats2
                    face.detailWeight2 = clamp(secondWeight, 0, 1)
                    secondaryCount = secondaryCount + 1
                end
            end
        end
    end
    if primaryCount > capacity then
        return count
    end
    -- Apply primary detail evenly across the whole view. If two layers
    -- would exhaust the draw budget, preserve the original texture as the
    -- lower-frequency part of the blend instead of dropping part of the view.
    local canBlendTwo = primaryCount + secondaryCount <= capacity
    local grain = ns.bundledTerrainDetailGrain and ns.bundledTerrainMaterials
    for index = 1, terrainCount do
        local face = faces[index]
        if face.detailID then
            count = count + 1
            local second = canBlendTwo and face.detailID2
            if grain and grain[face.detailID] then
                -- A neutral grain layer preserves the colors and shapes in
                -- the original road, shore and ground artwork.
                local secondaryWeight = second and face.detailWeight2 or 0
                addSurface(state, count, face, face.detailID,
                    opacity * (1 - secondaryWeight), 0.625, face.repeats)
                if second then
                    count = count + 1
                    addSurface(state, count, face, second, opacity * secondaryWeight, 0.75, face.repeats2)
                end
            else
                local primary = addSurface(state, count, face, face.detailID, 1, -0.5, face.repeats)
                -- Native diffuse alpha can be a specular mask. Draw the
                -- color beneath the map artwork, attenuating mixed edges.
                primary.blendMode = "DISABLE"
                face.detailLayer, face.detailStrength = primary, nativeDetailStrength(state, face, opacity)
                if second then
                    count = count + 1
                    addSurface(state, count, face, second, face.detailWeight2, -0.25, face.repeats2)
                end
            end
        end
    end
    return count
end

local function isOrbiting(state)
    return state.drag == "LeftButton" and state.viewMode ~= "2d"
end

local function updateMesh(state, orbitPitch)
    local camera, terrain, faces = state.camera, state.terrain, state.faces
    local high = state.highDetail == true
    -- An orbit reveals the same scene from a new angle. Dropping its layers
    -- here makes terrain and buildings pop when the mouse is pressed/released.
    local is3D = state.viewMode ~= "2d"
    local usePainted = state.mapStyle == "painted" or (state.mapStyle == "auto" and not is3D)
    local proximity = clamp((camera.scale - RELIEF_START_PIXELS_PER_TILE)
        / (RELIEF_FULL_PIXELS_PER_TILE - RELIEF_START_PIXELS_PER_TILE), 0, 1)
    state.reliefStrength = usePainted and not is3D and 0 or proximity * proximity * (3 - 2 * proximity)
    local panning = state.drag ~= nil and not isOrbiting(state)
    state.renderedWithPanBudget = panning
    local maxFaces = is3D and (high and HIGH_VIEW_MAX_FACES or VIEW_MAX_FACES) or MAX_FACES
    local target = high and HIGH_DETAIL_TARGET or (is3D and DRAG_TARGET or DETAIL_TARGET)
    if panning then
        target = high and HIGH_DRAG_TARGET or DRAG_TARGET
    end
    local opacity = detailOpacity(state)
    local detailCapacity = panning and (high and HIGH_DRAG_DETAIL_OVERLAYS or DRAG_DETAIL_OVERLAYS)
        or (high and HIGH_DETAIL_OVERLAYS or MAX_DETAIL_OVERLAYS)
    if opacity >= 0.025 and detailCapacity > 0 then
        target = min(target, floor(min(detailCapacity, maxFaces / 2) * 0.8))
    end
    local intervals, step = terrain.intervals, 1
    local pixelSide = sqrt(camera.halfWidth * camera.halfHeight * 8 / (target * camera.sinPitch))
    local desired = pixelSide * intervals / camera.scale
    while step * 2 <= min(intervals, desired) do
        step = step * 2
    end

    selectVisibleTiles(state)
    local lastCount = #faces
    local count, complete
    repeat
        local budget = step == intervals and MAX_FACES or target * 1.25
        local probe = state.renderStep and step < state.renderStep
        count, complete = buildFaces(state, step, budget, probe)
        if probe then
            if complete then
                count, complete = buildFaces(state, step, budget)
            else
                count = 0 -- no faces were written to the pool
            end
        end
        if complete then
            break
        end
        lastCount = max(lastCount, count)
        step = step * 2
    until step > intervals
    local terrainCount = count
    local painted = false
    if usePainted and ns.ApplyPaintedCartography then
        count, painted = ns.ApplyPaintedCartography(state, terrainCount, count, MAX_FACES)
    end
    state.paintedActive = painted
    local scenery = 0
    if state.objectsEnabled and ns.AppendScenery and not (painted and state.viewMode == "2d") then
        state.terrainFaceCount = count
        local putFootprint
        state.hasGroundFootprint = false
        local groundStart = high and HIGH_GROUND_START_PIXELS_PER_YARD or GROUND_START_PIXELS_PER_YARD
        local detailScale = clamp((camera.scale / TILE_YARDS - groundStart)
            / (GROUND_FULL_PIXELS_PER_YARD - groundStart), 0, 1)
        if not painted and terrain.hasCleanGround and detailScale > 0 then
            state.groundStrength = detailScale * detailScale * (3 - 2 * detailScale)
            for _, bin in pairs(state.groundFootprints) do
                bin.count = 0
            end
            putFootprint = state.putFootprint
        end
        local sceneCap = is3D and (high and HIGH_VIEW_SCENERY_FACES or VIEW_SCENERY_FACES)
            or (high and HIGH_SCENERY_FACES or MAX_SCENERY_FACES)
        if panning then
            sceneCap = high and HIGH_DRAG_SCENERY_FACES or DRAG_SCENERY_FACES
        end
        local options = state.sceneryOptions
        if ns.SceneryAmountFactor then
            -- maxFaces below still bounds the larger presets.
            sceneCap = floor(sceneCap * ns.SceneryAmountFactor(options.amount))
        end
        local reservedDetail = not painted and opacity >= 0.025 and min(detailCapacity, terrainCount) or 0
        local detailReserve = is3D and not high and reservedDetail or 0
        local sceneBudget = min(maxFaces - count - detailReserve, sceneCap)
        state.renderStep = step
        local adjustHeight = step > 1 and state.adjustSceneryHeight or nil
        scenery = ns.AppendScenery(state.scenery, state.regionKey, camera,
            state.visibleLeft, state.visibleTop, state.visibleRight, state.visibleBottom,
            panning, sceneBudget, project, state.putObjectFace, putFootprint, high, orbitPitch, adjustHeight, options)
        count = count + scenery
        if state.hasGroundFootprint then
            local groundCap = high and HIGH_GROUND_OVERLAYS or MAX_GROUND_OVERLAYS
            local capacity = max(0, min(groundCap, maxFaces - count - reservedDetail))
            count = replaceStampedGround(state, terrainCount, count, capacity)
        end
    end
    if not painted and opacity >= 0.025 and detailCapacity > 0 and count < maxFaces then
        count = addTerrainDetail(state, terrainCount, count, min(detailCapacity, maxFaces - count), opacity)
    end
    state.hasExtraFaceAssets = painted or count > terrainCount
    for index = count + 1, lastCount do
        faces[index] = nil
    end
    if scenery > 0 then
        -- Scenery includes vertical walls and overhanging roofs, so combine
        -- both meshes in camera depth as soon as any such surface is visible.
        for index = 1, count do
            local face = faces[index]
            face.depth = face.depth * camera.cosPitch
                - (face.height - camera.height) / TILE_YARDS * camera.sinPitch
        end
    end
    orderFaces(state, count)
    state.renderStep = step
end

local function disableSnapping(texture)
    texture:SetSnapToPixelGrid(false)
    texture:SetTexelSnappingBias(0)
end

local function getFaceTexture(state, index)
    local texture = state.textures[index]
    if texture then
        return texture
    end
    local frameIndex = floor((index - 1) / FACES_PER_FRAME) + 1
    local frame = state.layers[frameIndex]
    if not frame then
        frame = CreateFrame("Frame", nil, state.frame)
        frame:SetAllPoints()
        frame:SetFrameLevel(state.frame:GetFrameLevel() + frameIndex)
        state.layers[frameIndex] = frame
    end
    local slot = (index - 1) % FACES_PER_FRAME
    local layer = DRAW_LAYERS[floor(slot / FACES_PER_LAYER) + 1]
    texture = frame:CreateTexture(nil, layer, nil, slot % FACES_PER_LAYER - 8)
    texture:SetPoint("BOTTOMLEFT")
    texture:SetSize(1, 1)
    texture:SetColorTexture(1, 1, 1, 1)
    disableSnapping(texture)
    state.textures[index] = texture
    state.materials[index] = { blendMode = "BLEND" }
    return texture
end

local function useSolidTexture(texture, material)
    texture:SetTexture(nil)
    texture:SetColorTexture(1, 1, 1, 1)
    texture:SetTexCoord(0, 1, 0, 1)
    material.fileID = nil
    material.asset = nil
    material.repeating = nil
    material.detail = nil
    material.painted2D = nil
    material.au = nil
    material.red = nil
end

local function setTextureAsset(state, texture, asset, repeating, painted2D)
    if repeating then
        if state.repeatingTrilinear ~= false then
            local ok, loaded = pcall(texture.SetTexture, texture, asset, "REPEAT", "REPEAT", "TRILINEAR")
            state.repeatingTrilinear = ok
            if ok and loaded then
                return asset
            end
        end
        return texture:SetTexture(asset, "REPEAT", "REPEAT") and asset
    end
    if painted2D and state.clampedLinear ~= false then
        local ok, loaded = pcall(texture.SetTexture, texture, asset, "CLAMP", "CLAMP", "LINEAR")
        state.clampedLinear = ok
        if ok and loaded then
            return asset
        end
    end
    return texture:SetTexture(asset) and asset
end

local function bindLocalScenery(state, texture, fileID)
    if not state.unavailableLocalScenery[fileID] then
        local asset = setTextureAsset(state, texture, SCENERY_TEXTURE_PATH .. fileID, true)
        if asset then
            return asset
        end
        state.unavailableLocalScenery[fileID] = true
    end
    return false
end

local function bindSurfaceTexture(state, texture, fileID, repeating, detail, painted2D, opaque)
    if detail and ns.bundledTerrainMaterials and ns.bundledTerrainMaterials[fileID] == true then
        if not state.unavailableLocalDetail[fileID] then
            local asset = setTextureAsset(state, texture, DETAIL_TEXTURE_PATH .. fileID, true)
            if asset then
                return asset
            end
            state.unavailableLocalDetail[fileID] = true
        end
        if ns.bundledTerrainDetailGrain then
            -- The original diffuse texture does not have the same role as
            -- the neutral grain. Keep the painted map visible on this face.
            return false
        end
    elseif repeating and not detail and ns.sceneryMaterials then
        -- Building alpha often stores shine. Drawn without blending, it would
        -- open holes in the map window, so use the copy without alpha.
        if opaque and ns.sceneryOpaque and ns.sceneryOpaque[fileID]
            and not state.unavailableOpaqueScenery[fileID] then
            local asset = setTextureAsset(state, texture, SCENERY_TEXTURE_PATH .. fileID .. "o", true)
            if asset then
                return asset
            end
            state.unavailableOpaqueScenery[fileID] = true
        end
        local preference = ns.sceneryMaterials[fileID]
        if preference == 1 or preference == 2 then
            if preference == 1 then
                local asset = bindLocalScenery(state, texture, fileID)
                if asset then
                    return asset
                end
            end
            if not state.unavailableNativeScenery[fileID] then
                local asset = setTextureAsset(state, texture, fileID, true)
                if asset then
                    return asset
                end
                state.unavailableNativeScenery[fileID] = true
            end
            return preference == 2 and bindLocalScenery(state, texture, fileID)
        end
    end
    return setTextureAsset(state, texture, fileID, repeating, painted2D)
end

local function applyFaceMaterial(state, index, texture, face)
    local material = state.materials[index]
    local fileID = face.fileID
    local repeating = face.detail or face.modelColor ~= nil
    local painted2D = face.painted == true and state.viewMode == "2d"
    local opaque = face.modelColor ~= nil and face.blendMode == "DISABLE"
    local unavailable = face.detail and state.unavailableDetailTextures
        or (repeating and state.unavailableModelTextures or state.unavailableTextures)
    if fileID and unavailable[fileID] then
        fileID = face.fallbackFileID
    end
    if fileID and unavailable[fileID] then
        fileID = nil
    end
    if fileID ~= material.fileID or (fileID and (repeating ~= material.repeating
        or face.detail ~= material.detail or opaque ~= material.opaque or painted2D ~= material.painted2D)) then
        local asset = fileID and bindSurfaceTexture(state, texture, fileID, repeating, face.detail, painted2D, opaque)
        if fileID and not asset then
            unavailable[fileID] = true
            fileID = face.fallbackFileID
            if fileID and not unavailable[fileID] then
                asset = bindSurfaceTexture(state, texture, fileID, repeating, face.detail, painted2D, opaque)
                if not asset then
                    unavailable[fileID] = true
                end
            end
            if fileID and unavailable[fileID] then
                fileID = nil
            end
        end
        if fileID then
            material.fileID = fileID
            material.asset = asset
            material.repeating = repeating
            material.detail = face.detail
            material.opaque = opaque
            material.painted2D = painted2D
            material.au = nil
            material.red = nil
        else
            useSolidTexture(texture, material)
        end
    end

    local red, green, blue, reliefLeft, reliefRight
    local blendMode = fileID and (face.blendMode or (painted2D and "DISABLE")) or "BLEND"
    if blendMode == "ALPHAKEY" then
        -- Blend cutout texels over the map already drawn behind them.
        -- The native key mode can punch holes through the composed UI.
        blendMode = "BLEND"
    end
    if blendMode ~= material.blendMode then
        texture:SetBlendMode(blendMode)
        material.blendMode = blendMode
    end
    if fileID then
        if material.au ~= face.au or material.av ~= face.av or material.bu ~= face.bu
            or material.bv ~= face.bv or material.cu ~= face.cu or material.cv ~= face.cv then
            -- WoW uses upper-left, lower-left, upper-right, lower-right
            -- order for both vertex offsets and texture coordinates.
            texture:SetTexCoord(face.au, face.av, face.bu, face.bv, face.cu, face.cv, face.cu, face.cv)
            material.au, material.av = face.au, face.av
            material.bu, material.bv = face.bu, face.bv
            material.cu, material.cv = face.cu, face.cv
        end
        local shade
        if face.painted then
            if state.viewMode == "2d" then
                -- Keep Blizzard's native 2D cartography crisp and full-bright.
                shade = 1
            else
                local normLight = clamp((face.light + 0.25) / 1.25, 0, 1)
                shade = 0.72 + 0.28 * normLight
            end
        elseif state.highDetail then
            if state.viewMode == "2d" then
                shade = 0.84 + 0.16 * clamp(face.light, 0, 1)
            else
                local normLight = clamp((face.light + 0.25) / 1.25, 0, 1)
                shade = 0.66 + 0.34 * normLight
            end
        else
            shade = 0.78 + 0.22 * clamp(face.light, 0, 1)
        end
        if face.reliefLeft and not painted2D then
            local strength = state.highDetail and min(1, state.reliefStrength * 1.18) or state.reliefStrength
            reliefLeft = clamp(shade + (face.reliefLeft - shade) * strength, 0, 1)
            reliefRight = clamp(shade + (face.reliefRight - shade) * strength, 0, 1)
            shade = (2 * reliefLeft + reliefRight) / 3
        end
        red, green, blue = shade, shade, shade
    elseif face.modelColor then
        local color = face.modelColor
        local shade = (state.highDetail and (0.58 + 0.42 * clamp(face.light, 0, 1))
            or (0.64 + 0.36 * clamp(face.light, 0, 1))) / 255
        red, green, blue = floor(color / 65536) * shade,
            (floor(color / 256) % 256) * shade, (color % 256) * shade
    else
        red, green, blue = terrainColor(face.height, face.light)
    end
    local alphaLeft = face.opacity or 1
    local alphaRight = face.opacityRight or alphaLeft
    if face.surface then
        face.loaded = fileID ~= nil
    end
    local base = face.surface or face
    if not face.detail and base.detailLayer and base.detailLayer.loaded then
        alphaLeft = alphaLeft * (1 - base.detailStrength)
        alphaRight = alphaRight * (1 - base.detailStrength)
    end
    if face.surface and not fileID then
        alphaLeft, alphaRight = 0, 0
    end
    local opacity = alphaLeft == alphaRight and alphaLeft or (2 * alphaLeft + alphaRight) / 3
    local gradient = state.reliefColorLeft and texture.SetGradient
        and (alphaLeft ~= alphaRight or (reliefLeft and abs(reliefLeft - reliefRight) >= 0.008))
    if gradient then
        reliefLeft, reliefRight = reliefLeft or red, reliefRight or red
        if material.red == nil or material.reliefLeft ~= reliefLeft or material.reliefRight ~= reliefRight
            or material.alphaLeft ~= alphaLeft or material.alphaRight ~= alphaRight then
            state.reliefColorLeft:SetRGBA(reliefLeft, reliefLeft, reliefLeft, alphaLeft)
            state.reliefColorRight:SetRGBA(reliefRight, reliefRight, reliefRight, alphaRight)
            texture:SetGradient("HORIZONTAL", state.reliefColorLeft, state.reliefColorRight)
            material.reliefLeft, material.reliefRight = reliefLeft, reliefRight
            material.alphaLeft, material.alphaRight = alphaLeft, alphaRight
        end
    elseif material.reliefLeft or material.red ~= red or material.green ~= green or material.blue ~= blue
        or material.opacity ~= opacity then
        texture:SetVertexColor(red, green, blue, opacity)
        material.reliefLeft, material.reliefRight = nil, nil
        material.alphaLeft, material.alphaRight = nil, nil
    end
    material.red, material.green, material.blue = red, green, blue
    material.opacity = opacity
end

local function clearTextureReferences(retained)
    for index = 1, retained.count do
        retained.textures[index]:SetTexture(nil)
    end
    retained.assets = {}
    retained.count = 0
end

local function releaseRetainedAssets(state)
    clearTextureReferences(state.retained)
    clearTextureReferences(state.retainedTiles)
    state.textureScope = nil
end

local function retainAsset(state, retained, asset)
    local index = retained.count + 1
    local texture = retained.textures[index]
    if not texture then
        texture = state.frame:CreateTexture(nil, "BACKGROUND")
        texture:Hide()
        if texture.SetBlockingLoadsRequested then
            texture:SetBlockingLoadsRequested(false)
        end
        retained.textures[index] = texture
    end
    -- A turn can move an image out of every visible face slot.
    if texture:SetTexture(asset) == false then
        texture:SetTexture(nil)
        retained.assets[asset] = false
        return
    end
    retained.count = index
    retained.assets[asset] = true
end

local function orbitRadiusSquared(scope, low, high, pitch)
    local elevation = max(abs(low - scope.height), abs(high - scope.height)) / TILE_YARDS
    local forward = (scope.vertical + elevation * cos(pitch)) / sin(pitch)
    return scope.horizontal ^ 2 + forward ^ 2
end

local function queueAsset(queue, known, retained, asset, limit)
    if asset and not known[asset] and retained.assets[asset] == nil and #queue < limit then
        known[asset] = true
        queue[#queue + 1] = asset
    end
end

local function prepareTextureQueues(state, scope)
    local terrain, tiles = state.terrain, {}
    local preloadPitch = max(MIN_PITCH, scope.pitch - PRELOAD_TILT_MARGIN)
    local radius = sqrt(orbitRadiusSquared(scope, terrain.lowest, terrain.highest, preloadPitch))
    local left, right = max(terrain.left, floor(scope.x - radius)), min(terrain.right - 1, floor(scope.x + radius))
    local top, bottom = max(terrain.top, floor(scope.y - radius)), min(terrain.bottom - 1, floor(scope.y + radius))
    for y = top, bottom do
        for x = left, right do
            local tile = terrain.tiles[y * WORLD_TILES + x]
            if tile then
                local dx = max(x - scope.x, scope.x - (x + 1), 0)
                local dy = max(y - scope.y, scope.y - (y + 1), 0)
                local distance = dx ^ 2 + dy ^ 2
                if distance <= orbitRadiusSquared(scope, tile.low, tile.high, preloadPitch) then
                    -- The extra radius covers tilt. First prepare the tiles
                    -- that may come into view at the opening elevation.
                    local nearby = distance <= orbitRadiusSquared(scope, tile.low, tile.high, scope.pitch)
                    tiles[#tiles + 1] = { tile = tile, distance = distance, nearby = nearby }
                end
            end
        end
    end
    table.sort(tiles, function(a, b)
        if a.nearby ~= b.nearby then return a.nearby end
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.tile.key < b.tile.key
    end)

    local terrainQueue, known = {}, {}
    local terrainRefs = state.retainedTiles
    local groundStart = state.highDetail and HIGH_GROUND_START_PIXELS_PER_YARD or GROUND_START_PIXELS_PER_YARD
    local cleanGround = terrain.hasCleanGround and state.objectsEnabled and scope.scale / TILE_YARDS > groundStart
    -- First request terrain that has never been displayed in this view.
    -- The overview can contain more images than the retention limit.
    for _, item in ipairs(tiles) do
        local tile = item.tile
        if item.nearby and not scope.seen[tile.fileID] then
            queueAsset(terrainQueue, known, terrainRefs, tile.fileID, RETAINED_TILE_LIMIT)
        end
    end
    if cleanGround then
        for _, item in ipairs(tiles) do
            if item.nearby then
                queueAsset(terrainQueue, known, terrainRefs, item.tile.groundID, RETAINED_TILE_LIMIT)
            end
        end
    end
    for _, item in ipairs(tiles) do
        queueAsset(terrainQueue, known, terrainRefs, item.tile.fileID, RETAINED_TILE_LIMIT)
    end

    local materialQueue, materialKnown = {}, {}
    local function addMaterial(asset, limit)
        if asset and terrainRefs.assets[asset] == nil and not known[asset] then
            queueAsset(materialQueue, materialKnown, state.retained, asset, limit)
        end
        return #materialQueue < limit
    end
    if ns.VisitTerrainDetailFiles and detailOpacity(state) >= 0.025 then
        local function addDetail(fileID)
            local localAsset = ns.bundledTerrainMaterials and ns.bundledTerrainMaterials[fileID] == true
                and DETAIL_TEXTURE_PATH .. fileID
            return addMaterial(localAsset or fileID, PRELOAD_DETAIL_LIMIT)
        end
        for _, item in ipairs(tiles) do
            if not item.nearby then break end
            local tile = item.tile
            local reach = sqrt(orbitRadiusSquared(scope, tile.low, tile.high, scope.pitch))
            local finished = ns.VisitTerrainDetailFiles(state.regionKey, tile.key,
                max(0, scope.x - tile.x - reach), max(0, scope.y - tile.y - reach),
                min(1, scope.x - tile.x + reach), min(1, scope.y - tile.y + reach), addDetail)
            if finished == false then break end
        end
    end
    if state.objectsEnabled and ns.VisitNearbySceneryMaterials then
        local limit = #materialQueue + PRELOAD_SCENERY_LIMIT
        ns.VisitNearbySceneryMaterials(state.scenery, state.regionKey, state.camera,
            state.highDetail, function(fileID, opaque)
                local asset = fileID
                if opaque and ns.sceneryOpaque and ns.sceneryOpaque[fileID] then
                    asset = SCENERY_TEXTURE_PATH .. fileID .. "o"
                elseif ns.sceneryMaterials and ns.sceneryMaterials[fileID] == 1 then
                    asset = SCENERY_TEXTURE_PATH .. fileID
                end
                return addMaterial(asset, limit)
            end)
    end
    scope.tileQueue, scope.materialQueue = terrainQueue, materialQueue
    scope.tileIndex, scope.materialIndex = 1, 1
    scope.seen = nil
end

local function warmTextureQueue(state, scope, retained, queue, cursor, batch, limit)
    local index = scope[cursor]
    local last = min(#queue, index + batch - 1)
    for current = index, last do
        if retained.count == limit then return end
        local asset = queue[current]
        if state.retained.assets[asset] == nil and state.retainedTiles.assets[asset] == nil then
            retainAsset(state, retained, asset)
        end
    end
    scope[cursor] = last + 1
    return last < #queue and retained.count < limit
end

local function warmTextures(state, scope)
    if scope.seen then
        prepareTextureQueues(state, scope)
    end
    if scope.tileQueue and not warmTextureQueue(state, scope, state.retainedTiles,
        scope.tileQueue, "tileIndex", PRELOAD_TILE_BATCH, RETAINED_TILE_LIMIT) then
        scope.tileQueue = nil
    end
    if scope.materialQueue and not warmTextureQueue(state, scope, state.retained,
        scope.materialQueue, "materialIndex", PRELOAD_MATERIAL_BATCH, RETAINED_ASSET_LIMIT) then
        scope.materialQueue = nil
    end
end

local function releaseHiddenMaterials(state)
    if not C_Timer or not C_Timer.After then
        return
    end
    local pending = {}
    state.releasePending = pending
    C_Timer.After(RELEASE_DELAY, function()
        if state.releasePending ~= pending or state.frame:IsVisible() then
            return
        end
        state.releasePending = nil
        releaseRetainedAssets(state)
        if ns.ReleaseCityView then
            ns.ReleaseCityView(state)
            state.dirty = true
        end
        for index, material in ipairs(state.materials) do
            if material.fileID then
                useSolidTexture(state.textures[index], material)
                state.dirty = true
            end
        end
    end)
end

local function drawFaces(state)
    local count = #state.faces
    local retained, terrainRefs, camera = state.retained, state.retainedTiles, state.camera
    local keepAssets = state.terrain and state.viewMode ~= "2d"
    local regionChanged = state.drawnRegion ~= state.regionKey or state.drawnTerrain ~= state.terrain
    state.drawnRegion, state.drawnTerrain = state.regionKey, state.terrain
    local scope = state.textureScope
    local horizontal, vertical
    if keepAssets then
        horizontal, vertical = camera.halfWidth / camera.scale, camera.halfHeight / camera.scale
    end
    if not keepAssets or regionChanged or not scope or scope.painted ~= state.paintedActive
        or scope.high ~= state.highDetail or scope.objects ~= state.objectsEnabled
        or scope.sceneryOptions ~= state.sceneryOptions
        or camera.span > scope.span * 2 or camera.span * 2 < scope.span
        or horizontal > scope.horizontal * 1.25 or vertical > scope.vertical * 1.25
        or camera.pitch < max(MIN_PITCH, scope.pitch - PRELOAD_TILT_MARGIN)
        or abs(camera.x - scope.x) > scope.span * 0.5 or abs(camera.y - scope.y) > scope.span * 0.5 then
        if scope then
            releaseRetainedAssets(state)
        end
        if keepAssets then
            scope = {
                span = camera.span, scale = camera.scale, pitch = camera.pitch, height = camera.height,
                x = camera.x, y = camera.y, horizontal = horizontal, vertical = vertical,
                painted = state.paintedActive, terrain = state.terrain, regionKey = state.regionKey,
                high = state.highDetail, objects = state.objectsEnabled, sceneryOptions = state.sceneryOptions,
                wide = #state.visibleTiles > RETAINED_TILE_LIMIT,
                seen = not state.paintedActive and {} or nil,
            }
            state.textureScope = scope
        end
    end
    local keepMaterials = keepAssets and state.hasExtraFaceAssets and retained.count < RETAINED_ASSET_LIMIT
    local keepTiles = keepAssets and not scope.wide and terrainRefs.count < INITIAL_TILE_LIMIT
    local seen = keepAssets and scope.seen
    local textures = state.textures
    for index, face in ipairs(state.faces) do
        local texture = textures[index] or getFaceTexture(state, index)
        applyFaceMaterial(state, index, texture, face)
        if keepMaterials or keepTiles or seen then
            local asset = state.materials[index].asset
            if asset and retained.assets[asset] == nil and terrainRefs.assets[asset] == nil then
                if not face.detail and not face.painted and (face.terrainTile or face.surface) then
                    if seen then seen[asset] = true end
                    if keepTiles then
                        retainAsset(state, terrainRefs, asset)
                        keepTiles = terrainRefs.count < INITIAL_TILE_LIMIT
                    end
                elseif keepMaterials then
                    retainAsset(state, retained, asset)
                    keepMaterials = retained.count < RETAINED_ASSET_LIMIT
                end
            end
        end
        local shape = face.partialShape or face.surface or face
        -- Corners 3 and 4 coincide to form one solid triangle. The API
        -- takes offsets from the corners of the anchored one-unit rectangle.
        texture:SetVertexOffset(1, shape.ax, shape.ay - 1)
        texture:SetVertexOffset(2, shape.bx, shape.by)
        texture:SetVertexOffset(3, shape.cx - 1, shape.cy - 1)
        texture:SetVertexOffset(4, shape.cx - 1, shape.cy)
        if index > state.visibleCount then
            texture:Show()
        end
    end
    for index = count + 1, state.visibleCount do
        state.textures[index]:Hide()
    end
    if regionChanged then
        for index = count + 1, #state.materials do
            local material = state.materials[index]
            if material.fileID then
                useSolidTexture(state.textures[index], material)
            end
        end
    end
    state.visibleCount = count
end

local function createDiamond(frame, layer, size, red, green, blue)
    local texture = frame:CreateTexture(nil, layer)
    texture:SetSize(size, size)
    texture:SetColorTexture(red, green, blue, 1)
    disableSnapping(texture)
    texture:SetVertexOffset(1, size / 2, 0)
    texture:SetVertexOffset(2, 0, size / 2)
    texture:SetVertexOffset(3, 0, -size / 2)
    texture:SetVertexOffset(4, -size / 2, 0)
    return texture
end

local function updateMarker(state)
    local marker, camera = state.marker, state.camera
    local height = state.terrain and state.markerX
        and getHeightAt(state.terrain, state.markerX, state.markerY, state.renderStep)
    if not height or not camera.scale then
        marker:Hide()
        return
    end
    local x, y = project(camera, state.markerX, state.markerY, height)
    if x < 8 or x > camera.halfWidth * 2 - 8 or y < 8 or y > camera.halfHeight * 2 - 8 then
        marker:Hide()
        return
    end
    if state.markerArrow and state.markerArrow.SetRotation then
        local angle = (state.markerFacing or 0) + (camera.yaw or 0)
        state.markerArrow:SetRotation(angle)
    end
    marker:SetPoint("CENTER", state.frame, "BOTTOMLEFT", x, y)
    marker:Show()
end

local function updateCompass(state)
    if not state.terrain then
        if state.compass then
            state.compass:Hide()
        end
        state.north:Hide()
        state.compassDot:Hide()
        return
    end
    local north, camera = state.north, state.camera
    if state.compass then
        state.compass:Show()
    end
    if state.compassNeedle and state.compassNeedle.SetRotation then
        state.compassNeedle:SetRotation(camera.yaw or 0)
    end
    local radius = state.compassHasArt and 16 or 15
    local x = -camera.sinYaw * radius
    local y = camera.cosYaw * radius
    north:SetPoint("CENTER", state.hud, "TOPRIGHT", -26 + x, -26 + y)
    north:Show()
    if not state.compassHasArt then
        state.compassDot:Show()
    else
        state.compassDot:Hide()
    end
end

local function refreshMesh(state, rotationOnly)
    local frame, camera = state.frame, state.camera
    local orbitPitch = rotationOnly and isOrbiting(state) and MIN_PITCH
    if not orbitPitch then
        state.scenery.orbitPlacements = nil
    end
    local width, height = frame:GetSize()
    if width < 2 or height < 2 then
        return
    end
    local shownCity = state.shownCity
    local rendered2D = false
    if state.terrain then
        camera.halfWidth, camera.halfHeight = width / 2, height / 2
        camera.scale = min(width, height * 1.65) / camera.span
        if ns.SnapCityView then
            ns.SnapCityView(state)
            local cityKey = state.cityLayer and state.cityLayer.key
            if rotationOnly and cityKey and cityKey == shownCity.key and not state.renderedWithPanBudget
                and camera.x == shownCity.x and camera.y == shownCity.y and camera.height == shownCity.height
                and (camera.yaw - shownCity.yaw) % (2 * math.pi) == 0 and camera.pitch == shownCity.pitch
                and width == shownCity.width and height == shownCity.frameHeight and camera.scale == shownCity.scale then
                -- Several tiny mouse movements may still fit the same baked
                -- direction. Keep accumulating them without repainting its mesh.
                updateMarker(state)
                return
            end
        end
        camera.sinYaw, camera.cosYaw = sin(camera.yaw), cos(camera.yaw)
        camera.sinPitch, camera.cosPitch = sin(camera.pitch), cos(camera.pitch)
        local usePainted2D = state.viewMode == "2d" and ns.RenderPainted2D ~= nil
        if usePainted2D and ns.RenderPainted2D(state) then
            rendered2D = true
            state.paintedActive = true
            state.renderedWithPanBudget = false
            for index = 1, #state.faces do
                state.faces[index] = nil
            end
        else
            if ns.HidePainted2D then
                ns.HidePainted2D(state)
            end
            updateMesh(state, orbitPitch)
        end
    else
        state.renderedWithPanBudget = false
        if ns.HidePainted2D then
            ns.HidePainted2D(state)
        end
        for index = 1, #state.faces do
            state.faces[index] = nil
        end
    end
    state.pickGridReady = false
    drawFaces(state)
    shownCity.key = nil
    if ns.DrawCityView then
        if state.terrain and not rendered2D and ns.DrawCityView(state) then
            shownCity.key = state.cityLayer.key
            shownCity.x, shownCity.y, shownCity.height = camera.x, camera.y, camera.height
            shownCity.yaw, shownCity.pitch = camera.yaw, camera.pitch
            shownCity.width, shownCity.frameHeight, shownCity.scale = width, height, camera.scale
        elseif not state.terrain or rendered2D then
            ns.ReleaseCityView(state)
        end
    end
    updateCompass(state)
    updateMarker(state)
    if frame.OnViewChanged then
        pcall(frame.OnViewChanged, frame)
    end
end

local function buildPickGrid(state)
    local grid, camera = state.pickGrid, state.camera
    for _, bin in pairs(grid) do
        bin.count = 0
    end

    local maxColumn = floor(camera.halfWidth * 2 / PICK_BIN_SIZE)
    local maxRow = floor(camera.halfHeight * 2 / PICK_BIN_SIZE)
    local stride = maxColumn + 1
    for _, face in ipairs(state.faces) do
        if not face.surface then
            local left = clamp(floor(face.left / PICK_BIN_SIZE), 0, maxColumn)
            local right = clamp(floor(face.right / PICK_BIN_SIZE), 0, maxColumn)
            local bottom = clamp(floor(face.bottom / PICK_BIN_SIZE), 0, maxRow)
            local top = clamp(floor(face.top / PICK_BIN_SIZE), 0, maxRow)
            for row = bottom, top do
                for column = left, right do
                    local key = row * stride + column
                    local bin = grid[key]
                    if not bin then
                        bin = { count = 0 }
                        grid[key] = bin
                    end
                    bin.count = bin.count + 1
                    bin[bin.count] = face
                end
            end
        end
    end
    state.pickStride = stride
    state.pickGridReady = true
end

local function heightUnderCursor(state, x, y, withScenery)
    if not state.pickGridReady then
        buildPickGrid(state)
    end
    local column, row = floor(x / PICK_BIN_SIZE), floor(y / PICK_BIN_SIZE)
    local bin = state.pickGrid[row * state.pickStride + column]
    if not bin then
        return
    end
    -- The foremost visible triangle comes last in paint order.
    for index = bin.count, 1, -1 do
        local face = bin[index]
        local solid = not face.modelColor or withScenery == true
            or (withScenery == "opaque" and (face.blendMode == "DISABLE" or not face.fileID))
        if solid and x >= face.left and x <= face.right
            and y >= face.bottom and y <= face.top then
            local abx, aby = face.bx - face.ax, face.by - face.ay
            local acx, acy = face.cx - face.ax, face.cy - face.ay
            local dx, dy = x - face.ax, y - face.ay
            local b = (dx * acy - dy * acx) / face.area
            local c = (abx * dy - aby * dx) / face.area
            if b >= -1e-6 and c >= -1e-6 and b + c <= 1 + 1e-6 then
                return face.az + b * (face.bz - face.az) + c * (face.cz - face.az)
            end
        end
    end
end

local function projectMapPoint(state, x, y, skipOcclusion, heightAboveGround, scenery, allowOffTerrain)
    local camera = state.camera
    if not state.terrain or not camera.scale or not finite(x) or not finite(y) then
        return
    end
    x, y = x * WORLD_TILES, y * WORLD_TILES
    local height = getHeightAt(state.terrain, x, y, state.renderStep)
    if not height then
        if not allowOffTerrain then
            return
        end
        height = 0
    end
    if finite(heightAboveGround) then
        height = height + heightAboveGround
    end
    local screenX, screenY = project(camera, x, y, height)
    if screenX < 0 or screenX > camera.halfWidth * 2 or screenY < 0 or screenY > camera.halfHeight * 2 then
        return
    end
    if skipOcclusion or allowOffTerrain or state.painted2DActive then
        return screenX, screenY
    end
    local visibleHeight = heightUnderCursor(state, screenX, screenY, scenery)
    if visibleHeight and visibleHeight <= height + 1 then
        return screenX, screenY
    end
end

local function pickMapPoint(state, screenX, screenY)
    local camera = state.camera
    if not state.terrain or not camera.scale or not finite(screenX) or not finite(screenY) then
        return
    end
    if screenX < 0 or screenX > camera.halfWidth * 2 or screenY < 0 or screenY > camera.halfHeight * 2 then
        return
    end
    local height = heightUnderCursor(state, screenX, screenY, false)
    local tileX, tileY = unproject(camera, screenX, screenY, height or camera.height or 0)
    if not finite(tileX) or not finite(tileY) then
        return
    end
    local gridX, gridY = tileX / WORLD_TILES, tileY / WORLD_TILES
    if gridX < 0 or gridX > 1 or gridY < 0 or gridY > 1 then
        return
    end
    local ground = height or getHeightAt(state.terrain, tileX, tileY, state.renderStep)
    return gridX, gridY, ground
end

local function clampCenter(camera, terrain)
    camera.x = clamp(camera.x, terrain.left - 0.5, terrain.right + 0.5)
    camera.y = clamp(camera.y, terrain.top - 0.5, terrain.bottom + 0.5)
end

local function cursorPosition(frame)
    local x, y = GetCursorPosition()
    local scale = frame:GetEffectiveScale()
    return x / scale - (frame:GetLeft() or 0), y / scale - (frame:GetBottom() or 0)
end

local function zoom(state, factor, cursorX, cursorY)
    if not state.terrain or not finite(factor) or factor <= 0 then
        return
    end
    local camera = state.camera
    local nextSpan = clamp(camera.span / factor, MIN_SPAN, MAX_SPAN)
    if nextSpan == camera.span then
        return
    end
    if cursorX and camera.scale then
        local height = heightUnderCursor(state, cursorX, cursorY, true) or camera.height or 0
        local oldX, oldY = unproject(camera, cursorX, cursorY, height)
        camera.scale = camera.scale * camera.span / nextSpan
        local newX, newY = unproject(camera, cursorX, cursorY, height)
        camera.x, camera.y = camera.x + oldX - newX, camera.y + oldY - newY
        clampCenter(camera, state.terrain)
    end
    camera.span = nextSpan
    state.dirty = true
end

local function finishDrag(state)
    state.drag = nil
    state.cityTurn = nil
    state.scenery.orbitPlacements = nil
    if state.renderedWithPanBudget then
        state.dirty = true
    end
end

local function trackDrag(state)
    if not state.drag then
        return
    end
    local frame, camera = state.frame, state.camera
    if not IsMouseButtonDown(state.drag) then
        finishDrag(state)
        return
    end
    local mouseX, mouseY = cursorPosition(frame)
    local dx, dy = mouseX - state.mouseX, mouseY - state.mouseY
    state.mouseX, state.mouseY = mouseX, mouseY
    if dx == 0 and dy == 0 then
        return
    end
    if isOrbiting(state) then
        frame:Rotate(-dx * 0.008, dy * 0.007)
    elseif camera.scale then
        local right = dx / camera.scale
        local forward = dy / (camera.scale * camera.sinPitch)
        camera.x = camera.x - right * camera.cosYaw - forward * camera.sinYaw
        camera.y = camera.y - right * camera.sinYaw + forward * camera.cosYaw
        clampCenter(camera, state.terrain)
        state.dirty = true
    end
end

function ns.CreateViewer(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetClipsChildren(true)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)

    local background = frame:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(BACKGROUND_RED, BACKGROUND_GREEN, BACKGROUND_BLUE, 1)

    local hud = CreateFrame("Frame", nil, frame)
    hud:SetAllPoints()
    -- City images go above every frame that can hold faces, and the HUD above them.
    local cityLevel = frame:GetFrameLevel() + HIGH_VIEW_MAX_FACES / FACES_PER_FRAME + 1
    hud:SetFrameLevel(cityLevel + 1)
    -- Panels on the map must stay above every frame that can hold faces.
    frame.overlayLevel = hud:GetFrameLevel() + 10

    local compass = CreateFrame("Button", "WorldTerrainCompass", hud)
    compass:SetSize(44, 44)
    compass:SetPoint("CENTER", hud, "TOPRIGHT", -26, -26)
    if compass.RegisterForClicks then
        compass:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    local compassRing = compass:CreateTexture(nil, "ARTWORK")
    compassRing:SetAllPoints()
    local compassHasArt = compassRing:SetTexture(MEDIA_PATH .. "compass_ring.tga") ~= false
    local compassNeedle = compass:CreateTexture(nil, "OVERLAY")
    compassNeedle:SetSize(38, 38)
    compassNeedle:SetPoint("CENTER")
    if compassHasArt then
        compassHasArt = compassNeedle:SetTexture(MEDIA_PATH .. "compass_needle.tga") ~= false
    end
    if not compassHasArt then
        compassRing:Hide()
        compassNeedle:Hide()
    end

    local north = hud:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    north:SetText("N")
    north:SetTextColor(0.96, 0.88, 0.62)
    local compassDot = createDiamond(hud, "ARTWORK", 7, 0.73, 0.66, 0.48)
    compassDot:SetPoint("CENTER", hud, "TOPRIGHT", -26, -26)
    if compassHasArt then
        compassDot:Hide()
    end

    local marker = CreateFrame("Frame", nil, hud)
    marker:SetSize(20, 20)
    local markerArrow = marker:CreateTexture(nil, "OVERLAY")
    markerArrow:SetAllPoints()
    local markerHasArt = markerArrow:SetTexture(MEDIA_PATH .. "player_arrow.tga") ~= false
    if not markerHasArt then
        markerArrow:Hide()
        markerArrow = nil
        createDiamond(marker, "ARTWORK", 16, 0.07, 0.10, 0.11):SetPoint("CENTER")
        createDiamond(marker, "OVERLAY", 11, 1, 0.85, 0.40):SetPoint("CENTER")
    end
    marker:Hide()

    local state = {
        frame = frame,
        hud = hud,
        cityLevel = cityLevel,
        compass = compass,
        compassNeedle = compassNeedle,
        compassHasArt = compassHasArt,
        north = north,
        compassDot = compassDot,
        marker = marker,
        markerArrow = markerArrow,
        viewMode = "3d",
        saved3DYaw = 0,
        saved3DPitch = DEFAULT_PITCH,
        camera = {},
        shownCity = {},
        faces = {},
        facePool = {},
        faceDepthKeys = {},
        sharedDepthFaces = {},
        upperRow = {},
        visibleTiles = {},
        lowerRow = {},
        textures = {},
        materials = {},
        retained = { assets = {}, textures = {}, count = 0 },
        retainedTiles = { assets = {}, textures = {}, count = 0 },
        unavailableTextures = {},
        unavailableModelTextures = {},
        unavailableDetailTextures = {},
        unavailableLocalDetail = {},
        unavailableLocalScenery = {},
        unavailableNativeScenery = {},
        unavailableOpaqueScenery = {},
        layers = {},
        pickGrid = {},
        visibleCount = 0,
        elapsed = 0,
        dirty = true,
        terrainCache = {},
        objectsEnabled = true,
        highDetail = false,
        sceneryOptions = { amount = "high", priority = "value", stumps = false },
        mapStyle = "satellite",
        paintedActive = false,
        scenery = { candidates = {}, candidatePool = {}, points = {} },
        groundFootprints = {},
        groundWeights = {},
        affectedGroundFaces = {},
        groundVertices = { {}, {}, {}, {} },
        reliefTiles = {},
        reliefKeys = {},
        reliefCursor = 1,
    }
    if type(CreateColor) == "function" then
        state.reliefColorLeft = CreateColor(1, 1, 1, 1)
        state.reliefColorRight = CreateColor(1, 1, 1, 1)
    end

    state.putObjectFace = function(count, a, b, c, fileID, color, light, blendMode)
        local added = placeFace(state.faces, state.facePool, state.terrainFaceCount + count,
            state.camera, a, b, c, nil, nil, fileID, color, light, blendMode)
        return added - state.terrainFaceCount
    end
    state.putFootprint = function(left, top, right, bottom)
        addFootprint(state, left, top, right, bottom)
    end
    state.adjustSceneryHeight = function(x, y, height)
        local terrain, step = state.terrain, state.renderStep
        if not terrain or not step or step <= 1 or step > terrain.intervals then
            return 0
        end
        local exact = getHeightAt(terrain, x, y, 1)
        if not exact or abs(height - exact) > GROUND_SNAP_LIMIT then
            return 0
        end
        local coarse = getHeightAt(terrain, x, y, step)
        if not coarse then
            return 0
        end
        return coarse - exact
    end

    function frame:ResetView()
        if not state.terrain then
            return
        end
        local terrain, camera = state.terrain, state.camera
        local bounds = terrain.viewBounds
        camera.x = state.focusX or (bounds[1] + bounds[3]) / 2
        camera.y = state.focusY or (bounds[2] + bounds[4]) / 2
        clampCenter(camera, terrain)
        if state.focusX or state.focusY or state.focusSpan then
            camera.height = getHeightAt(terrain, camera.x, camera.y) or 0
        else
            camera.height = terrain.overviewHeight
        end
        camera.yaw = 0
        camera.pitch = state.viewMode == "2d" and MAX_PITCH or DEFAULT_PITCH
        local width, height = self:GetSize()
        local aspect = height > 0 and min(width / height, 1.65) or 1.65
        local overview = 1.10 * max(bounds[3] - bounds[1], terrain.overviewExtentY * aspect)
        camera.span = clamp(state.focusSpan or overview, MIN_SPAN, MAX_SPAN)
        camera.scale = nil
        state.wheelFactor = nil
        state.dirty = true
    end

    function frame:GetViewMode()
        return state.viewMode
    end

    function frame:SetViewMode(mode)
        local normalized = mode == "2d" and "2d" or "3d"
        if state.viewMode == normalized then
            return normalized
        end
        local camera = state.camera
        if normalized == "2d" then
            if state.terrain then
                -- Keep the place in the middle of the tilted view, which can
                -- be higher or lower than the camera's reference height.
                if camera.scale and not state.dirty then
                    local height = heightUnderCursor(state, camera.halfWidth, camera.halfHeight, true)
                    if height then
                        camera.x, camera.y = unproject(camera, camera.halfWidth, camera.halfHeight, height)
                        camera.height = height
                        clampCenter(camera, state.terrain)
                    end
                end
                state.flatX, state.flatY = camera.x, camera.y
                state.saved3DYaw = camera.yaw or 0
                state.saved3DPitch = camera.pitch or DEFAULT_PITCH
                camera.yaw = 0
                camera.pitch = MAX_PITCH
                state.dirty = true
            end
        else
            if state.terrain then
                if camera.x ~= state.flatX or camera.y ~= state.flatY then
                    camera.height = getHeightAt(state.terrain, camera.x, camera.y) or camera.height
                end
                camera.yaw = state.saved3DYaw or 0
                local pitch = state.saved3DPitch or DEFAULT_PITCH
                if pitch >= MAX_PITCH - 0.05 then
                    pitch = DEFAULT_PITCH
                end
                camera.pitch = clamp(pitch, MIN_PITCH, MAX_PITCH)
                state.dirty = true
            end
        end
        state.viewMode = normalized
        if self.OnViewModeChanged then
            self:OnViewModeChanged(normalized)
        end
        return normalized
    end

    function frame:AlignNorth()
        if state.terrain and state.camera.yaw ~= 0 then
            state.camera.yaw = 0
            state.dirty = true
        end
    end

    function frame:SetTerrain(key, x, y, span)
        local entry = type(ns.terrain) == "table" and ns.terrain[key]
        local terrain
        if entry then
            local cached = state.terrainCache[key]
            if not cached or cached.entry ~= entry or cached.samples ~= ns.samples then
                cached = { entry = entry, samples = ns.samples, terrain = prepareTerrain(entry, ns.samples) }
                state.terrainCache[key] = cached
            end
            terrain = cached.terrain
        end

        local focusX = finite(x) and clamp(x, 0, 1) * WORLD_TILES or nil
        local focusY = finite(y) and clamp(y, 0, 1) * WORLD_TILES or nil
        local focusSpan = finite(span) and span > 0 and span or nil
        if terrain and state.terrain == terrain and state.focusX == focusX
            and state.focusY == focusY and state.focusSpan == focusSpan then
            return true
        end
        if terrain ~= state.terrain then
            state.markerX, state.markerY, state.markerFacing = nil, nil, nil
        end
        state.drag = nil
        state.terrain = terrain
        state.regionKey = terrain and key or nil
        state.focusX, state.focusY, state.focusSpan = focusX, focusY, focusSpan
        state.dirty = true
        self:ResetView()
        return terrain ~= nil
    end

    function frame:SetMarker(x, y, facing)
        local markerX, markerY
        if finite(x) and finite(y) and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            markerX, markerY = x * WORLD_TILES, y * WORLD_TILES
        end
        local markerFacing = finite(facing) and facing or nil
        if state.markerX == markerX and state.markerY == markerY and state.markerFacing == markerFacing then
            return
        end
        state.markerX, state.markerY, state.markerFacing = markerX, markerY, markerFacing
        if not state.dirty and self:IsVisible() then
            updateMarker(state)
        end
    end

    function frame:SetObjectsEnabled(enabled)
        enabled = enabled == true
        if state.objectsEnabled ~= enabled then
            state.objectsEnabled = enabled
            state.dirty = true
        end
    end

    function frame:Redraw()
        state.dirty = true
    end

    function frame:SetHighDetail(enabled)
        enabled = enabled == true
        if state.highDetail ~= enabled then
            state.highDetail = enabled
            state.dirty = true
        end
    end

    function frame:IsHighDetail()
        return state.highDetail == true
    end

    -- Graphics options: object amount preset, building priority and
    -- vegetation stumps. Missing or unknown values use the defaults.
    function frame:SetSceneryOptions(options)
        options = type(options) == "table" and options or {}
        local amount = options.amount
        if amount ~= "low" and amount ~= "medium" and amount ~= "ultra" then
            amount = "high"
        end
        local priority = options.priority == "distance" and "distance" or "value"
        local stumps = options.stumps == true
        local current = state.sceneryOptions
        if current.amount ~= amount or current.priority ~= priority or current.stumps ~= stumps then
            -- A new table also tells the texture preloader to start over.
            state.sceneryOptions = { amount = amount, priority = priority, stumps = stumps }
            state.dirty = true
        end
    end

    function frame:GetSceneryOptions()
        local current = state.sceneryOptions
        return { amount = current.amount, priority = current.priority, stumps = current.stumps }
    end

    function frame:SetMapStyle(style)
        local normalized = (style == "painted" or style == "auto") and style or "satellite"
        if state.mapStyle ~= normalized then
            state.mapStyle = normalized
            state.dirty = true
        end
        return normalized
    end

    function frame:GetMapStyle()
        return state.mapStyle
    end

    function frame:IsPaintedMapActive()
        return state.paintedActive == true
    end

    function frame:ProjectMapPoint(x, y, skipOcclusion, heightAboveGround)
        return projectMapPoint(state, x, y, skipOcclusion, heightAboveGround)
    end

    function frame:ProjectWorldPoint(x, y, heightAboveGround)
        return projectMapPoint(state, x, y, true, heightAboveGround, nil, true)
    end

    function frame:ProjectNPCPoint(x, y, heightAboveGround)
        return projectMapPoint(state, x, y, false, heightAboveGround, "opaque")
    end

    function frame:PickMapPoint(screenX, screenY)
        return pickMapPoint(state, screenX, screenY)
    end

    function frame:GetCursorMapPoint()
        if not self:IsVisible() then
            return
        end
        local mouseX, mouseY = cursorPosition(self)
        return pickMapPoint(state, mouseX, mouseY)
    end

    function frame:GetViewSpan()
        return state.terrain and state.camera.span
    end

    function frame:GetCameraOrientation()
        local camera = state.camera
        if state.terrain and camera.scale and not state.dirty then
            return camera.yaw, camera.pitch, camera.scale / TILE_YARDS
        end
    end

    function frame:GetViewCenter()
        if state.terrain then
            return state.camera.x / WORLD_TILES, state.camera.y / WORLD_TILES
        end
    end

    function frame:FocusMapPoint(x, y, span)
        if not state.terrain or not finite(x) or not finite(y) or not finite(span)
            or x < 0 or x > 1 or y < 0 or y > 1 or span <= 0 then
            return false
        end
        x, y = x * WORLD_TILES, y * WORLD_TILES
        local height = getHeightAt(state.terrain, x, y)
        if height == nil then
            return false
        end
        local camera = state.camera
        camera.x, camera.y, camera.height = x, y, height
        camera.span = clamp(span, MIN_SPAN, MAX_SPAN)
        camera.scale, state.wheelFactor, state.drag = nil, nil, nil
        state.dirty = true
        return true
    end

    function frame:GetVisibleTerrainBounds()
        if state.terrain and state.camera.scale and (#state.faces > 0 or state.painted2DActive) then
            return state.visibleLeft / WORLD_TILES, state.visibleTop / WORLD_TILES,
                state.visibleRight / WORLD_TILES, state.visibleBottom / WORLD_TILES
        end
    end

    function frame:GetAnnotationLayer()
        return state.hud
    end

    function frame:Rotate(yawDelta, pitchDelta)
        if state.terrain and finite(yawDelta) and finite(pitchDelta) then
            local camera = state.camera
            local yaw = (camera.yaw + yawDelta) % (2 * math.pi)
            local pitch = clamp(camera.pitch + pitchDelta, MIN_PITCH, MAX_PITCH)
            if camera.yaw ~= yaw or camera.pitch ~= pitch then
                camera.yaw, camera.pitch = yaw, pitch
                state.dirty = state.dirty or "rotation"
            end
        end
    end

    function frame:Zoom(factor)
        zoom(state, factor)
    end

    compass:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            frame:SetViewMode(state.viewMode == "2d" and "3d" or "2d")
        else
            frame:AlignNorth()
        end
    end)
    compass:SetScript("OnEnter", function(self)
        if GameTooltip and frame.GetCompassTooltip then
            local tip = frame:GetCompassTooltip()
            if tip then
                GameTooltip:SetOwner(self, "ANCHOR_LEFT")
                GameTooltip:SetText(tip, 1, 0.94, 0.82, 1, true)
                GameTooltip:Show()
            end
        end
    end)
    compass:SetScript("OnLeave", function(self)
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)

    frame:SetScript("OnMouseDown", function(self, button)
        if state.terrain and (button == "LeftButton" or button == "RightButton" or button == "MiddleButton") then
            state.drag = button
            state.mouseX, state.mouseY = cursorPosition(self)
        end
    end)
    frame:SetScript("OnMouseUp", function(_, button)
        if state.drag == button then
            finishDrag(state)
        end
    end)
    frame:SetScript("OnMouseWheel", function(self, delta)
        if delta ~= 0 then
            -- Process at most one redraw for a burst of wheel events.
            state.wheelFactor = clamp((state.wheelFactor or 1) * 1.31 ^ delta, 0.001, 1000)
            state.wheelX, state.wheelY = cursorPosition(self)
        end
    end)
    frame:SetScript("OnUpdate", function(_, elapsed)
        state.elapsed = state.elapsed + elapsed
        trackDrag(state)
        if state.wheelFactor then
            if state.dirty then
                zoom(state, state.wheelFactor)
            else
                zoom(state, state.wheelFactor, state.wheelX, state.wheelY)
            end
            state.wheelFactor = nil
        end
        if state.dirty and (not state.drag or state.elapsed >= DRAG_INTERVAL) then
            local rotationOnly = state.dirty == "rotation"
            state.dirty, state.elapsed = false, 0
            refreshMesh(state, rotationOnly)
        end
        local textureScope = state.textureScope
        if textureScope and (textureScope.seen or textureScope.tileQueue or textureScope.materialQueue)
            and textureScope.terrain == state.terrain and textureScope.regionKey == state.regionKey
            and state.viewMode ~= "2d" and not state.renderedWithPanBudget and frame:IsVisible() then
            warmTextures(state, textureScope)
        end
    end)
    frame:SetScript("OnHide", function()
        finishDrag(state)
        state.wheelFactor = nil
        releaseHiddenMaterials(state)
    end)
    frame:SetScript("OnShow", function()
        state.releasePending = nil
    end)
    frame:SetScript("OnSizeChanged", function()
        state.dirty = true
    end)

    return frame
end
