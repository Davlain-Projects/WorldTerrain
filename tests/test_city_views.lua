-- Standalone Lua 5.1 tests for the rendered city images.
local TILE_YARDS = 1600 / 3
local available, created, layerOn = true, 0, true
local missingAsset
local textureBinds = 0

local function texture()
    local t = {}
    function t:SetTexture(asset)
        self.asset = asset
        if asset then textureBinds = textureBinds + 1 end
        return available and not (missingAsset and asset and asset:match(missingAsset))
    end
    function t:SetBlockingLoadsRequested(wait) self.wait = wait end
    function t:AddMaskTexture(mask) self.mask = mask end
    function t:SetAllPoints(target) self.target = target end
    function t:SetShown(shown) self.shown = shown end
    function t:ClearAllPoints() self.point = nil end
    function t:SetPoint(...) self.point = { ... } end
    function t:SetSize(w, h) self.width, self.height = w, h end
    return t
end

function CreateFrame()
    created = created + 1
    local f = {}
    function f:SetAllPoints() end
    function f:EnableMouse() end
    function f:SetFrameLevel(level) self.level = level end
    function f:GetFrameLevel() return self.level or 0 end
    function f:CreateTexture() return texture() end
    function f:CreateMaskTexture() return texture() end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:ClearAllPoints() self.point = nil end
    function f:SetPoint(...) self.point = { ... } end
    function f:SetSize(w, h) self.width, self.height = w, h end
    return f
end

local ns = {
    IsPinLayerEnabled = function(key) return key ~= "cityViews" or layerOn end,
    cityViews = { {
        name = "fixture", region = "Kalimdor", x = 40.4, y = 39.1, height = 12,
        width = 780, tall = 450, radius = 325, pitch = 35, columns = 1, rows = 1, directions = 16,
    }, {
        name = "capital", region = "Azeroth", x = 30, y = 48, height = 80,
        width = 1400, tall = 810, radius = 640, pitch = 35, columns = 2, rows = 2, directions = 16,
    } },
}
assert(loadfile("WorldTerrain/CityViews.lua"))("WorldTerrain", ns)

local function near(a, b) return math.abs(a - b) < 1e-6 end

local function newState()
    local state = {
        frame = CreateFrame(), cityLevel = 193, regionKey = "Kalimdor", viewMode = "3d",
        mapStyle = "satellite", objectsEnabled = true,
        camera = { x = 40.5, y = 39.2, height = 30, span = 1, yaw = 0.9, pitch = math.rad(62),
            halfWidth = 600, halfHeight = 300 },
    }
    return state
end

local function refresh(state)
    local camera = state.camera
    camera.scale = 1000 / camera.span
    ns.SnapCityView(state)
    camera.sinYaw, camera.cosYaw = math.sin(camera.yaw), math.cos(camera.yaw)
    camera.sinPitch, camera.cosPitch = math.sin(camera.pitch), math.cos(camera.pitch)
    return ns.DrawCityView(state)
end

-- Where a map position appears on the screen.
local function onScreen(camera, x, y, height)
    local dx, dy = x - camera.x, y - camera.y
    local sinYaw, cosYaw = math.sin(camera.yaw), math.cos(camera.yaw)
    local up = (dx * sinYaw - dy * cosYaw) * math.sin(camera.pitch)
        + (height - camera.height) / TILE_YARDS * math.cos(camera.pitch)
    return camera.halfWidth + (dx * cosYaw + dy * sinYaw) * camera.scale, camera.halfHeight + up * camera.scale
end

