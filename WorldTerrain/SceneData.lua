local _, ns = ...

ns.objectModels = {}
ns.objectModelBytes = {}
ns.objectTiles = {}
ns.objectMaxRadius = 0
ns.objectBuildingsFirst = true

local MODELS_IN_CACHE = 192
local BLEND_MODES = { [0] = "DISABLE", [1] = "ALPHAKEY", [2] = "BLEND" }
local cache, slots, nextSlot = {}, {}, 1
local byte = string.byte

local function readShorts(blob, offset, count, scale)
    local values = {}
    for index = 1, count do
        local low, high = byte(blob, offset, offset + 1)
        local number = low + high * 256
        if scale then
            if number >= 32768 then number = number - 65536 end
            values[index] = number * scale
        else
            values[index] = number + 1
        end
        offset = offset + 2
    end
    return values, offset
end

local function modelPayload(fileID)
    local metadata = ns.objectModels[fileID]
    local blob = ns.objectModelBytes[fileID]
    if not metadata or not blob then return end
    local materialCount = metadata.materialCount
    local oldLength = 6 * metadata.vertexCount + 19 * metadata.faceCount + 7 * materialCount
    local hasBlends = #blob == oldLength + materialCount and materialCount > 0
    if #blob ~= oldLength and not hasBlends then return end
    return metadata, blob, hasBlends
end

-- Inspect the texture IDs in the packed model without decoding its vertices,
-- faces, or UV coordinates or occupying a slot in the model cache.
function ns.VisitObjectMaterials(fileID, defaultOpaque, visit)
    local metadata, blob, hasBlends = modelPayload(fileID)
    if not metadata then return end
    local count = metadata.materialCount
    local textureOffset = 1 + 6 * metadata.vertexCount + 7 * metadata.faceCount + 3 * count
    local blendOffset = #blob - count
    for index = 1, count do
        local a, b, c, d = byte(blob, textureOffset, textureOffset + 3)
        local textureID = a + b * 256 + c * 65536 + d * 16777216
        local opaque = defaultOpaque
        if hasBlends then
            opaque = byte(blob, blendOffset + index) == 0
        end
        if textureID ~= 0 and visit(textureID, opaque) == false then
            return false
        end
        textureOffset = textureOffset + 4
    end
end

-- Packs without vegetation tags: treat a prop as foliage when enough of its
-- faces use cutout (alpha-keyed) materials, as tree crowns and bushes do.
-- Reads only the material bytes, without decoding or caching the model.
local FOLIAGE_SHARE = 0.3
function ns.HasCutoutFoliage(fileID)
    local metadata, blob, hasBlends = modelPayload(fileID)
    if not metadata or not hasBlends or metadata.kind ~= "m2" then return false end
    local count, faceCount = metadata.materialCount, metadata.faceCount
    local blendOffset = #blob - count
    local cutout, any = {}, false
    for index = 1, count do
        if byte(blob, blendOffset + index) == 1 then
            cutout[index], any = true, true
        end
    end
    if not any or faceCount == 0 then return false end
    local first = 1 + 6 * metadata.vertexCount + 6 * faceCount + 3 * count
    local hits = 0
    for index = first, first + faceCount - 1 do
        if cutout[byte(blob, index)] then hits = hits + 1 end
    end
    return hits >= faceCount * FOLIAGE_SHARE
end

function ns.GetObjectModel(fileID)
    local loaded = cache[fileID]
    if loaded then return loaded end
    local metadata, blob, hasBlends = modelPayload(fileID)
    if not metadata then return end
    local vertexCount, faceCount, materialCount = metadata.vertexCount, metadata.faceCount, metadata.materialCount

    local vertices, offset = readShorts(blob, 1, vertexCount * 3, metadata.vertexStep)
    local faces
    faces, offset = readShorts(blob, offset, faceCount * 3)

    local colors = {}
    for index = 1, materialCount do
        local red, green, blue = byte(blob, offset, offset + 2)
        colors[index] = red * 65536 + green * 256 + blue
        offset = offset + 3
    end
    local materials = blob:sub(offset, offset + faceCount - 1)
    offset = offset + faceCount

    local textureIDs = {}
    for index = 1, materialCount do
        local a, b, c, d = byte(blob, offset, offset + 3)
        textureIDs[index] = a + b * 256 + c * 65536 + d * 16777216
        offset = offset + 4
    end
    local uvs, blendModes
    uvs, offset = readShorts(blob, offset, faceCount * 6, metadata.uvStep)
    if hasBlends then
        blendModes = {}
        for index = 1, materialCount do
            local blendMode = BLEND_MODES[byte(blob, offset + index - 1)]
            if not blendMode then return end
            blendModes[index] = blendMode
        end
    end
    local model = {
        kind = metadata.kind,
        radius = metadata.radius,
        vertexCount = vertexCount,
        faceCount = faceCount,
        materialCount = materialCount,
        vertices = vertices,
        faces = faces,
        colors = colors,
        materials = materials,
        textureIDs = textureIDs,
        blendModes = blendModes,
        uvs = uvs,
    }
    local old = slots[nextSlot]
    if old then cache[old] = nil end
    slots[nextSlot], cache[fileID] = fileID, model
    nextSlot = nextSlot % MODELS_IN_CACHE + 1
    return model
end
