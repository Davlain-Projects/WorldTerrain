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
-- Share of the distance to the nearest screen edge within which a city shows.
local VISIBLE_SHARE = 0.85
-- Multipanel city images use a rolling window. Compact cities can keep
-- a whole turn of single-panel views ready in the background.
local ROLLING_SLOTS = 4
local MAX_SINGLE_PANEL_DIRECTIONS = 16
local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local cos, rad, sin = math.cos, math.rad, math.sin

local function enabled(state)
    return state.viewMode ~= "2d" and state.objectsEnabled and state.mapStyle ~= "painted"
        and (not ns.IsPinLayerEnabled or ns.IsPinLayerEnabled("cityViews"))
end

-- Return the point at a height that appears in the middle of the screen. The
-- camera's own height can be far from the ground, as it is after an overview.
local function getViewCenter(camera, height)
    local forward = (camera.height - height) / TILE_YARDS * cos(camera.pitch) / sin(camera.pitch)
    return camera.x + forward * sin(camera.yaw), camera.y - forward * cos(camera.yaw)
end

-- Find the city nearest the middle of the screen, if the middle is inside the
-- city or the city's center stays on the screen in every rendered direction.
local function findCity(state)
    if type(ns.cityViews) ~= "table" or not enabled(state) then
        return
    end
    local camera, nearest, nearestEdge = state.camera
    for _, city in ipairs(ns.cityViews) do
        if city.region == state.regionKey and not (state.missingCities and state.missingCities[city.name])
            and camera.span * TILE_YARDS <= city.width * MAX_WIDTHS then
            local x, y = getViewCenter(camera, city.height)
            local east, south = (x - city.x) * TILE_YARDS, (y - city.y) * TILE_YARDS
            local distance = sqrt(east * east + south * south)
            local reach = min(camera.halfWidth, camera.halfHeight / sin(rad(city.pitch)))
                / camera.scale * TILE_YARDS * VISIBLE_SHARE
            local edge = distance - city.radius
            if distance <= max(city.radius, reach) and (not nearest or edge < nearestEdge) then
                nearest, nearestEdge = city, edge
            end
        end
    end
    return nearest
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
    -- Large cities use several images, which share one mask over their area.
    local area = CreateFrame("Frame", nil, holder)
    area:EnableMouse(false)
    if not area.CreateMaskTexture then
        holder:Hide()
        return
    end
    local mask = area:CreateMaskTexture()
    mask:SetAllPoints(area)
    return { holder = holder, area = area, mask = mask, slots = {} }
end

local function getImage(layer, slot, part)
    local image = slot.images[part]
    if not image then
        image = layer.area:CreateTexture(nil, "ARTWORK")
        if image.SetSnapToPixelGrid then
            image:SetSnapToPixelGrid(false)
            image:SetTexelSnappingBias(0)
        end
        image:AddMaskTexture(layer.mask)
        slot.images[part] = image
    end
    return image
end

local function releaseSlot(slot)
    for _, image in ipairs(slot.images) do
        image:SetShown(false)
        image:SetTexture(nil)
    end
    slot.key, slot.prepared = nil, nil
end

local function releaseImages(layer)
    for _, slot in pairs(layer.slots) do
        if slot.key then
            releaseSlot(slot)
        end
    end
    layer.key, layer.city, layer.images = nil, nil, nil
    layer.warmed, layer.failedPreloads = nil, nil
    layer.mask:SetTexture(nil)
end

