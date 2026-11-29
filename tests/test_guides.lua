local collect
local refreshes = 0
local ns = {
    RegisterPinProvider = function(name, provider)
        assert(name == "Guide waypoints" and not collect)
        collect = function()
            local results = {}
            provider({}, function(pin) results[#results + 1] = pin end)
            return results
        end
    end,
    InvalidatePins = function() refreshes = refreshes + 1 end,
}

function hooksecurefunc(object, method, callback)
    local previous = object[method]
    local function finish(...)
        return ...
    end
    object[method] = function(...)
        local arguments = { ... }
        local returns = { previous(...) }
        callback(unpack(arguments))
        return finish(unpack(returns))
    end
end

assert(loadfile("WorldTerrain/Guides.lua"))("WorldTerrain", ns)
assert(#collect() == 0, "standalone without optional addons or libraries")

local registry, positions = {}, {}
local pins = {
    worldmapPinRegistry = registry,
    worldmapPins = positions,
    AddWorldMapIconMap = function(_, owner, icon, mapID, x, y)
        registry[owner] = registry[owner] or {}
        registry[owner][icon] = true
        positions[icon] = { uiMapID = mapID, x = 1200 - 1000 * x, y = -4800 - 2000 * y, instanceID = 1 }
    end,
    RemoveWorldMapIcon = function(_, owner, icon)
        registry[owner][icon] = nil
        positions[icon] = nil
    end,
    RemoveAllWorldMapIcons = function(_, owner)
        for icon in pairs(registry[owner] or {}) do
            positions[icon] = nil
        end
        registry[owner] = nil
    end,
}
local zones = {
    GetZoneCoordinatesFromWorld = function(_, westing, northing, mapID)
        assert(mapID == 1438)
        return (1200 - westing) / 1000, (-4800 - northing) / 2000
    end,
}
function zones:GetZoneCoordinatesFromWorldInstance(westing, northing, instance, mapID)
    assert(instance == 1)
    return self:GetZoneCoordinatesFromWorld(westing, northing, mapID)
end
LibStub = {
    GetLibrary = function(_, name, silent)
        assert(silent)
        if name == "HereBeDragons-Pins-2.0" then return pins end
        if name == "HereBeDragons-2.0" then return zones end
    end,
}
RXPGuides = {}
TomTom = {}
local rxp = { RXPGuides = RXPGuides, settings = { profile = {} }, UpdateMap = function() end }
local bystander = {}
local quest = { questId = 4495, mapTooltip = "Speak with the quest giver" }
local rxpIcon = { activeObject = { elements = { { parent = quest, step = { index = 8, active = true } } } } }
local tomIcon = { uid = { 1429, 0, 1, title = "Boundary", from = "TomTom", worldmap_icon = 999 } }
local bystanderIcon = { uid = tomIcon.uid, activeObject = rxpIcon.activeObject }
assert(#collect() == 0, "empty world pin registry")
pins:AddWorldMapIconMap(rxp, rxpIcon, 1438, 0.609, 0.420)
pins:AddWorldMapIconMap(TomTom, tomIcon, 1429, 0, 1)
pins:AddWorldMapIconMap(bystander, bystanderIcon, 1438, 0.2, 0.2)
assert(refreshes == 2, "only opted-in sources invalidate the pin set")
local function bySource(data)
    local by = {}
    for _, entry in ipairs(data) do
        assert(not by[entry.source])
        by[entry.source] = entry
    end
    return by
end
local shown = bySource(collect())
local route = assert(shown.RestedXP)
assert(route.kind == "route" and route.questID == 4495 and route.label == "Speak with the quest giver")
assert(route.mapID == 1438 and math.abs(route.x - 0.609) < 1e-9 and math.abs(route.y - 0.420) < 1e-9)
assert(shown.TomTom.mapID == 1429 and shown.TomTom.x == 0 and shown.TomTom.y == 1 and shown.TomTom.texture == 999)
assert(shown.TomTom.label == "Boundary")
rxp.settings.profile.disableMapPins = true
rxp.UpdateMap(true)
assert(refreshes == 3 and #collect() == 1 and collect()[1].source == "TomTom")
pins:RemoveWorldMapIcon(TomTom, tomIcon)
assert(refreshes == 4 and #collect() == 0, "hide/clear waypoint removes the 3D pin")
rxp.settings.profile.disableMapPins = false
rxp.UpdateMap(true)
assert(refreshes == 5 and #collect() == 1)
pins:RemoveAllWorldMapIcons(rxp)
assert(refreshes == 6 and #collect() == 0, "reset of a guide removes its 3D pins")
RXPGuides = nil
TomTom = nil
assert(#collect() == 0)
print("Optional RestedXP and TomTom waypoint checks passed")
