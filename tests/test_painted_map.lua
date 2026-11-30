-- Standalone Lua 5.1 regression tests for PaintedMap.lua (native Blizzard UiMap 3D draping).
local WORLD_TILES = 64
local TILE_YARDS = 1600 / 3
local ORIGIN = WORLD_TILES * TILE_YARDS / 2

local function gridToWorld(gx, gy)
    -- Returns north, west for C_Map.GetWorldPosFromMapPos
    return ORIGIN - gy * TILE_YARDS, ORIGIN - gx * TILE_YARDS
end

function CreateVector2D(x, y)
    return {
        x = x, y = y,
        GetXY = function(self) return self.x, self.y end,
    }
end

-- Mock WoW native C_Map with:
--   1415 = Eastern Kingdoms continent (tiles [20..44] x [16..56])
--   1429 = Elwynn Forest zone        (tiles [30..36] x [46..50])
--   1453 = Stormwind City            (tiles [30.5..32.5] x [47..48.5])
local mapDefs = {
    [1415] = { x0 = 20, y0 = 16, x1 = 44, y1 = 56, baseTex = 1000 },
    [1429] = { x0 = 30, y0 = 46, x1 = 36, y1 = 50, baseTex = 2000 },
    [1453] = { x0 = 30.5, y0 = 47.0, x1 = 32.5, y1 = 48.5, baseTex = 3000 },
}

local function makeTextures(base)
    local t = {}
    for i = 1, 12 do
        t[i] = base + i
    end
    return t
end

C_Map = {
    GetMapChildrenInfo = function(parentID)
        if parentID == 1415 then
            return { { mapID = 1429 }, { mapID = 1453 } }
        end
        return {}
    end,
    GetWorldPosFromMapPos = function(mapID, vec)
        local def = mapDefs[mapID]
        if not def then return end
        local u, v = vec:GetXY()
        local gx = def.x0 + u * (def.x1 - def.x0)
        local gy = def.y0 + v * (def.y1 - def.y0)
        local north, west = gridToWorld(gx, gy)
        return 0, CreateVector2D(north, west)
    end,
    GetMapArtLayers = function(mapID)
        if mapDefs[mapID] then
            return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } }
        end
    end,
    GetMapArtLayerTextures = function(mapID, layerIndex)
        local def = mapDefs[mapID]
        if def and layerIndex == 1 then
            return makeTextures(def.baseTex)
        end
    end,
}

local ns = {
    zoneData = {
        zones = {
            [1429] = { continent = 0, min = 1, max = 10 },
            [1453] = { continent = 0, city = true },
        },
    },
    terrain = {
        Azeroth = {
            uiMapID = 1415,
            continentID = 0,
            zones = { { 1429, 0.5, 0.75 } },
        },
    },
}

assert(loadfile("WorldTerrain/PaintedMap.lua"))("WorldTerrain", ns)

local function makeFace(tileX, tileY, au, av, bu, bv, cu, cv)
    return {
        terrainTile = { x = tileX, y = tileY },
        fileID = 9999,
        ax = au * 100, ay = av * 100, az = 10,
        bx = bu * 100, by = bv * 100, bz = 12,
        cx = cu * 100, cy = cv * 100, cz = 14,
        au = au, av = av, bu = bu, bv = bv, cu = cu, cv = cv,
        area = 500, depth = 1, height = 12, light = 0.8, index = 1,
    }
end

local state = {
    regionKey = "Azeroth",
    camera = { x = 33, y = 48, span = 28 },
    faces = {},
    facePool = {},
}
assert(ns.HasPaintedMap(state), "Azeroth must resolve native Blizzard painted map atlas")

-- 1. Continent zoom (span = 28) uses Eastern Kingdoms continent tiles (1001..1012)
state.faces = { makeFace(33, 48, 0.1, 0.1, 0.1, 0.2, 0.2, 0.1) }
local count, applied = ns.ApplyPaintedCartography(state, 1, 1, 100)
assert(applied and count == 1)
assert(state.faces[1].painted == true)
assert(state.faces[1].fileID >= 1001 and state.faces[1].fileID <= 1012,
    "wide continent zoom must use continent painted textures")
assert(state.faces[1].fallbackFileID == 9999)

-- 2. Zone zoom (span = 4) drapes Elwynn Forest (2001..2012) over Elwynn and Stormwind (3001..3012) over Stormwind City!
state.camera = { x = 32, y = 47.7, span = 4 }
local elwynnFace = makeFace(34, 48, 0.1, 0.1, 0.1, 0.2, 0.2, 0.1)
local stormwindFace = makeFace(31, 47, 0.4, 0.6, 0.4, 0.7, 0.5, 0.6)
stormwindFace.index = 2
state.faces = { elwynnFace, stormwindFace }
count, applied = ns.ApplyPaintedCartography(state, 2, 2, 100)
assert(applied)
assert(state.faces[1].fileID >= 2001 and state.faces[1].fileID <= 2012,
    "Elwynn Forest triangle must receive Elwynn painted textures")
