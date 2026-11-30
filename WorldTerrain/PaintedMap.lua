local _, ns = ...

local WORLD_TILES = 64
local TILE_YARDS = 1600 / 3
local ORIGIN_YARDS = WORLD_TILES * TILE_YARDS / 2
local CONTINENT_SPAN = 20
local CITY_SPAN = 4.5
local FOCUS_ZONE_SPAN = 7

local ceil, floor, min, max, abs = math.ceil, math.floor, math.min, math.max, math.abs

local function plain(value)
    return not issecretvalue or not issecretvalue(value)
end

local function finite(value)
    return plain(value) and type(value) == "number" and value == value and abs(value) < math.huge
end

local function clamp(value, low, high)
    return max(low, min(high, value))
end

local function worldGridBounds(region)
    local bounds = region and region.worldBounds
    if type(bounds) == "table" then
        return bounds.left or ORIGIN_YARDS, bounds.top or ORIGIN_YARDS,
            bounds.right or -ORIGIN_YARDS, bounds.bottom or -ORIGIN_YARDS
    end
    return ORIGIN_YARDS, ORIGIN_YARDS, -ORIGIN_YARDS, -ORIGIN_YARDS
end

local function worldPoint(mapID, u, v)
    if not C_Map or not C_Map.GetWorldPosFromMapPos or type(CreateVector2D) ~= "function" then
        return
    end
    local continentID, vec = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(u, v))
    if not finite(continentID) or not plain(vec) or not vec or not vec.GetXY then
        return
    end
    local north, west = vec:GetXY()
    if finite(north) and finite(west) then
        return continentID, west, north
    end
end

local function buildMapEntry(region, mapID, left, top, right, bottom)
    if not finite(mapID) or not C_Map or not C_Map.GetMapArtLayers or not C_Map.GetMapArtLayerTextures then
        return nil
    end
    local c0, west0, north0 = worldPoint(mapID, 0, 0)
    local c1, west1, north1 = worldPoint(mapID, 1, 1)
    if not c0 or c0 ~= region.continentID or c1 ~= region.continentID then
        return nil
    end
    local gx0 = (west0 - left) / (right - left) * WORLD_TILES
    local gy0 = (north0 - top) / (bottom - top) * WORLD_TILES
    local gx1 = (west1 - left) / (right - left) * WORLD_TILES
    local gy1 = (north1 - top) / (bottom - top) * WORLD_TILES
    if gx1 <= gx0 + 0.05 or gy1 <= gy0 + 0.05 then
        return nil
    end

    local layers = C_Map.GetMapArtLayers(mapID)
    local layer = plain(layers) and type(layers) == "table" and layers[1]
    if not layer or not plain(layer) or not finite(layer.layerWidth) or not finite(layer.layerHeight)
        or not finite(layer.tileWidth) or not finite(layer.tileHeight)
        or layer.layerWidth <= 0 or layer.layerHeight <= 0 or layer.tileWidth <= 0 or layer.tileHeight <= 0 then
        return nil
    end
    local textures = C_Map.GetMapArtLayerTextures(mapID, 1)
    if not plain(textures) or type(textures) ~= "table" or #textures == 0 then
        return nil
    end

    local cols = ceil(layer.layerWidth / layer.tileWidth)
    local rows = ceil(layer.layerHeight / layer.tileHeight)
    if #textures < cols * rows then
        return nil
    end

    local w, h = gx1 - gx0, gy1 - gy0
    local area = w * h
    local zoneMeta = ns.zoneData and ns.zoneData.zones and ns.zoneData.zones[mapID]
    local isContinent = mapID == region.uiMapID
    local isCity = not isContinent and ((zoneMeta and zoneMeta.city == true) or area < 12)
    local padX = isCity and (w * 0.055) or 0
    local padY = isCity and (h * 0.055) or 0

    return {
        mapID = mapID,
        x0 = gx0, y0 = gy0, x1 = gx1, y1 = gy1,
        w = w, h = h,
        cx = (gx0 + gx1) * 0.5, cy = (gy0 + gy1) * 0.5,
        area = area,
        isCity = isCity,
        isContinent = isContinent,
        innerX0 = gx0 + padX, innerY0 = gy0 + padY,
        innerX1 = gx1 - padX, innerY1 = gy1 - padY,
        layerWidth = layer.layerWidth,
        layerHeight = layer.layerHeight,
        tileWidth = layer.tileWidth,
        tileHeight = layer.tileHeight,
        cols = cols,
        rows = rows,
        textures = textures,
    }
