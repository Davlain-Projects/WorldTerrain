local root = assert(arg[1], "expected fixture addon path")
local manifest = assert(io.open(root .. "/Details.xml"))
local files = manifest:read("*a")
manifest:close()
local ns = {}
for file in files:gmatch('<Script file="([^"]+)"/>') do
    assert(loadfile(root .. "/" .. file))("WorldTerrain", ns)
end
local function sample(col, row, u, v)
    return ns.SampleTerrainDetail("Fixture", 1, (col + u) / 16, (row + v) / 16)
end
local first, second, blend, repeatFirst, repeatSecond = sample(3, 7, 0.75, 0.25)
assert(first == 44 and second == 31 and math.abs(blend - 0.4) < 0.0001)
assert(repeatFirst == 128 and repeatSecond == 64)
first, second, blend = sample(3, 7, 0.25, 0.75)
assert(first == 44 and not second and blend == 0)
first, second, _, repeatFirst = sample(7, 3, 0.01, 0.01)
assert(first == 4200000001 and not second and repeatFirst == 32)
first, second, _, repeatFirst = sample(5, 6, 0.52, 0.77)
assert(first == 19 and not second and repeatFirst == 8)
first, second, blend = sample(8, 9, 0.4, 0.4)
assert(first == 44 and second == 31 and math.abs(blend - 14 / 30) < 0.0001)
assert(sample(14, 2, 0.3, 0.7) == nil)
assert(ns.SampleTerrainDetail("Fixture", 1, -0.02, 0.2) == nil)
assert(ns.SampleTerrainDetail("Fixture", 4, 0.2, 0.2) == nil)
local visited = {}
ns.VisitTerrainDetailFiles("Fixture", 1, 3 / 16, 7 / 16, 3.99 / 16, 7.99 / 16, function(id)
    visited[id] = true
end)
assert(visited[44] and visited[31] and not visited[19], "prepare only the requested ground chunks")
local visits = 0
assert(ns.VisitTerrainDetailFiles("Fixture", 1, 0, 0, 1, 1, function()
    visits = visits + 1
    return false
end) == false and visits == 1, "respect the texture work limit")
print("Native material sampler checks passed")
