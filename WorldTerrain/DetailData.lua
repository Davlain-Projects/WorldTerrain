local _, ns = ...

ns.detailSampleSide = 8
ns.detailFiles, ns.detailRepeats, ns.detailTiles = {}, {}, {}

local byte = string.byte
local floor, min = math.floor, math.min

local function short(blob, offset)
    local low, high = byte(blob, offset, offset + 1)
    return low + 256 * high
end

local function sampleCode(blob, offset, stride, flags, index)
    if flags % 2 == 0 then
        index = 0
    elseif flags >= 2 then
        local low, high = 0, byte(blob, offset) - 1
        offset = offset + 1
        while low < high do
            local middle = floor((low + high) / 2)
            if index + 1 <= byte(blob, offset + middle * (stride + 1)) then
                high = middle
            else
                low = middle + 1
            end
        end
        offset = offset + low * (stride + 1) + 1
        index = 0
    end
    if stride == 1 then
        return byte(blob, offset + index)
    end
    return short(blob, offset + index * 2)
end

-- Map tile U increases east and V increases south. Each layer stores a
-- FileDataID for the client's own BLP and its material-specific UV repeat.
function ns.SampleTerrainDetail(regionKey, tileKey, tileU, tileV)
    local region = ns.detailTiles[regionKey]
    local blob = region and region[tileKey]
    if not blob or tileU < 0 or tileU >= 1 or tileV < 0 or tileV >= 1 then return end
    local u, v = tileU * 16, tileV * 16
    local column, row = floor(u), floor(v)
    local offset = short(blob, (row * 16 + column) * 2 + 1)
    if offset == 0 then return end
    offset = offset + 1
    local header = byte(blob, offset)
    local count = header % 16
    if count == 1 then
        local material = short(blob, offset + 1)
        return ns.detailFiles[material], nil, 0, ns.detailRepeats[material]
    end
    local side = ns.detailSampleSide
    local index = floor((v - row) * side) * side + floor((u - column) * side)
    local stride = count <= 4 and 1 or 2
    local code = sampleCode(blob, offset + 1 + count * 2, stride, floor(header / 16), index)
    local indices = stride == 1 and 4 or 8
    local first, second = code % indices, floor(code / indices) % indices
    local blend = floor(code / (indices * indices)) / (stride == 1 and 30 or 62)
    local firstMaterial = short(blob, offset + 1 + first * 2)
    if blend == 0 then
        return ns.detailFiles[firstMaterial], nil, 0, ns.detailRepeats[firstMaterial]
    end
    local secondMaterial = short(blob, offset + 1 + second * 2)
    return ns.detailFiles[firstMaterial], ns.detailFiles[secondMaterial], blend,
        ns.detailRepeats[firstMaterial], ns.detailRepeats[secondMaterial]
end

-- Each ground chunk already lists its material IDs before the fine samples.
-- Read those palettes to prepare images without decoding the blend samples.
function ns.VisitTerrainDetailFiles(regionKey, tileKey, left, top, right, bottom, visit)
    local region = ns.detailTiles[regionKey]
    local blob = region and region[tileKey]
    if not blob then return end

    for row = floor(top * 16), min(15, floor(bottom * 16)) do
        for column = floor(left * 16), min(15, floor(right * 16)) do
            local offset = short(blob, (row * 16 + column) * 2 + 1)
            if offset > 0 then
                local count = byte(blob, offset + 1) % 16
                for layer = 1, count do
                    local material = short(blob, offset + layer * 2)
                    if visit(ns.detailFiles[material]) == false then return false end
                end
            end
        end
    end
end