assert(state.faces[2].fileID >= 3001 and state.faces[2].fileID <= 3012,
    "Stormwind interior triangle must automatically switch to Stormwind City painted map")

-- 3. Exact tile seam splitting across Elwynn col 0 / col 1 boundary!
-- Elwynn width = 6 tiles, layerWidth = 1002 -> seam at px = 256 -> tileX = 30 + (256/1002)*6 = 31.5329
local seamFace = makeFace(31, 46, 0.2, 0.2, 0.2, 0.4, 0.9, 0.2)
-- Ensure positive screen winding: (bx-ax)*(cy-ay) - (by-ay)*(cx-ax) = 0 - 20*70 = -1400 -> swap b and c
seamFace = makeFace(31, 46, 0.2, 0.2, 0.9, 0.2, 0.2, 0.4)
state.faces = { seamFace }
count, applied = ns.ApplyPaintedCartography(state, 1, 1, 100)
assert(applied and count >= 2, "triangle crossing a 256px UiMap tile seam must split cleanly into sub-triangles")
local seenCols = {}
for i = 1, count do
    local f = state.faces[i]
    assert(f.painted and f.fileID >= 2001 and f.fileID <= 2012)
    assert(f.au >= 0 and f.au <= 1 and f.bu >= 0 and f.bu <= 1 and f.cu >= 0 and f.cu <= 1,
        "split sub-triangle U coordinates must stay strictly inside [0, 1]")
    assert(f.av >= 0 and f.av <= 1 and f.bv >= 0 and f.bv <= 1 and f.cv >= 0 and f.cv <= 1,
        "split sub-triangle V coordinates must stay strictly inside [0, 1]")
    seenCols[f.fileID] = true
end
local distinct = 0
for _ in pairs(seenCols) do distinct = distinct + 1 end
assert(distinct >= 2, "split sub-triangles must map to both adjacent native UiMap tiles")

-- 4. True 2D orthographic quad renderer + C_MapExplorationInfo explored overlays
C_MapExplorationInfo = {
    GetExploredMapTextures = function(mapID)
        if mapID == 1429 then
            return {
                { textureWidth = 300, textureHeight = 200, offsetX = 100, offsetY = 50, fileDataIDs = { 9001, 9002 } },
            }
        end
        return {}
    end,
}

