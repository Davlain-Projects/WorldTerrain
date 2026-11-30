-- Standalone Lua 5.1 tests for the rendered city images.
local TILE_YARDS = 1600 / 3
local available, created, layerOn = true, 0, true

local function texture()
    local t = {}
    function t:SetTexture(asset) self.asset = asset return available end
    function t:AddMaskTexture(mask) self.mask = mask end
    function t:SetAllPoints(target) self.target = target end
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
    return f
end

local ns = {
    IsPinLayerEnabled = function(key) return key ~= "cityViews" or layerOn end,
    cityViews = { {
        name = "fixture", region = "Kalimdor", x = 40.4, y = 39.1, height = 12,
        width = 780, tall = 450, radius = 325, pitch = 35, directions = 16,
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

-- Releasing the map turns to the nearest direction and shows its image.
local state = newState()
assert(refresh(state))
local step = 2 * math.pi / 16
assert(near(state.camera.yaw, 2 * step) and near(state.camera.pitch, math.rad(35)))
assert(state.cityLayer.image.asset:match("CityViews\\fixture_02$"))
assert(state.cityLayer.mask.asset:match("fixture_mask%.tga$"))
assert(state.cityLayer.image.mask == state.cityLayer.mask and state.cityLayer.mask.target == state.cityLayer.image)
assert(state.cityLayer.holder.shown and state.cityLayer.holder.level == 193)

-- The image uses exactly the viewer's projection while panning and zooming.
for _, view in ipairs({ { 40.5, 39.2, 1 }, { 40.3, 38.9, 1 }, { 40.45, 39.15, 0.35 } }) do
    local camera = state.camera
    camera.x, camera.y, camera.span = unpack(view)
    state.drag = "RightButton"
    assert(refresh(state), "panning and zooming must keep the image")
    local dx, dy = 40.4 - camera.x, 39.1 - camera.y
    local x = 600 + (dx * camera.cosYaw + dy * camera.sinYaw) * camera.scale
    local y = 300 + ((dx * camera.sinYaw - dy * camera.cosYaw) * camera.sinPitch
        + (12 - 30) / TILE_YARDS * camera.cosPitch) * camera.scale
    local point, image = state.cityLayer.image.point, state.cityLayer.image
    assert(point[1] == "CENTER" and point[3] == "BOTTOMLEFT" and near(point[4], x) and near(point[5], y))
    assert(near(image.width, 780 / TILE_YARDS * camera.scale) and near(image.height, 450 / TILE_YARDS * camera.scale))
end

-- Turning shows the live 3D model, and releasing snaps again, also below zero and past a turn.
state.drag, state.camera.yaw = "LeftButton", 2 * step + 0.1
assert(not refresh(state) and not state.cityLayer.holder.shown)
assert(near(state.camera.yaw, 2 * step + 0.1), "the camera must stay free while it turns")
for _, case in ipairs({ { -0.1, "00" }, { -step, "15" }, { 2 * math.pi + step * 0.9, "01" }, { -4 * math.pi, "00" } }) do
    state.drag, state.camera.yaw = nil, case[1]
    assert(refresh(state) and state.cityLayer.image.asset:match("_" .. case[2] .. "$"))
    assert(math.abs(state.camera.yaw - case[1]) <= step / 2 + 1e-9, "snapping must use the shortest turn")
end

-- Elsewhere the camera stays free.
local function staysFree(change)
    local s = newState()
    change(s)
    assert(not refresh(s) and s.camera.yaw == 0.9 and near(s.camera.pitch, math.rad(62)))
    assert(not s.cityLayer or not s.cityLayer.holder.shown)
end
staysFree(function(s) s.regionKey = "Azeroth" end)
staysFree(function(s) s.camera.x = 41.2 end)
staysFree(function(s) s.camera.span = 4 end)
staysFree(function(s) s.viewMode = "2d" end)
staysFree(function(s) s.mapStyle = "painted" end)
staysFree(function(s) s.objectsEnabled = false end)
layerOn = false
staysFree(function() end)
layerOn = true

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
assert(state.cityLayer.image.asset == nil and not state.cityLayer.holder.shown)
assert(refresh(state) and state.cityLayer.image.asset)
ns.HideCityView(newState())

ns.cityViews = nil
created = 0
local plain = newState()
assert(not refresh(plain) and created == 1, "a build without images must create nothing")
print("City view snapping, projection, fallback and release checks passed")