end

local function sortByArea(a, b)
    if a.area == b.area then
        return a.mapID < b.mapID
    end
    return a.area < b.area
end

local function buildAtlas(regionKey, region)
    if not region or not finite(region.continentID)
        or not C_Map or not C_Map.GetMapArtLayerTextures or not C_Map.GetMapArtLayers then
        return false
    end

    local seen = {}
    local ids = {}
    local function addID(id)
        if finite(id) and id > 0 and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end

    addID(region.uiMapID)
    for _, zone in ipairs(region.zones or {}) do
        addID(zone[1])
    end
    if finite(region.uiMapID) and C_Map.GetMapChildrenInfo then
        local children = C_Map.GetMapChildrenInfo(region.uiMapID, nil, true)
        if plain(children) and type(children) == "table" then
            for _, info in ipairs(children) do
                if plain(info) and type(info) == "table" then
                    addID(info.mapID)
                end
            end
        end
    end
    if ns.zoneData and ns.zoneData.zones then
        for mapID, meta in pairs(ns.zoneData.zones) do
            if meta.continent == region.continentID then
                addID(mapID)
            end
        end
    end

    local left, top, right, bottom = worldGridBounds(region)
    local cities, zones = {}, {}
    local continent
    for _, mapID in ipairs(ids) do
        local entry = buildMapEntry(region, mapID, left, top, right, bottom)
        if entry then
            if entry.isContinent then
                continent = entry
            elseif entry.isCity then
                cities[#cities + 1] = entry
            else
                zones[#zones + 1] = entry
            end
        end
    end

    if not continent and #zones == 0 and #cities == 0 then
        return false
    end
    table.sort(cities, sortByArea)
    table.sort(zones, sortByArea)
    return {
        key = regionKey,
        continent = continent,
        cities = cities,
        zones = zones,
    }
end

local function getAtlas(state)
    local key = state.regionKey
    if not key then
        return nil
    end
    local cache = state.paintedCache
    if not cache then
        cache = {}
        state.paintedCache = cache
    end
    local atlas = cache[key]
    if atlas == nil then
        local region = ns.terrain and ns.terrain[key]
        atlas = buildAtlas(key, region)
        cache[key] = atlas
    end
    return atlas or nil
end

local function contains(entry, x, y, useInner)
    if useInner then
        return x >= entry.innerX0 and x <= entry.innerX1 and y >= entry.innerY0 and y <= entry.innerY1
    end
    return x >= entry.x0 and x <= entry.x1 and y >= entry.y0 and y <= entry.y1
end

local function pickEntry(atlas, wx, wy, span, focusZone)
    if span >= CONTINENT_SPAN then
        if atlas.continent and contains(atlas.continent, wx, wy, false) then
            return atlas.continent
        end
        return nil
    end

    if span <= CITY_SPAN then
        for _, city in ipairs(atlas.cities) do
            if contains(city, wx, wy, true) then
                return city
            end
        end
    end

    local best, bestScore
    for _, zone in ipairs(atlas.zones) do
        if contains(zone, wx, wy, false) then
            local dx = (wx - zone.cx) / zone.w
            local dy = (wy - zone.cy) / zone.h
            local score = dx * dx + dy * dy
            if zone == focusZone and span < FOCUS_ZONE_SPAN then
                score = score * 0.65
            end
            if not best or score < bestScore then
                best, bestScore = zone, score
            end
        end
    end
    if best then
        return best
    end

    if atlas.continent and contains(atlas.continent, wx, wy, false) then
        return atlas.continent
    end
end

local function findFocusZone(atlas, cx, cy)
    local best, bestScore
    for _, zone in ipairs(atlas.zones) do
        if contains(zone, cx, cy, false) then
            local dx = (cx - zone.cx) / zone.w
            local dy = (cy - zone.cy) / zone.h
            local score = dx * dx + dy * dy
            if not best or score < bestScore then
                best, bestScore = zone, score
            end
        end
    end
    return best
end

-- Clip a polygon (list of {x, y, z, px, py}) against a half-plane on axis ("px" or "py").
local function clipPoly(poly, axis, limit, keepLess)
    local out = {}
    local n = #poly
    if n == 0 then
        return out
    end
    local prev = poly[n]
    local prevIn = keepLess and (prev[axis] <= limit) or (prev[axis] >= limit)
    for i = 1, n do
        local curr = poly[i]
        local currIn = keepLess and (curr[axis] <= limit) or (curr[axis] >= limit)
        if currIn ~= prevIn then
            local denom = curr[axis] - prev[axis]
            local t = abs(denom) > 1e-8 and clamp((limit - prev[axis]) / denom, 0, 1) or 0.5
            out[#out + 1] = {
                x = prev.x + (curr.x - prev.x) * t,
                y = prev.y + (curr.y - prev.y) * t,
                z = prev.z + (curr.z - prev.z) * t,
                px = prev.px + (curr.px - prev.px) * t,
                py = prev.py + (curr.py - prev.py) * t,
            }
        end
        if currIn then
            out[#out + 1] = curr
        end
        prev, prevIn = curr, currIn
    end
    return out
end

local function writePaintedFace(target, source, pA, pB, pC, texID, col, row, tw, th, index)
    local area = (pB.x - pA.x) * (pC.y - pA.y) - (pB.y - pA.y) * (pC.x - pA.x)
    if area <= 0.01 then
        return false
    end
    target.ax, target.ay, target.az = pA.x, pA.y, pA.z
    target.bx, target.by, target.bz = pB.x, pB.y, pB.z
    target.cx, target.cy, target.cz = pC.x, pC.y, pC.z
    target.au = clamp((pA.px - col * tw) / tw, 0, 1)
    target.av = clamp((pA.py - row * th) / th, 0, 1)
    target.bu = clamp((pB.px - col * tw) / tw, 0, 1)
    target.bv = clamp((pB.py - row * th) / th, 0, 1)
    target.cu = clamp((pC.px - col * tw) / tw, 0, 1)
    target.cv = clamp((pC.py - row * th) / th, 0, 1)
    target.left = min(pA.x, pB.x, pC.x)
    target.right = max(pA.x, pB.x, pC.x)
    target.bottom = min(pA.y, pB.y, pC.y)
    target.top = max(pA.y, pB.y, pC.y)
    target.area = area
    target.fallbackFileID = source.fileID
    target.fileID = texID
    target.painted = true
    if target ~= source then
        target.terrainTile = source.terrainTile
        target.surface, target.detail, target.modelColor, target.blendMode = nil, nil, nil, nil
        target.opacity, target.opacityRight, target.partialShape = nil, nil, nil
        target.detailLayer, target.detailStrength = nil, nil
        target.reliefLeft, target.reliefRight = source.reliefLeft, source.reliefRight
        target.depth = source.depth
        target.height = (pA.z + pB.z + pC.z) / 3
        target.light = source.light
        target.index = index
    end
    return true
end

function ns.HasPaintedMap(state)
    return getAtlas(state) ~= nil
end

local ZONE_DETAIL_SPAN = 16
-- Enlarged drawings turn blurry long before the 512-texel aerial tiles do.
local ZONE_ART_PIXELS = 200

local function nextPow2(n, minimum)
    local p = minimum or 16
    while p < n and p < 256 do
        p = p * 2
    end
    return p
end

local function ensure2DHost(state)
    if state.painted2DHost then
        return state.painted2DHost
    end
    local host = CreateFrame("Frame", nil, state.frame)
    host:SetAllPoints()
    if host.EnableMouse then
        host:EnableMouse(false)
    end
    if host.EnableMouseWheel then
        host:EnableMouseWheel(false)
    end
    if host.SetClipsChildren then
        host:SetClipsChildren(true)
    end
    if host.SetFrameLevel and state.frame.GetFrameLevel then
        host:SetFrameLevel(state.frame:GetFrameLevel() + 1)
    end
    state.painted2DHost = host
    state.painted2DPool = {}
    state.painted2DVisible = 0
    return host
end

local function acquire2DQuad(state, index, layer, sublevel)
    local host = ensure2DHost(state)
    local pool = state.painted2DPool
    local entry = pool[index]
    if not entry then
        local tex = host:CreateTexture(nil, layer or "ARTWORK", nil, sublevel or 0)
        if tex.SetSnapToPixelGrid then
            tex:SetSnapToPixelGrid(false)
        end
        if tex.SetTexelSnappingBias then
            tex:SetTexelSnappingBias(0)
        end
        entry = { tex = tex, layer = layer, sublevel = sublevel }
        pool[index] = entry
    else
        if (entry.layer ~= layer or entry.sublevel ~= sublevel) and entry.tex.SetDrawLayer then
            entry.tex:SetDrawLayer(layer or "ARTWORK", sublevel or 0)
            entry.layer, entry.sublevel = layer, sublevel
        end
    end
    return entry
end

local function bind2DTexture(entry, fileID, blendMode, u1, v1)
    local tex = entry.tex
    if entry.fileID ~= fileID then
        local ok, loaded
        if tex.SetTexture then
            ok, loaded = pcall(tex.SetTexture, tex, fileID, "CLAMP", "CLAMP", "LINEAR")
            if not ok or loaded == false then
                loaded = tex:SetTexture(fileID)
            end
        end
        if loaded == false then
            return false
        end
        entry.fileID = fileID
    end
    if entry.blendMode ~= blendMode and tex.SetBlendMode then
        tex:SetBlendMode(blendMode)
        entry.blendMode = blendMode
    end
    if entry.u1 ~= u1 or entry.v1 ~= v1 then
        tex:SetTexCoord(0, u1, 0, v1)
        entry.u1, entry.v1 = u1, v1
    end
    if entry.colorSet ~= true and tex.SetVertexColor then
        tex:SetVertexColor(1, 1, 1, 1)
        entry.colorSet = true
    end
    return true
end

local function entryIntersects(entry, left, top, right, bottom)
    return entry.x1 >= left and entry.x0 <= right and entry.y1 >= top and entry.y0 <= bottom
end

local UNDERGROUND_CITY_MAPS = {
    [1455] = true, -- Ironforge
    [1458] = true, -- Undercity
}

local function drawTerrainTiles2D(state, host, camera, viewW, viewH, left, top, right, bottom, used, maxQuads)
    local terrain = state.terrain
    if not terrain or type(terrain.tiles) ~= "table" then
        return used
    end
    local scale = camera.scale
    local halfW, halfH = camera.halfWidth, camera.halfHeight
    local camX, camY = camera.x, camera.y
    local minX = max(0, floor(left))
    local maxX = min(WORLD_TILES - 1, floor(right))
    local minY = max(0, floor(top))
    local maxY = min(WORLD_TILES - 1, floor(bottom))
    for ty = minY, maxY do
        local rowOff = ty * WORLD_TILES
        local qTop = halfH - (ty - camY) * scale
        local qBottom = halfH - (ty + 1 - camY) * scale
        local h = qTop - qBottom
        if qTop >= -1 and qBottom <= viewH + 1 and h >= 0.5 then
            for tx = minX, maxX do
                if used >= maxQuads then
                    return used
                end
                local tile = terrain.tiles[rowOff + tx]
                local fileID = tile and tile.fileID
                if finite(fileID) and fileID > 0 then
                    local qLeft = halfW + (tx - camX) * scale
                    local qRight = halfW + (tx + 1 - camX) * scale
                    local w = qRight - qLeft
                    if qRight >= -1 and qLeft <= viewW + 1 and w >= 0.5 then
                        used = used + 1
                        local slot = acquire2DQuad(state, used, "BACKGROUND", -4)
                        if bind2DTexture(slot, fileID, "DISABLE", 1, 1) then
                            local tex = slot.tex
                            tex:ClearAllPoints()
                            tex:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", qLeft, qBottom)
                            tex:SetSize(w, h)
                            tex:Show()
                        else
                            used = used - 1
                        end
                    end
                end
            end
        end
    end
    return used
end

-- The local build lists every overlay piece of a zone, so the complete map is
-- shown. Without that list, use the pieces this character has explored.
local function zoneOverlays(entry)
    local bundled = ns.mapOverlays and ns.mapOverlays[entry.mapID]
    if type(bundled) == "table" then
        if not entry.bundledOverlays then
            local list = {}
            for index, piece in ipairs(bundled) do
                local ids = {}
                for slot = 5, #piece do
                    ids[slot - 4] = piece[slot]
                end
                list[index] = {
                    textureWidth = piece[1], textureHeight = piece[2],
                    offsetX = piece[3], offsetY = piece[4],
                    fileDataIDs = ids, padding = piece.padding,
                }
            end
            entry.bundledOverlays = list
        end
        return entry.bundledOverlays
    end
    if not C_MapExplorationInfo or not C_MapExplorationInfo.GetExploredMapTextures then
        return false
    end
    local now = type(GetTime) == "function" and GetTime() or 0
    if entry.exploredOverlays == nil or (now > 0 and now - (entry.exploredTime or 0) > 5) then
        local ok, fetched = pcall(C_MapExplorationInfo.GetExploredMapTextures, entry.mapID)
        entry.exploredOverlays = (ok and plain(fetched) and type(fetched) == "table") and fetched or false
        entry.exploredTime = now
    end
    return entry.exploredOverlays
end

local function drawEntry2D(state, host, entry, camera, viewW, viewH, layer, baseSub, expSub, used, maxQuads, includeExplored, baseBlend, skipBase)
    local lw, lh = entry.layerWidth, entry.layerHeight
    local tw, th = entry.tileWidth, entry.tileHeight
    local cols, rows = entry.cols, entry.rows
    local scale = camera.scale
    local halfW, halfH = camera.halfWidth, camera.halfHeight
    local camX, camY = camera.x, camera.y
    local sxPerPx = (entry.w * scale) / lw
    local syPerPx = (entry.h * scale) / lh
    local originX = halfW + (entry.x0 - camX) * scale
    local originY = halfH - (entry.y0 - camY) * scale

    local function placeQuad(fileID, px0, py0, tileW, tileH, u1, v1, drawLayer, sub, blendMode)
        if used >= maxQuads or not finite(fileID) or fileID <= 0 then
            return
        end
        local left = originX + px0 * sxPerPx
        local right = originX + (px0 + tileW) * sxPerPx
        local top = originY - py0 * syPerPx
        local bottom = originY - (py0 + tileH) * syPerPx
        if right < -1 or left > viewW + 1 or top < -1 or bottom > viewH + 1 then
            return
        end
        local w, h = right - left, top - bottom
        if w < 0.5 or h < 0.5 then
            return
        end
        used = used + 1
        local slot = acquire2DQuad(state, used, drawLayer, sub)
        if not bind2DTexture(slot, fileID, blendMode, u1, v1) then
            used = used - 1
            return
        end
        local tex = slot.tex
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", left, bottom)
        tex:SetSize(w, h)
        tex:Show()
    end

    -- 1. Base map art tiles (exact remainder sizing, zero stretching)
    local tileBlend = baseBlend or "BLEND"
    for row = 0, skipBase and -1 or rows - 1 do
        local py0 = row * th
        local tileH = min(th, lh - py0)
        if tileH > 0 then
            for col = 0, cols - 1 do
                local px0 = col * tw
                local tileW = min(tw, lw - px0)
                if tileW > 0 then
                    local texID = entry.textures[row * cols + col + 1]
                    placeQuad(texID, px0, py0, tileW, tileH, tileW / tw, tileH / th, layer, baseSub, tileBlend)
                end
            end
        end
    end

    -- 2. Map overlays (roads, villages, rivers, districts)
    if includeExplored then
        local overlays = zoneOverlays(entry)
        if overlays then
            for _, info in ipairs(overlays) do
                if plain(info) and type(info) == "table" and type(info.fileDataIDs) == "table"
                    and finite(info.textureWidth) and finite(info.textureHeight)
                    and finite(info.offsetX) and finite(info.offsetY)
                    and info.textureWidth > 0 and info.textureHeight > 0 then
                    local oCols = ceil(info.textureWidth / 256)
                    local oRows = ceil(info.textureHeight / 256)
                    for row = 0, oRows - 1 do
                        local tileH = min(256, info.textureHeight - row * 256)
                        local fileH = nextPow2(tileH, info.padding)
                        for col = 0, oCols - 1 do
                            local tileW = min(256, info.textureWidth - col * 256)
                            local fileW = nextPow2(tileW, info.padding)
                            local texID = info.fileDataIDs[row * oCols + col + 1]
                            if tileW > 0 and tileH > 0 and texID then
                                placeQuad(texID, info.offsetX + col * 256, info.offsetY + row * 256,
                                    tileW, tileH, tileW / fileW, tileH / fileH, layer, expSub, "BLEND")
                            end
                        end
                    end
                end
            end
        end
    end

    return used
end

-- Screen pixels per map tile, including the interface scale.
local function pixelsPerTile(state)
    local scale = state.camera.scale
    if type(GetPhysicalScreenSize) == "function" and state.frame.GetEffectiveScale then
        local _, height = GetPhysicalScreenSize()
        local effective = state.frame:GetEffectiveScale()
        if finite(height) and height > 0 and finite(effective) and effective > 0 then
            return scale * effective * height / 768
        end
    end
    return scale
end

function ns.HidePainted2D(state)
    if state.painted2DHost then
        state.painted2DHost:Hide()
    end
    state.painted2DActive = false
end

function ns.RenderPainted2D(state)
    if not state.frame or not state.camera or not state.camera.scale then
        ns.HidePainted2D(state)
        return false
    end
    local atlas = getAtlas(state)
    local hasTerrainTiles = state.terrain and type(state.terrain.tiles) == "table"
    if not atlas and not hasTerrainTiles then
        ns.HidePainted2D(state)
        return false
    end

    local camera = state.camera
    local viewW, viewH = camera.halfWidth * 2, camera.halfHeight * 2
    local halfGridW = camera.halfWidth / camera.scale
    local halfGridH = camera.halfHeight / camera.scale
    local left, right = camera.x - halfGridW, camera.x + halfGridW
    local top, bottom = camera.y - halfGridH, camera.y + halfGridH
    state.visibleLeft = max(0, floor(left))
    state.visibleTop = max(0, floor(top))
    state.visibleRight = min(WORLD_TILES, ceil(right))
    state.visibleBottom = min(WORLD_TILES, ceil(bottom))

    local host = ensure2DHost(state)
    host:Show()
    local used = 0
    local maxQuads = 1600
    local span = camera.span or 64
    local style = state.mapStyle or "auto"

    -- Satellite / Auto close-up: render 100%-explored orthographic Blizzard minimap tiles
    -- with zero fog of war, zero overlapping zone boxes, and 60 FPS pan/zoom.
    local useContinentOverview = style == "auto" and span >= 16
        and atlas and atlas.continent and #atlas.zones > 0
        and entryIntersects(atlas.continent, left, top, right, bottom)
    local useOrthoSatellite = hasTerrainTiles and (style == "satellite" or (style == "auto" and not useContinentOverview))

    if useOrthoSatellite then
        used = drawTerrainTiles2D(state, host, camera, viewW, viewH, left, top, right, bottom, used, maxQuads)
        -- Paint only each zone's own pieces. Their soft edges blend into the
        -- neighboring zones, unlike the rectangular parchment base sheets.
        local pixels = pixelsPerTile(state)
        if atlas and style == "auto" and span < ZONE_DETAIL_SPAN and pixels <= ZONE_ART_PIXELS then
            local focusZone = findFocusZone(atlas, camera.x, camera.y)
            for index = #atlas.zones, 1, -1 do
                local zone = atlas.zones[index]
                if zone ~= focusZone and entryIntersects(zone, left, top, right, bottom) then
                    used = drawEntry2D(state, host, zone, camera, viewW, viewH,
                        "ARTWORK", 0, 0, used, maxQuads, true, "BLEND", true)
                end
            end
            if focusZone then
                used = drawEntry2D(state, host, focusZone, camera, viewW, viewH,
                    "ARTWORK", 0, 1, used, maxQuads, true, "BLEND", true)
            end
            -- Single-map regions have no separate zones; paint their own pieces.
            if #atlas.zones == 0 and atlas.continent then
                used = drawEntry2D(state, host, atlas.continent, camera, viewW, viewH,
                    "ARTWORK", 0, 1, used, maxQuads, true, "BLEND", true)
            end
        end
        -- Underground cities have no aerial art, so show their street map. Other
        -- cities keep it: their sheets would cover the buildings with a framed box.
        if atlas and span <= CITY_SPAN then
            for _, city in ipairs(atlas.cities) do
                if UNDERGROUND_CITY_MAPS[city.mapID] and contains(city, camera.x, camera.y, false)
                    and entryIntersects(city, left, top, right, bottom) then
                    used = drawEntry2D(state, host, city, camera, viewW, viewH,
                        "OVERLAY", 4, 5, used, maxQuads, true, "BLEND")
                    break
                end
            end
        end
    elseif atlas then
        -- Painted continent overview or explicit painted mode:
        -- Never stamp overlapping neighboring zones with opaque DISABLE (avoids black corners & fog overlap).
        if atlas.continent and entryIntersects(atlas.continent, left, top, right, bottom) then
            local singleMapRegion = #atlas.zones == 0
            used = drawEntry2D(state, host, atlas.continent, camera, viewW, viewH,
                "BACKGROUND", -6, -5, used, maxQuads, singleMapRegion, "DISABLE")
        end
        if style == "painted" and span < CONTINENT_SPAN then
            local focusZone = findFocusZone(atlas, camera.x, camera.y)
            if focusZone and entryIntersects(focusZone, left, top, right, bottom) then
                used = drawEntry2D(state, host, focusZone, camera, viewW, viewH,
                    "ARTWORK", 0, 1, used, maxQuads, true, "BLEND")
            end
        end
        if style == "painted" and span <= CITY_SPAN then
            for _, city in ipairs(atlas.cities) do
                if contains(city, camera.x, camera.y, false) and entryIntersects(city, left, top, right, bottom) then
                    used = drawEntry2D(state, host, city, camera, viewW, viewH,
                        "OVERLAY", 4, 5, used, maxQuads, true, "BLEND")
                    break
                end
            end
        end
    end

    local pool = state.painted2DPool
    for i = used + 1, state.painted2DVisible or 0 do
        pool[i].tex:Hide()
    end
    state.painted2DVisible = used
    state.painted2DActive = used > 0
    return used > 0
end

function ns.ApplyPaintedCartography(state, terrainCount, count, maxFaces)
    local atlas = getAtlas(state)
    if not atlas then
        return count, false
    end

    local faces, pool = state.faces, state.facePool
    local camera = state.camera
    local span = camera.span or 64
    local focusZone = span < FOCUS_ZONE_SPAN and findFocusZone(atlas, camera.x, camera.y) or nil
    local applied = false

    for index = 1, terrainCount do
        local face = faces[index]
        local tile = face.terrainTile
        if tile then
            local ax, ay = tile.x + face.au, tile.y + face.av
            local bx, by = tile.x + face.bu, tile.y + face.bv
            local cx, cy = tile.x + face.cu, tile.y + face.cv
            local mx, my = (ax + bx + cx) / 3, (ay + by + cy) / 3
            local entry = pickEntry(atlas, mx, my, span, focusZone)
            if entry then
                local lw, lh = entry.layerWidth, entry.layerHeight
                local tw, th = entry.tileWidth, entry.tileHeight
                local cols, rows = entry.cols, entry.rows
                local pxA = clamp((ax - entry.x0) / entry.w * lw, 0, lw)
                local pyA = clamp((ay - entry.y0) / entry.h * lh, 0, lh)
                local pxB = clamp((bx - entry.x0) / entry.w * lw, 0, lw)
                local pyB = clamp((by - entry.y0) / entry.h * lh, 0, lh)
                local pxC = clamp((cx - entry.x0) / entry.w * lw, 0, lw)
                local pyC = clamp((cy - entry.y0) / entry.h * lh, 0, lh)

                local minPX, maxPX = min(pxA, pxB, pxC), max(pxA, pxB, pxC)
                local minPY, maxPY = min(pyA, pyB, pyC), max(pyA, pyB, pyC)
                local col0 = clamp(floor(minPX / tw), 0, cols - 1)
                local col1 = clamp(floor(max(0, maxPX - 1e-4) / tw), 0, cols - 1)
                local row0 = clamp(floor(minPY / th), 0, rows - 1)
                local row1 = clamp(floor(max(0, maxPY - 1e-4) / th), 0, rows - 1)

                if col0 == col1 and row0 == row1 then
                    local texID = entry.textures[row0 * cols + col0 + 1]
                    if texID then
                        face.fallbackFileID = face.fileID
                        face.fileID = texID
                        face.au = clamp((pxA - col0 * tw) / tw, 0, 1)
                        face.av = clamp((pyA - row0 * th) / th, 0, 1)
                        face.bu = clamp((pxB - col0 * tw) / tw, 0, 1)
                        face.bv = clamp((pyB - row0 * th) / th, 0, 1)
                        face.cu = clamp((pxC - col0 * tw) / tw, 0, 1)
                        face.cv = clamp((pyC - row0 * th) / th, 0, 1)
                        face.painted = true
                        applied = true
                    end
                elseif count + 6 <= maxFaces then
                    -- Split cleanly across the native UiMap tile boundary so
                    -- no triangle ever streaks across a 256px tile edge.
                    local basePoly = {
                        { x = face.ax, y = face.ay, z = face.az, px = pxA, py = pyA },
                        { x = face.bx, y = face.by, z = face.bz, px = pxB, py = pyB },
                        { x = face.cx, y = face.cy, z = face.cz, px = pxC, py = pyC },
                    }
                    local replacedPrimary = false
                    for row = row0, row1 do
                        local yMin, yMax = row * th, (row + 1) * th
                        local strip = clipPoly(basePoly, "py", yMin, false)
                        strip = clipPoly(strip, "py", yMax, true)
                        if #strip >= 3 then
                            for col = col0, col1 do
                                local xMin, xMax = col * tw, (col + 1) * tw
                                local cell = clipPoly(strip, "px", xMin, false)
                                cell = clipPoly(cell, "px", xMax, true)
                                local texID = entry.textures[row * cols + col + 1]
                                if texID and #cell >= 3 then
                                    for tri = 2, #cell - 1 do
                                        if not replacedPrimary then
                                            if writePaintedFace(face, face, cell[1], cell[tri], cell[tri + 1],
                                                texID, col, row, tw, th, face.index) then
                                                replacedPrimary = true
                                                applied = true
                                            end
                                        elseif count < maxFaces then
                                            local nextIndex = count + 1
                                            local extra = pool[nextIndex]
                                            if not extra then
                                                extra = {}
                                                pool[nextIndex] = extra
                                            end
                                            if writePaintedFace(extra, face, cell[1], cell[tri], cell[tri + 1],
                                                texID, col, row, tw, th, nextIndex) then
                                                faces[nextIndex] = extra
                                                count = nextIndex
                                                applied = true
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return count, applied
end