-- Releasing the map turns to the nearest direction and shows its image.
local state = newState()
assert(refresh(state))
local step = 2 * math.pi / 16
assert(near(state.camera.yaw, 2 * step) and near(state.camera.pitch, math.rad(35)))
assert(state.cityLayer.images[1].asset:match("CityViews\\fixture_02$") and #state.cityLayer.images == 1)
assert(state.cityLayer.mask.asset:match("fixture_mask%.tga$"))
assert(state.cityLayer.images[1].mask == state.cityLayer.mask and state.cityLayer.mask.target == state.cityLayer.area)
assert(state.cityLayer.holder.shown and state.cityLayer.holder.level == 193)
for _, index in ipairs({ 1, 3 }) do
    local adjacent = state.cityLayer.slots[index + 1].images[1]
    assert(adjacent and adjacent.asset:match(string.format("_%02d$", index))
        and not adjacent.shown and adjacent.wait == false, "opening a city should prepare both neighboring angles")
end
do
    local compact = newState()
    assert(refresh(compact) and #compact.cityLayer.slots == 16)
    local initialBinds = textureBinds
    compact.drag = "LeftButton"
    for bearing = 0, 15 do
        compact.camera.yaw = bearing * step
        assert(refresh(compact) and compact.cityLayer.images[1].wait == true,
            "each shown angle should request blocking loads when promoted")
    end
    assert(textureBinds == initialBinds, "a complete turn must reuse the prepared city images")
end

do
    missingAsset = "fixture_03$"
    local missingNeighbor = newState()
    assert(refresh(missingNeighbor) and missingNeighbor.cityLayer.key == "fixture_02"
        and missingNeighbor.cityLayer.holder.shown, "an unavailable prefetch must leave the visible city intact")
    missingNeighbor.camera.yaw = 3 * step
    assert(not refresh(missingNeighbor) and not missingNeighbor.cityLayer.holder.shown,
        "an unavailable visible direction must fall back to the 3D scene")
    missingAsset = nil
end

-- The image uses exactly the viewer's projection while panning and zooming.
for _, view in ipairs({ { 40.5, 39.2, 1 }, { 40.3, 38.9, 1 }, { 40.45, 39.15, 0.35 } }) do
    local camera = state.camera
    camera.x, camera.y, camera.span = unpack(view)
    camera.height = 30
    state.drag = "RightButton"
    assert(refresh(state), "panning and zooming must keep the image")
    local dx, dy = 40.4 - camera.x, 39.1 - camera.y
    local x = 600 + (dx * camera.cosYaw + dy * camera.sinYaw) * camera.scale
    local y = 300 + ((dx * camera.sinYaw - dy * camera.cosYaw) * camera.sinPitch
        + (12 - 30) / TILE_YARDS * camera.cosPitch) * camera.scale
    local point, image = state.cityLayer.area.point, state.cityLayer.area
    assert(point[1] == "CENTER" and point[3] == "BOTTOMLEFT" and near(point[4], x) and near(point[5], y))
    assert(near(image.width, 780 / TILE_YARDS * camera.scale) and near(image.height, 450 / TILE_YARDS * camera.scale))
    local only = state.cityLayer.images[1]
    assert(near(only.width, image.width) and near(only.height, image.height) and only.point[4] == 0)
end

-- Turning goes from one image to the next and adds up small movements.
do
    local function loaded(key)
        for _, slot in ipairs(state.cityLayer.slots) do
            if slot.key == key then return slot end
        end
    end
    -- Check the image shown and the ones beside it. Return the next one.
    local function checkSides()
        local key = state.cityLayer.key
        assert(loaded(key) and loaded(key).images[1].shown, "the direction shown must stay loaded")
        local index, slot = tonumber(key:match("%d+$"))
        for _, side in ipairs({ -1, 1 }) do
            slot = loaded(string.format("fixture_%02d", (index + side) % 16))
            assert(slot and not slot.images[1].shown, "the next directions must load before they are needed")
        end
        return slot
    end
    local camera, keys = state.camera, {}
    local beforeX, beforeY
    state.drag = "LeftButton"
    for _ = 1, 30 do
        camera.yaw, camera.pitch = camera.yaw + 0.05, camera.pitch + 0.1
        assert(refresh(state) and state.cityLayer.holder.shown, "turning must keep an image on the screen")
        local part = camera.yaw % step
        assert(near(camera.pitch, math.rad(35)) and (near(part, 0) or near(part, step)))
        local key = state.cityLayer.key
        if keys[#keys] ~= key then
            keys[#keys + 1] = key
        end
        assert(checkSides().images[1].wait == false, "preparing an image must not stop the game")
        beforeX, beforeY = beforeX or camera.x, beforeY or camera.y
        assert(near(camera.x, beforeX) and near(camera.y, beforeY), "turning must not move the map")
    end
    assert(table.concat(keys, " ") == "fixture_02 fixture_03 fixture_04 fixture_05 fixture_06")
    -- Turning back past north also keeps the image, and releasing does not turn the camera.
    for _ = 1, 60 do
        camera.yaw = (camera.yaw - 0.05) % (2 * math.pi)
        assert(refresh(state))
        checkSides()
    end
    assert(state.cityLayer.key == "fixture_14")
    local yaw = camera.yaw
    state.drag = nil
    assert(refresh(state) and near(camera.yaw, yaw) and state.cityLayer.key == "fixture_14")
    -- A new turn starts from the direction shown, without leftovers from the last one.
    state.drag = "LeftButton"
    camera.yaw = camera.yaw + 0.15
    assert(refresh(state) and state.cityLayer.key == "fixture_14")
end

-- Releasing uses the nearest direction, also below zero and past a turn.
for _, case in ipairs({ { -0.1, "00" }, { -step, "15" }, { 2 * math.pi + step * 0.9, "01" }, { -4 * math.pi, "00" } }) do
    state.drag, state.camera.yaw = nil, case[1]
    assert(refresh(state) and state.cityLayer.images[1].asset:match("_" .. case[2] .. "$"))
    assert(math.abs(state.camera.yaw - case[1]) <= step / 2 + 1e-9, "snapping must use the shortest turn")
end

-- The overview leaves the camera at a height far from the ground. The city in
-- the middle of the screen must still be found, and turning must keep it there.
for _, height in ipairs({ -600, 900 }) do
    state = newState()
    local camera = state.camera
    local forward = (height - 12) / TILE_YARDS * math.cos(camera.pitch) / math.sin(camera.pitch)
    camera.height = height
    camera.x = 40.4 - forward * math.sin(camera.yaw)
    camera.y = 39.1 + forward * math.cos(camera.yaw)
    camera.scale = 1000
    local x, y = onScreen(camera, 40.4, 39.1, 12)
    assert(near(x, 600) and near(y, 300), "the fixture must start with the city in the middle")
    assert(refresh(state), "the camera height must not hide a city in the middle of the screen")
    x, y = onScreen(camera, 40.4, 39.1, 12)
    assert(near(x, 600) and near(y, 300), "turning to an image must not move the middle of the view")
end

-- A city away from the middle still shows while its center is on the screen.
for _, yaw in ipairs({ 0, 0.9, 2.3, 4 }) do
    state = newState()
    local camera = state.camera
    camera.x, camera.y, camera.height, camera.span, camera.yaw = 41.15, 39.1, 12, 2, yaw
    assert(refresh(state), "a visible city must show its image")
    local x, y = onScreen(camera, 40.4, 39.1, 12)
    assert(x > 0 and x < 1200 and y > 0 and y < 600, "the city must stay on the screen")
end

-- With several cities in view, the one nearest the middle shows.
do
    local first = ns.cityViews[1]
    local neighbor = {}
    for key, value in pairs(first) do neighbor[key] = value end
    neighbor.name, neighbor.x = "neighbor", 41.4
    table.insert(ns.cityViews, 2, neighbor)
    for x, name in pairs({ [40.6] = "fixture", [41.2] = "neighbor" }) do
        state = newState()
        state.camera.x, state.camera.y, state.camera.height, state.camera.span = x, 39.1, 12, 2
        assert(refresh(state) and state.cityLayer.key:match("^" .. name .. "_"))
    end
    table.remove(ns.cityViews, 2)
end

-- Elsewhere the camera stays free.
local function staysFree(change)
    local s = newState()
    change(s)
    assert(not refresh(s) and s.camera.yaw == 0.9 and near(s.camera.pitch, math.rad(62)))
    assert(not s.cityLayer or not s.cityLayer.holder.shown)
end
staysFree(function(s) s.regionKey = "Zephras" end)
staysFree(function(s) s.camera.x = 41.2 end)
staysFree(function(s) s.camera.span = 4 end)
staysFree(function(s) s.viewMode = "2d" end)
staysFree(function(s) s.mapStyle = "painted" end)
staysFree(function(s) s.objectsEnabled = false end)
layerOn = false
staysFree(function() end)
layerOn = true

-- A capital joins four images without gaps, and leaving it hides the extra ones.
state = newState()
state.regionKey, state.camera.x, state.camera.y, state.camera.span = "Azeroth", 30.2, 48.1, 3
assert(refresh(state) and #state.cityLayer.images == 4)
local preparedMultipanel = 0
for _, slot in pairs(state.cityLayer.slots) do
    if slot.key then preparedMultipanel = preparedMultipanel + 1 end
end
assert(preparedMultipanel == 3 and #state.cityLayer.slots <= 4,
    "multi-panel cities should prepare only the current and neighboring angles")
do
    local area, images = state.cityLayer.area, state.cityLayer.images
    for part, offset in ipairs({ { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }) do
        local image = images[part]
        assert(image.asset:match("capital_02_" .. part .. "$") and image.shown and image.mask == state.cityLayer.mask)
        assert(image.point[2] == area and near(image.point[4], offset[1] * area.width / 2)
            and near(image.point[5], -offset[2] * area.height / 2))
        assert(near(image.width * 2, area.width) and near(image.height * 2, area.height))
    end
    state.regionKey, state.camera.x, state.camera.y, state.camera.span = "Kalimdor", 40.5, 39.2, 1
    assert(refresh(state))
    local current = state.cityLayer.images
    assert(current[1].shown and current[1].asset:match("fixture_02$"))
    for _, slot in ipairs(state.cityLayer.slots) do
        for _, image in ipairs(slot.images) do
            assert(image == current[1] or not image.shown
                and (image.asset == nil or image.asset:match("fixture_%d%d$")), "old images must be released")
        end
    end
end

-- Missing files are tried once and keep the ordinary 3D view.
available = false
staysFree(function() end)
state = newState()
refresh(state)
available = true
assert(not refresh(state), "a city with missing files must stay disabled")

-- Hidden maps release their image, and it loads again when needed.
state = newState()
assert(refresh(state))
ns.ReleaseCityView(state)
assert(not state.cityLayer.holder.shown)
for _, slot in ipairs(state.cityLayer.slots) do
    for _, image in ipairs(slot.images) do
        assert(image.asset == nil and not image.shown)
    end
end
assert(refresh(state) and state.cityLayer.images[1].asset)
ns.HideCityView(newState())

ns.cityViews = nil
created = 0
local plain = newState()
assert(not refresh(plain) and created == 1, "a build without images must create nothing")
print("City view snapping, projection, fallback and release checks passed")
