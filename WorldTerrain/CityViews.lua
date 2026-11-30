local _, ns = ...

-- Detailed city images rendered from the addon's own camera directions. The
-- camera has no perspective, so an image follows the terrain exactly while
-- the map is panned or zoomed. Only its direction and tilt are fixed.
local TILE_YARDS = 1600 / 3
local TURN = 2 * math.pi
local PATH = "Interface\\AddOns\\WorldTerrain\\CityViews\\"
-- Use an image until the visible span reaches this many image widths.
local MAX_WIDTHS = 2.2
local ANGLE_TOLERANCE = 1e-4
local abs, floor, sqrt, rad = math.abs, math.floor, math.sqrt, math.rad

local function enabled(state)
    return state.viewMode ~= "2d" and state.objectsEnabled and state.mapStyle ~= "painted"
        and (not ns.IsPinLayerEnabled or ns.IsPinLayerEnabled("cityViews"))
end

local function findCity(state)
    if type(ns.cityViews) ~= "table" or not enabled(state) then
        return
    end
    local camera = state.camera
    for _, city in ipairs(ns.cityViews) do
        if city.region == state.regionKey and not (state.missingCities and state.missingCities[city.name])
            and camera.span * TILE_YARDS <= city.width * MAX_WIDTHS then
            local east, south = (camera.x - city.x) * TILE_YARDS, (camera.y - city.y) * TILE_YARDS
            if sqrt(east * east + south * south) <= city.radius then
                return city
            end
        end
    end
end

-- Return the nearest rendered direction and how far the camera is from it.
local function nearestDirection(city, yaw)
    local step = TURN / city.directions
    local index = floor(yaw / step + 0.5)
    return index % city.directions, index * step, abs(yaw - index * step)
end

local function createLayer(state)
    local holder = CreateFrame("Frame", nil, state.frame)
    holder:SetAllPoints()
    holder:EnableMouse(false)
    holder:SetFrameLevel(state.cityLevel or state.frame:GetFrameLevel() + 1)
    local image = holder:CreateTexture(nil, "ARTWORK")
    if not holder.CreateMaskTexture or not image.AddMaskTexture then
        holder:Hide()
        return
    end
    local mask = holder:CreateMaskTexture()
    mask:SetAllPoints(image)
    image:AddMaskTexture(mask)
    return { holder = holder, image = image, mask = mask }
end

-- Load an image. A city with missing files keeps the ordinary 3D view.
local function load(state, city, index)
    local layer = state.cityLayer
    if layer == nil then
        layer = createLayer(state) or false
        state.cityLayer = layer
    end
    if not layer then
        return false
    end
    local key = string.format("%s_%02d", city.name, index)
    if layer.key == key then
        return true
    end
    layer.key = nil
    local ok = layer.image:SetTexture(PATH .. key, "CLAMP", "CLAMP", "TRILINEAR") ~= false
        and layer.mask:SetTexture(PATH .. city.name .. "_mask.tga",
            "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE") ~= false
    if not ok then
        state.missingCities = state.missingCities or {}
        state.missingCities[city.name] = true
        return false
    end
    layer.key = key
    return true
end

function ns.HideCityView(state)
    if state.cityLayer then
        state.cityLayer.holder:Hide()
    end
end

function ns.ReleaseCityView(state)
    if state.cityLayer and state.cityLayer.key then
        state.cityLayer.holder:Hide()
        state.cityLayer.image:SetTexture(nil)
        state.cityLayer.key = nil
    end
end

-- Turn a camera that has stopped toward the nearest rendered direction.
function ns.SnapCityView(state)
    if state.drag then
        return
    end
    local city = findCity(state)
    if not city then
        return
    end
    local camera = state.camera
    local index, yaw = nearestDirection(city, camera.yaw)
    if load(state, city, index) then
        camera.yaw, camera.pitch = yaw, rad(city.pitch)
    end
end

-- Place the image over the terrain while the camera matches its direction.
function ns.DrawCityView(state)
    local city, camera = findCity(state), state.camera
    local index, _, offset
    if city then
        index, _, offset = nearestDirection(city, camera.yaw)
    end
    if not city or offset > ANGLE_TOLERANCE or abs(camera.pitch - rad(city.pitch)) > ANGLE_TOLERANCE
        or not load(state, city, index) then
        ns.HideCityView(state)
        return false
    end
    local east, south = city.x - camera.x, city.y - camera.y
    local right = east * camera.cosYaw + south * camera.sinYaw
    local forward = east * camera.sinYaw - south * camera.cosYaw
    local up = forward * camera.sinPitch + (city.height - camera.height) / TILE_YARDS * camera.cosPitch
    local scale, layer = camera.scale, state.cityLayer
    layer.image:ClearAllPoints()
    layer.image:SetPoint("CENTER", layer.holder, "BOTTOMLEFT",
        camera.halfWidth + right * scale, camera.halfHeight + up * scale)
    layer.image:SetSize(city.width / TILE_YARDS * scale, city.tall / TILE_YARDS * scale)
    layer.holder:Show()
    return true
end