-- Load an image, and show it unless it is only prepared for later. A city with
-- missing files keeps the ordinary 3D view.
local function load(state, city, index, prepare)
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
    local parts, ok = city.columns * city.rows, true
    if layer.city ~= city.name then
        releaseImages(layer)
        layer.city = city.name
        layer.fullTurn = parts == 1 and city.directions <= MAX_SINGLE_PANEL_DIRECTIONS
        layer.slotCount = layer.fullTurn and city.directions or ROLLING_SLOTS
        layer.failedPreloads = {}
        ok = layer.mask:SetTexture(PATH .. city.name .. "_mask.tga",
            "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE") ~= false
    end
    if prepare and layer.failedPreloads[key] then
        return false
    end
    local slotIndex = index % layer.slotCount + 1
    local slot = layer.slots[slotIndex]
    if not slot then
        slot = { images = {} }
        layer.slots[slotIndex] = slot
    end
    if slot.key ~= key then
        for part = 1, parts do
            local file = parts > 1 and key .. "_" .. part or key
            local image = getImage(layer, slot, part)
            image:SetShown(false)
            -- Wait only for the image shown now, so the live view does not flash.
            if image.SetBlockingLoadsRequested then
                image:SetBlockingLoadsRequested(not prepare)
            end
            ok = ok and image:SetTexture(PATH .. file, "CLAMP", "CLAMP", "TRILINEAR") ~= false
        end
        slot.prepared = prepare or nil
    end
    if not ok then
        releaseSlot(slot)
        if prepare then
            layer.failedPreloads[key] = true
            return false
        end
        releaseImages(layer)
        state.missingCities = state.missingCities or {}
        state.missingCities[city.name] = true
        return false
    end
    slot.key = key
    if not prepare then
        if slot.prepared then
            -- The direction may be selected before its background read
            -- finishes. Request a blocking load on promotion without rebinding.
            for part = 1, parts do
                local image = slot.images[part]
                if image.SetBlockingLoadsRequested then
                    image:SetBlockingLoadsRequested(true)
                end
            end
            slot.prepared = nil
        end
        for _, other in pairs(layer.slots) do
            for part, image in ipairs(other.images) do
                image:SetShown(other == slot and part <= parts)
            end
        end
        layer.key, layer.images = key, slot.images
    end
    return true
end

function ns.HideCityView(state)
    if state.cityLayer then
        state.cityLayer.holder:Hide()
    end
end

function ns.ReleaseCityView(state)
    local layer = state.cityLayer
    if layer then
        layer.holder:Hide()
        if layer.city then
            releaseImages(layer)
        end
    end
end

-- Turn the camera to the nearest rendered direction. While the player turns
-- the map, it goes from one image to the next.
function ns.SnapCityView(state)
    local turning = state.drag == "LeftButton"
    local rest = turning and state.cityTurn or 0
    state.cityTurn = nil
    if state.drag and not turning then
        return
    end
    local city = findCity(state)
    if not city then
        return
    end
    local camera = state.camera
    local index, yaw = nearestDirection(city, camera.yaw + rest)
    if load(state, city, index) then
        if turning then
            -- Keep the part of the turn that has not reached the next image.
            state.cityTurn = camera.yaw + rest - yaw
        end
        local layer = state.cityLayer
        if layer.fullTurn then
            if not layer.warmed then
                for direction = 0, city.directions - 1 do
                    load(state, city, direction, true)
                end
                layer.warmed = true
            end
        else
            load(state, city, (index + 1) % city.directions, true)
            load(state, city, (index - 1) % city.directions, true)
        end
        -- Turn around the ground in the middle of the screen, so it stays there.
        camera.x, camera.y = getViewCenter(camera, city.height)
        camera.height = city.height
        camera.yaw, camera.pitch = yaw, rad(city.pitch)
    end
end

-- Place the image over the terrain while the camera matches its direction.
function ns.DrawCityView(state)
    local city, camera = findCity(state), state.camera
    local index, _, offset
    if city then
        index, _, offset = nearestDirection(city, camera.yaw)
    else
        ns.ReleaseCityView(state)
        return false
    end
    if offset > ANGLE_TOLERANCE or abs(camera.pitch - rad(city.pitch)) > ANGLE_TOLERANCE
        or not load(state, city, index) then
        ns.HideCityView(state)
        return false
    end
    local east, south = city.x - camera.x, city.y - camera.y
    local right = east * camera.cosYaw + south * camera.sinYaw
    local forward = east * camera.sinYaw - south * camera.cosYaw
    local up = forward * camera.sinPitch + (city.height - camera.height) / TILE_YARDS * camera.cosPitch
    local scale, layer = camera.scale, state.cityLayer
    local width, height = city.width / TILE_YARDS * scale, city.tall / TILE_YARDS * scale
    layer.area:ClearAllPoints()
    layer.area:SetPoint("CENTER", layer.holder, "BOTTOMLEFT",
        camera.halfWidth + right * scale, camera.halfHeight + up * scale)
    layer.area:SetSize(width, height)
    local partWidth, partHeight = width / city.columns, height / city.rows
    for part = 1, city.columns * city.rows do
        local column, row = (part - 1) % city.columns, floor((part - 1) / city.columns)
        local image = layer.images[part]
        image:ClearAllPoints()
        image:SetPoint("TOPLEFT", layer.area, "TOPLEFT", column * partWidth, -row * partHeight)
        image:SetSize(partWidth, partHeight)
    end
    layer.holder:Show()
    return true
end