local createdQuads = {}
local function makeMockFrame()
    local f = { shown = false }
    function f:SetAllPoints() end
    function f:SetClipsChildren() end
    function f:SetFrameLevel() end
    function f:GetFrameLevel() return 10 end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:CreateTexture(_, layer, _, sub)
        local t = { layer = layer, sub = sub, shown = false }
        function t:SetSnapToPixelGrid() end
        function t:SetTexelSnappingBias() end
        function t:SetDrawLayer(l, s) self.layer, self.sub = l, s end
        function t:SetTexture(id) self.fileID = id; return true end
        function t:SetBlendMode(m) self.blend = m end
        function t:SetTexCoord(u0, u1, v0, v1) self.uv = { u0, u1, v0, v1 } end
        function t:SetVertexColor() end
        function t:ClearAllPoints() end
        function t:SetPoint(...) self.point = { ... } end
        function t:SetSize(w, h) self.w, self.h = w, h end
        function t:Show() self.shown = true end
        function t:Hide() self.shown = false end
        createdQuads[#createdQuads + 1] = t
        return t
    end
    return f
end
function CreateFrame() return makeMockFrame() end

local state2D = {
    regionKey = "Azeroth",
    mapStyle = "painted",
    frame = makeMockFrame(),
    camera = { x = 33, y = 48, span = 6, halfWidth = 500, halfHeight = 350, scale = 120 },
}
assert(ns.RenderPainted2D(state2D), "RenderPainted2D painted mode must render continent + focus zone + explored quads")
assert(state2D.painted2DActive == true)
local sawExplored, sawElwynnBase = false, false
for _, q in ipairs(createdQuads) do
    if q.shown and q.fileID == 9001 then
        sawExplored = true
        assert(q.blend == "BLEND", "explored overlay must use BLEND")
    elseif q.shown and q.fileID == 9002 then
        -- Remainder width = 300 - 256 = 44 -> nextPow2(44) = 64 -> u1 = 44/64
        assert(math.abs(q.uv[2] - 44 / 64) < 1e-4, "explored edge tile must use power-of-two UV remainder")
    elseif q.shown and q.fileID >= 2001 and q.fileID <= 2012 then
        sawElwynnBase = true
        assert(q.blend == "BLEND", "focus zone overlay must use BLEND to avoid black/parchment corners")
    end
end
assert(sawElwynnBase and sawExplored, "2D painted view must composite focus zone tiles and C_MapExplorationInfo overlays")

-- 5. Orthographic 2D satellite/auto close-up uses crisp 100%-explored ADT minimap tiles (zero fog of war)
createdQuads = {}
local stateOrtho = {
    regionKey = "Azeroth",
    mapStyle = "auto",
    frame = makeMockFrame(),
    camera = { x = 33.5, y = 48.5, span = 4, halfWidth = 500, halfHeight = 350, scale = 160 },
    terrain = {
        tiles = {
            [48 * 64 + 33] = { x = 33, y = 48, fileID = 55501 },
            [48 * 64 + 34] = { x = 34, y = 48, fileID = 55502 },
        },
    },
}
assert(ns.RenderPainted2D(stateOrtho), "RenderPainted2D auto close-up must render crisp orthographic terrain tiles")
assert(stateOrtho.painted2DActive == true)
local sawTile1, sawTile2 = false, false
for _, q in ipairs(createdQuads) do
    if q.shown and q.fileID == 55501 then
        sawTile1 = true
        assert(q.blend == "DISABLE" and q.uv[2] == 1 and q.uv[4] == 1)
    elseif q.shown and q.fileID == 55502 then
        sawTile2 = true
    end
end
assert(sawTile1 and sawTile2, "auto close-up 2D must draw exact orthographic minimap tile quads")

-- 6. Auto close-up paints every listed zone piece, explored or not, without the parchment base
createdQuads = {}
ns.mapOverlays = { [1429] = {
    { 300, 200, 100, 50, 9101, 9102 },
    { 10, 64, 500, 300, 9103, padding = 32 },
} }
local statePieces = {
    regionKey = "Azeroth",
    mapStyle = "auto",
    frame = makeMockFrame(),
    camera = { x = 33, y = 48, span = 6, halfWidth = 500, halfHeight = 350, scale = 160 },
    terrain = stateOrtho.terrain,
}
assert(ns.RenderPainted2D(statePieces))
local seen = {}
for _, q in ipairs(createdQuads) do
    if q.shown then seen[q.fileID] = q end
end
assert(seen[55501] and seen[9101] and seen[9102] and seen[9103], "auto view must layer every zone piece over satellite art")
assert(not seen[9001], "the bundled list replaces the explored-only pieces")
assert(math.abs(seen[9103].uv[2] - 10 / 32) < 1e-4, "narrow strips must use their measured padding")
for id in pairs(seen) do
    assert(not (id >= 2001 and id <= 2012), "the rectangular zone base must stay hidden")
    assert(not (id >= 3001 and id <= 3012), "a distant city must stay hidden")
end

-- 7. Only underground cities, which have no aerial art, use their street map
mapDefs[1455] = { x0 = 40, y0 = 40, x1 = 42, y1 = 41.5, baseTex = 4000 }
ns.zoneData.zones[1455] = { continent = 0, city = true }
local function cityShown(span, style, x, y, base)
    createdQuads = {}
    assert(ns.RenderPainted2D({
        regionKey = "Azeroth", mapStyle = style, frame = makeMockFrame(), terrain = {
            tiles = { [47 * 64 + 31] = { x = 31, y = 47, fileID = 55503 },
                [40 * 64 + 41] = { x = 41, y = 40, fileID = 55504 } },
        },
        camera = { x = x or 31.5, y = y or 47.75, span = span, halfWidth = 500, halfHeight = 350, scale = 1000 / span },
    }))
    for _, q in ipairs(createdQuads) do
        if q.shown and q.fileID > (base or 3000) and q.fileID <= (base or 3000) + 12 then return true end
    end
    return false
end
for _, span in ipairs({ 0.8, 2.4, 4 }) do
    assert(not cityShown(span, "auto"), "surface cities must keep their aerial view without a framed sheet")
end
assert(not cityShown(1, "satellite"), "the satellite style must keep the aerial view of surface cities")
assert(cityShown(2.4, "auto", 41, 40.75, 4000) and cityShown(2.4, "satellite", 41, 40.75, 4000),
    "underground cities need their street map")
assert(not cityShown(6, "auto", 41, 40.75, 4000), "an underground city must not cover a whole zone")

-- 8. Close zoom uses aerial tiles instead of enlarging the zone drawing
local function zonePiecesShown(scale)
    createdQuads = {}
    statePieces.frame, statePieces.painted2DHost = makeMockFrame(), nil
    statePieces.camera.scale = scale
    assert(ns.RenderPainted2D(statePieces))
    local aerial, piece = false, false
    for _, q in ipairs(createdQuads) do
        aerial = aerial or (q.shown and q.fileID == 55501)
        piece = piece or (q.shown and q.fileID == 9101)
    end
    assert(aerial, "aerial tiles must stay below the zone drawing")
    return piece
end
assert(zonePiecesShown(190) and not zonePiecesShown(210), "zone drawings must stop at their sharp size")
function GetPhysicalScreenSize() return 3072, 1536 end
local scaledFrame = makeMockFrame
makeMockFrame = function()
    local frame = scaledFrame()
    function frame:GetEffectiveScale() return 1 end
    return frame
end
assert(not zonePiecesShown(190) and zonePiecesShown(95), "sharpness must be measured in screen pixels")
makeMockFrame, GetPhysicalScreenSize = scaledFrame, nil
ns.mapOverlays = nil

ns.HidePainted2D(state2D)
assert(state2D.painted2DActive == false and state2D.painted2DHost.shown == false)

print("PaintedMap native Blizzard 3D draping, orthographic 2D tiles, explored overlays, and seam-splitting checks passed")
