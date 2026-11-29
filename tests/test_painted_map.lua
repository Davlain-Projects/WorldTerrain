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

print("PaintedMap native Blizzard 3D draping and seam-splitting checks passed")
