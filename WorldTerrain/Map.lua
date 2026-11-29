local _, addon = ...

local SPAN_YARDS = 64 * 1600 / 3
local ORIGIN_YARDS = SPAN_YARDS / 2
local PLAYER_REFRESH_SECONDS = 0.25
local LABEL_LIMIT = 9

local locale = GetLocale()
local spanish = locale == "esES" or locale == "esMX"
local text = spanish and {
    title = "Relieve 3D",
    show = "Ver el relieve en 3D",
    hide = "Volver al mapa 2D",
    region = "Elegir región",
    extraRegions = "Otros terrenos del cliente",
    locate = "Mi ubicación",
    locateTip = "Centrar la vista en tu personaje",
    reset = "Restablecer",
    resetTip = "Volver al ángulo y al zoom iniciales",
    zoomIn = "Acercar",
    zoomOut = "Alejar",
    layers = "Marcas",
    layersTip = "Filtra misiones, PNJ y guías. Acércate para ver los PNJ. Solo aparecen lugares con coordenadas de mapa.",
    objectsOn = "Objetos: sí",
    objectsOff = "Objetos: no",
    objectsTipOn = "Oculta las construcciones y los objetos 3D. El relieve sigue visible. Acércate para ver los objetos cuando están activados.",
    objectsTipOff = "Muestra las construcciones y los objetos 3D. Acércate para verlos sobre el terreno.",
    filters = { quests = "Misiones", npcs = "NPC", npcModels = "PNJ en 3D", guides = "Guías", labels = "Nombres al acercar" },
    pinKinds = { quest = "Misión activa", start = "Inicio de misión", ["end"] = "Entrega de misión", npc = "Ubicación de PNJ", route = "Paso de guía" },
    pinWatched = "En seguimiento",
    pinInspect = "Acercarse al PNJ",
    pinInspectShift = "Mayús + clic para acercarse al PNJ",
    pinFocusQuest = "Clic para centrar el mapa en la misión",
    pinFocusQuestShift = "Mayús + clic para centrar el mapa en la misión",
    pinNearby = "Cerca de aquí",
    pinMore = "+ %d más",
    pinUnavailable = "Misiones activas sin ubicación en esta vista",
    pinEmpty = "No hay marcas visibles aquí.",
    help = "Arrastra para girar e inclinar  ·  Clic derecho y arrastra para desplazar  ·  Rueda para acercar",
    compactHelp = "Gira al arrastrar · Clic der. mueve · Rueda acerca",
    empty = "No hay datos de relieve instalados.",
    world = "Elige una región para explorar. Estás viendo %s.",
    missing = "Sin relieve para el mapa abierto. Estás viendo %s.",
} or {
    title = "3D Terrain",
    show = "Show 3D terrain",
    hide = "Return to the 2D map",
    region = "Choose region",
    extraRegions = "Other client terrain",
    locate = "My location",
    locateTip = "Center the view on your character",
    reset = "Reset",
    resetTip = "Restore the starting camera angle and zoom",
    zoomIn = "Zoom in",
    zoomOut = "Zoom out",
    layers = "Markers",
    layersTip = "Filter quests, NPCs and guides. Zoom in to see NPCs. Markers require a known map location.",
    objectsOn = "Objects: On",
    objectsOff = "Objects: Off",
    objectsTipOn = "Hide buildings and 3D objects. Terrain elevation stays visible. Zoom in to see objects when enabled.",
    objectsTipOff = "Show buildings and 3D objects. Zoom in to see them rise above the terrain.",
    filters = { quests = "Quests", npcs = "NPCs", npcModels = "3D NPCs", guides = "Guides", labels = "Names when zoomed in" },
    pinKinds = { quest = "Active quest", start = "Quest start", ["end"] = "Quest turn-in", npc = "NPC location", route = "Guide step" },
    pinWatched = "Watched quest",
    pinInspect = "Zoom in on this NPC",
    pinInspectShift = "Shift-click to zoom in on this NPC",
    pinFocusQuest = "Click to center the map on this quest",
    pinFocusQuestShift = "Shift-click to center the map on this quest",
    pinNearby = "Near this spot",
    pinMore = "+ %d more",
    pinUnavailable = "Active quests without a location in this view",
    pinEmpty = "No markers are visible here.",
    help = "Drag to orbit and tilt  ·  Right-drag to pan  ·  Scroll to zoom",
    compactHelp = "Drag to orbit · Right-drag to pan · Scroll to zoom",
    empty = "No elevation data is installed.",
    world = "Choose a region to explore. Showing %s.",
    missing = "Terrain is unavailable for the open map. Showing %s.",
}

local localizedRegions = {
    Azeroth = spanish and "Reinos del Este" or "Eastern Kingdoms",
    Kalimdor = "Kalimdor",
}

local function plain(value)
    return not issecretvalue or not issecretvalue(value)
end

local function isNumber(value)
    return plain(value) and type(value) == "number" and value == value
        and value > -math.huge and value < math.huge
end

local function mapInfo(mapID)
    if isNumber(mapID) and C_Map and C_Map.GetMapInfo then
        local info = C_Map.GetMapInfo(mapID)
        if plain(info) then
            return info
        end
    end
end

local function pickTitle(key, dataset)
    local info = mapInfo(dataset.uiMapID)
    if info and plain(info.name) and type(info.name) == "string" and info.name ~= "" then
        return info.name
    end
    return localizedRegions[key] or (spanish and dataset.titleES) or dataset.title or key
end

local function collectRegions()
    local regions = {}
    for key, dataset in pairs(addon.terrain or {}) do
        if type(dataset.tiles) == "table" and next(dataset.tiles) then
            regions[#regions + 1] = {
                key = key,
                title = pickTitle(key, dataset),
                uiMapID = dataset.uiMapID,
                continentID = dataset.continentID,
                worldBounds = dataset.worldBounds,
                zones = dataset.zones,
            }
        end
    end
    table.sort(regions, function(left, right)
        if (left.uiMapID ~= nil) ~= (right.uiMapID ~= nil) then
            return left.uiMapID ~= nil
        end
        return left.title == right.title and left.key < right.key or left.title < right.title
    end)
    return regions
end

local function usesWorldPosition(info)
    local mapType = Enum and Enum.UIMapType
    if not info or not mapType or not plain(info.mapType) then
        return false
    end
    return info.mapType == mapType.Continent or info.mapType == mapType.Zone
        or info.mapType == mapType.Orphan
end

local function worldPosition(mapID, position)
    if not C_Map or not C_Map.GetWorldPosFromMapPos or not plain(position) or not position then
        return
    end
    local continentID, coordinates = C_Map.GetWorldPosFromMapPos(mapID, position)
    if not isNumber(continentID) or not plain(coordinates) or not coordinates then
        return
    end
    -- C_Map vectors describe northing in x and westing in y.
    local northing, westing = coordinates:GetXY()
    if isNumber(northing) and isNumber(westing) then
        return continentID, westing, northing
    end
end

local function worldGridBounds(region)
    local bounds = region.worldBounds
    if bounds then
        return bounds.left or ORIGIN_YARDS, bounds.top or ORIGIN_YARDS,
            bounds.right or -ORIGIN_YARDS, bounds.bottom or -ORIGIN_YARDS
    end
    return ORIGIN_YARDS, ORIGIN_YARDS, -ORIGIN_YARDS, -ORIGIN_YARDS
end

local function gridPosition(region, westing, northing)
    local left, top, right, bottom = worldGridBounds(region)
    local x = (westing - left) / (right - left)
    local y = (northing - top) / (bottom - top)
    if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
        return x, y
    end
end

local function pinGridPosition(region, mapID, x, y)
    local transforms = region.pinTransforms
    if not transforms then
        transforms = {}
        region.pinTransforms = transforms
    end
    local transform = transforms[mapID]
    if transform == nil then
        local mapA, westA, northA = worldPosition(mapID, CreateVector2D(0, 0))
        local mapB, westB, northB = worldPosition(mapID, CreateVector2D(1, 1))
        local middle, westMiddle, northMiddle = worldPosition(mapID, CreateVector2D(0.5, 0.5))
        transform = false
        if mapA and mapA == region.continentID and mapB == mapA and middle == mapA
            and math.abs(westMiddle - (westA + westB) * 0.5) < 0.05
            and math.abs(northMiddle - (northA + northB) * 0.5) < 0.05 then
            transform = { westA, northA, westB - westA, northB - northA }
        end
        transforms[mapID] = transform
    end
    if transform then
        return gridPosition(region, transform[1] + x * transform[3], transform[2] + y * transform[4])
    end
    local continentID, westing, northing = worldPosition(mapID, CreateVector2D(x, y))
    if continentID and continentID == region.continentID then
        return gridPosition(region, westing, northing)
    end
end

local function combatLocked()
    return InCombatLockdown and InCombatLockdown()
end

local function onMap(mapID, continentID, worldPoint)
    if not C_Map.GetMapPosFromWorldPos or not isNumber(mapID) then
        return
    end
    local resolved, position = C_Map.GetMapPosFromWorldPos(continentID, worldPoint, mapID)
    if not isNumber(resolved) or resolved ~= mapID or not plain(position) or not position then
        return
    end
    local x, y = position:GetXY()
    if isNumber(x) and isNumber(y) and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
        return x, y
    end
end

local function canDisplayMap(mapID)
    local layers = C_Map.GetMapArtLayers and C_Map.GetMapArtLayers(mapID)
    return plain(layers) and type(layers) == "table" and #layers > 0
end

local function returnToNativeMap(map, scroll, region, x, y, span, regionChosen)
    if combatLocked() or not C_Map or not region or not isNumber(region.uiMapID)
        or not isNumber(region.continentID) or not isNumber(x) or not isNumber(y) then
        return
    end
    local left, top, right, bottom = worldGridBounds(region)
    local worldPoint = CreateVector2D(top + y * (bottom - top), left + x * (right - left))
    local currentMapID = map:GetMapID()
    local target = region.uiMapID
    local mapX, mapY
    local currentInfo = mapInfo(currentMapID)
    if currentInfo and usesWorldPosition(currentInfo) and currentInfo.mapType ~= Enum.UIMapType.Continent then
        mapX, mapY = onMap(currentMapID, region.continentID, worldPoint)
        if mapX then
            target = currentMapID
        end
    end
    if not mapX then
        mapX, mapY = onMap(target, region.continentID, worldPoint)
        if mapX and isNumber(span) and span < 12 and C_Map.GetMapInfoAtPosition then
            local child = C_Map.GetMapInfoAtPosition(target, mapX, mapY)
            if plain(child) and child and usesWorldPosition(child) and isNumber(child.mapID)
                and child.mapID ~= target and canDisplayMap(child.mapID) then
                local childX, childY = onMap(child.mapID, region.continentID, worldPoint)
                if childX then
                    target, mapX, mapY = child.mapID, childX, childY
                end
            end
        end
    end
    if not mapX and not regionChosen then
        return
    end
    if not isNumber(currentMapID) or target ~= currentMapID then
        if not map.SetMapID or not canDisplayMap(target) then
            return
        end
        map:SetMapID(target)
        if map:GetMapID() ~= target then
            return
        end
    end
    if not mapX or not map.InstantPanAndZoom or not scroll.HasZoomLevels or not scroll:HasZoomLevels() then
        return
    end
    local minScale, maxScale = scroll:GetScaleForMinZoom(), scroll:GetScaleForMaxZoom()
    if not isNumber(minScale) or not isNumber(maxScale) or maxScale <= minScale then
        return
    end
    local width = C_Map.GetMapWorldSize and C_Map.GetMapWorldSize(target)
    local scale = scroll:GetCanvasScale()
    if isNumber(width) and width > 0 and isNumber(span) and span > 0 then
        scale = minScale * width / (span * SPAN_YARDS / 64)
    end
    scale = math.max(minScale, math.min(maxScale, scale))
    local x1, x2, y1, y2 = scroll:CalculateScrollExtentsAtScale(scale)
    if mapX < x1 or mapX > x2 or mapY < y1 or mapY > y2 then
        scale = maxScale
    end
    map:InstantPanAndZoom(scale, mapX, mapY, true)
end

local function regionPosition(regions, mapID, position)
    local continentID, westing, northing = worldPosition(mapID, position)
    if not continentID then
        return
    end
    for _, region in ipairs(regions) do
        if region.continentID == continentID then
            local x, y = gridPosition(region, westing, northing)
            if x then
                return region, x, y
            end
        end
    end
end

local function selectedMapView(regions, mapID)
    if not isNumber(mapID) then
        return
    end
    for _, region in ipairs(regions) do
        if region.uiMapID == mapID then
            return region
        end
    end
    local info = mapInfo(mapID)
    if not usesWorldPosition(info) then
        return
    end
    local region, x, y = regionPosition(regions, mapID, CreateVector2D(0.5, 0.5))
    if not region then
        return
    end
    if info.mapType == Enum.UIMapType.Continent then
        return region
    end
    local span
    if C_Map.GetMapWorldSize then
        local width, height = C_Map.GetMapWorldSize(mapID)
        if isNumber(width) and isNumber(height) and width > 0 and height > 0 then
            span = math.max(width, height) / (SPAN_YARDS / 64)
        end
    end
    return region, x, y, span
end

local function isWorldOverview(mapID)
    local info = mapInfo(mapID)
    local mapType = Enum and Enum.UIMapType
    return info and mapType and plain(info.mapType) and info.mapType == mapType.World
end

local function playerPosition(regions)
    if combatLocked() or not C_Map or not C_Map.GetBestMapForUnit or not C_Map.GetPlayerMapPosition then
        return
    end
    local mapID = C_Map.GetBestMapForUnit("player")
    if not isNumber(mapID) then
        return
    end
    if usesWorldPosition(mapInfo(mapID)) then
        return regionPosition(regions, mapID, C_Map.GetPlayerMapPosition(mapID, "player"))
    end
    for _, region in ipairs(regions) do
        if region.uiMapID == mapID then
            return regionPosition(regions, mapID, C_Map.GetPlayerMapPosition(mapID, "player"))
        end
    end
end

local function setTooltip(button, label)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(type(label) == "function" and label() or label, 1, 0.94, 0.82, 1, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
end

local NAV_ART = [[Interface\HelpFrame\CS_HelpTextures_Tile]]
local SQUARE_ART = [[Interface\Buttons\SquareButtonTextures]]

local function navTexture(texture, top, bottom)
    if texture then
        texture:SetTexture(NAV_ART)
        texture:SetTexCoord(0, 1, top, bottom)
    end
end

local function makeButton(name, parent, label, width, tooltip)
    local button = CreateFrame("Button", name, parent)
    button:SetSize(width, 23)
    local caption = button:CreateFontString(name .. "Text", "OVERLAY", "GameFontNormal")
    caption:SetAllPoints()
    button:SetFontString(caption)
    button:SetNormalFontObject(GameFontNormal)
    button:SetHighlightFontObject(GameFontHighlight)
    button:SetDisabledFontObject(GameFontDisable)
    button:SetText(label)
    -- Use the map's navigation materials, with their native pressed state.
    -- The compact addon controls retain their own text, layout and actions.
    button:SetNormalTexture(NAV_ART)
    button:SetPushedTexture(NAV_ART)
    button:SetDisabledTexture(NAV_ART)
    navTexture(button:GetNormalTexture(), 0.0625, 0.12109375)
    navTexture(button:GetPushedTexture(), 0.125, 0.18359375)
    local disabled = button:GetDisabledTexture()
    if disabled then
        navTexture(disabled, 0.0625, 0.12109375)
        disabled:SetVertexColor(0.52, 0.52, 0.52)
    end
    button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
    button:SetMotionScriptsWhileDisabled(true)
    if tooltip then
        setTooltip(button, tooltip)
    end
    return button
end

local function makeZoomButton(name, parent, zoomIn, tooltip)
    local label = zoomIn and "+" or "-"
    local button = makeButton(name, parent, label, 28, tooltip)
    local icon = button:CreateTexture(nil, "ARTWORK")
    local texture = zoomIn and [[Interface\Buttons\UI-PlusButton-Up]]
        or [[Interface\Buttons\UI-MinusButton-Up]]
    if icon:SetTexture(texture) ~= false then
        icon:SetSize(16, 16)
        icon:SetPoint("CENTER")
        button:GetFontString():SetAlpha(0)
    end
    return button
end

local function background(frame, r, g, b)
    local fill = frame:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(r, g, b, 1)
end

local function navigationTrim(frame, onTop)
    local strip = frame:CreateTexture(nil, "ARTWORK")
    if onTop then
        strip:SetPoint("TOPLEFT")
        strip:SetPoint("TOPRIGHT")
    else
        strip:SetPoint("BOTTOMLEFT")
        strip:SetPoint("BOTTOMRIGHT")
    end
    strip:SetHeight(4)
    navTexture(strip, 0.2578125, 0.265625)
end

local function objectsEnabled()
    return type(WorldTerrainSettings) ~= "table" or WorldTerrainSettings.objects ~= false
end

local function resolveZoneNames(region)
    if region.zoneNames then
        return region.zoneNames
    end
    local names = {}
    for _, position in ipairs(region.zones or {}) do
        local info = mapInfo(position[1])
        if info and plain(info.name) and type(info.name) == "string" and info.name ~= "" then
            names[#names + 1] = { name = info.name, x = position[2], y = position[3] }
        end
    end
    region.zoneNames = names
    return names
end

local function attachZoneLabels(viewer, getActiveRegion, hasPinInRect)
    local layer = viewer:GetAnnotationLayer()
    local labels = {}
    local visibleCount = 0
    local widths = {}

    local function getLabel(index)
        local label = labels[index]
        if not label then
            label = layer:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            label:SetTextColor(0.98, 0.93, 0.80)
            label:SetShadowColor(0.02, 0.03, 0.04, 1)
            label:SetShadowOffset(1, -1)
            labels[index] = label
        end
        return label
    end

    local function showVisibleLabels()
        local region = getActiveRegion()
        local span = viewer:GetViewSpan()
        if not region or not span or span < 3 then
            return 0
        end
        local width, height = viewer:GetSize()
        local candidates = {}
        for _, zone in ipairs(resolveZoneNames(region)) do
            local x, y = viewer:ProjectMapPoint(zone.x, zone.y)
            if x and y > 15 and y < height - 15 then
                local dx, dy = x - width / 2, y - height / 2
                candidates[#candidates + 1] = { x = x, y = y, score = dx * dx + dy * dy, name = zone.name }
            end
        end
        table.sort(candidates, function(left, right)
            return left.score == right.score and left.name < right.name or left.score < right.score
        end)
        local placed = {}
        for _, candidate in ipairs(candidates) do
            local label = getLabel(#placed + 1)
            local name, x, y = candidate.name, candidate.x, candidate.y
            local halfWidth = widths[name]
            if not halfWidth then
                label:SetText(name)
                halfWidth = label:GetStringWidth() / 2 + 6
                widths[name] = halfWidth
            end
            if x - halfWidth > 8 and x + halfWidth < width - 8
                and not hasPinInRect(x - halfWidth, y - 10, x + halfWidth, y + 10)
                and (y < height - 57 or x + halfWidth < width - 56) then
                local overlaps
                for _, previous in ipairs(placed) do
                    if math.abs(y - previous.y) < 21 and math.abs(x - previous.x) < halfWidth + previous.halfWidth then
                        overlaps = true
                        break
                    end
                end
                if not overlaps then
                    placed[#placed + 1] = { x = x, y = y, halfWidth = halfWidth }
                    label:SetText(name)
                    label:ClearAllPoints()
                    label:SetPoint("CENTER", layer, "BOTTOMLEFT", x, y)
                    label:Show()
                    if #placed == LABEL_LIMIT then
                        break
                    end
                end
            end
        end
        return #placed
    end

    function viewer:OnViewChanged()
        local count = showVisibleLabels()
        for index = count + 1, #labels do
            labels[index]:Hide()
        end
        visibleCount = count
    end

    return function()
        for index = 1, visibleCount do
            labels[index]:Hide()
        end
        visibleCount = 0
    end
end

local function installOnMap(map, buttonAnchor, canvas)
    local regions = collectRegions()
    local defaultRegion = regions[1]
    for _, region in ipairs(regions) do
        if region.key == "Azeroth" then
            defaultRegion = region
            break
        end
    end
    local activeRegion
    local lastMapID
    local markedRegion, markedX, markedY
    local firstX, firstY, firstSpan, chosenRegion
    local refreshElapsed = 0
    local toggle = makeButton("WorldTerrainToggle", buttonAnchor, "3D", 44)
    local maximize = buttonAnchor.MaximizeMinimizeFrame
    -- The stock map title and border are separate overlay frames.
    toggle:SetFrameStrata("DIALOG")
    toggle:SetFrameLevel(math.max(buttonAnchor:GetFrameLevel(),
        maximize and maximize:GetFrameLevel() or 0) + 2)
    if maximize then
        toggle:SetPoint("RIGHT", maximize, "LEFT", -5, 0)
    else
        toggle:SetPoint("TOPRIGHT", buttonAnchor, "TOPRIGHT", -44, -3)
    end
    setTooltip(toggle, function()
        return toggle:GetText() == "3D" and text.show or text.hide
    end)

    local overlay = CreateFrame("Frame", "WorldTerrainOverlay", map)
    overlay:SetAllPoints(canvas)
    overlay:SetFrameStrata("DIALOG")
    overlay:EnableMouse(true)
    overlay:Hide()
    background(overlay, 0.05, 0.075, 0.09)

    local toolbar = CreateFrame("Frame", nil, overlay)
    toolbar:SetPoint("TOPLEFT")
    toolbar:SetPoint("TOPRIGHT")
    toolbar:SetHeight(37)
    background(toolbar, 0.086, 0.065, 0.045)
    navigationTrim(toolbar, false)

    local selector = makeButton("WorldTerrainRegion", toolbar, text.region, 164, text.region)
    selector:SetPoint("TOPLEFT", toolbar, "TOPLEFT", 10, -7)
    local regionText = selector:GetFontString()
    regionText:ClearAllPoints()
    regionText:SetPoint("LEFT", selector, "LEFT", 8, 0)
    regionText:SetPoint("RIGHT", selector, "RIGHT", -21, 0)
    regionText:SetJustifyH("LEFT")
    regionText:SetWordWrap(false)
    local arrow = selector:CreateTexture(nil, "ARTWORK")
    arrow:SetPoint("RIGHT", selector, "RIGHT", -5, -1)
    arrow:SetSize(12, 12)
    arrow:SetTexture(SQUARE_ART)
    arrow:SetTexCoord(0.453125, 0.640625, 0.203125, 0.015625)
    setTooltip(selector, function()
        return activeRegion and (text.region .. " · " .. activeRegion.title) or text.region
    end)
    local layers = makeButton("WorldTerrainLayers", toolbar, text.layers, 90, text.layersTip)
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("Map-Filter-Button") then
        local icon = layers:CreateTexture(nil, "ARTWORK")
        icon:SetAtlas("Map-Filter-Button")
        icon:SetSize(14, 14)
        icon:SetPoint("LEFT", layers, "LEFT", 6, 0)
        local label = layers:GetFontString()
        label:ClearAllPoints()
        label:SetPoint("LEFT", layers, "LEFT", 24, 0)
        label:SetPoint("RIGHT", layers, "RIGHT", -5, 0)
    end
    local objects = makeButton("WorldTerrainObjects", toolbar, text.objectsOn, 82)
    local zoomOut = makeZoomButton("WorldTerrainZoomOut", toolbar, false, text.zoomOut)
    local zoomIn = makeZoomButton("WorldTerrainZoomIn", toolbar, true, text.zoomIn)
    zoomIn:SetPoint("RIGHT", zoomOut, "LEFT", -4, 0)
    local reset = makeButton("WorldTerrainReset", toolbar, text.reset, 92, text.resetTip)
    reset:SetPoint("RIGHT", zoomIn, "LEFT", -6, 0)
    local locate = makeButton("WorldTerrainLocate", toolbar, text.locate, 102, text.locateTip)

    local compact
    local hint
    local function layoutToolbar(width)
        local narrow = width < 644
        selector:SetWidth(narrow and width > 0 and math.max(90, math.min(164, width - 203)) or 164)
        if compact == narrow then
            return
        end
        compact = narrow
        if hint then
            hint:SetText(narrow and text.compactHelp or text.help)
        end
        toolbar:SetHeight(narrow and 64 or 37)
        zoomOut:ClearAllPoints()
        zoomOut:SetPoint("TOPRIGHT", toolbar, "TOPRIGHT", -10, narrow and -34 or -7)
        locate:ClearAllPoints()
        layers:ClearAllPoints()
        objects:ClearAllPoints()
        if narrow then
            locate:SetPoint("TOPLEFT", toolbar, "TOPLEFT", 10, -34)
            layers:SetPoint("TOPRIGHT", toolbar, "TOPRIGHT", -10, -7)
            objects:SetPoint("RIGHT", layers, "LEFT", -5, 0)
        else
            locate:SetPoint("RIGHT", reset, "LEFT", -6, 0)
            layers:SetPoint("LEFT", selector, "RIGHT", 6, 0)
            objects:SetPoint("LEFT", layers, "RIGHT", 6, 0)
        end
    end
    layoutToolbar(overlay:GetWidth())

    local footer = CreateFrame("Frame", nil, overlay)
    footer:SetPoint("BOTTOMLEFT")
    footer:SetPoint("BOTTOMRIGHT")
    footer:SetHeight(28)
    background(footer, 0.086, 0.065, 0.045)
    navigationTrim(footer, true)
    hint = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("BOTTOMLEFT", footer, "BOTTOMLEFT", 10, 6)
    hint:SetPoint("BOTTOMRIGHT", footer, "BOTTOMRIGHT", -10, 6)
    hint:SetJustifyH("CENTER")
    hint:SetText(compact and text.compactHelp or text.help)
    local status = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("TOPLEFT", footer, "TOPLEFT", 10, -6)
    status:SetPoint("TOPRIGHT", footer, "TOPRIGHT", -10, -6)
    status:SetTextColor(0.97, 0.77, 0.41)
    status:SetJustifyH("CENTER")
    status:Hide()

    local viewer = addon.CreateViewer(overlay)
    viewer:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT")
    viewer:SetPoint("BOTTOMRIGHT", footer, "TOPRIGHT")
    local function updateObjects()
        if viewer.SetObjectsEnabled then
            local enabled = objectsEnabled()
            viewer:SetObjectsEnabled(enabled)
            objects:SetText(enabled and text.objectsOn or text.objectsOff)
        end
    end
    if viewer.SetObjectsEnabled then
        local function objectsTooltip()
            return objectsEnabled() and text.objectsTipOn or text.objectsTipOff
        end
        setTooltip(objects, objectsTooltip)
        objects:SetScript("OnClick", function(self)
            if type(WorldTerrainSettings) ~= "table" then
                WorldTerrainSettings = {}
            end
            WorldTerrainSettings.objects = not objectsEnabled()
            updateObjects()
            if GameTooltip:IsOwned(self) then
                GameTooltip:SetText(objectsTooltip(), 1, 0.94, 0.82, 1, true)
            end
        end)
    else
        objects:Hide()
    end
    local hideZoneLabels
    local pinLayer
    for _, region in ipairs(regions) do
        if region.zones and #region.zones > 0 then
            hideZoneLabels = attachZoneLabels(viewer, function() return activeRegion end, function(...)
                return pinLayer and pinLayer:Intersects(...)
            end)
            break
        end
    end
    if addon.CreatePinLayer then
        pinLayer = addon.CreatePinLayer(viewer, pinGridPosition, text)
        local drawLabels = viewer.OnViewChanged
        function viewer:OnViewChanged()
            pinLayer:Draw()
            if drawLabels then
                drawLabels(self)
            end
        end
        layers:SetScript("OnClick", function(self)
            MenuUtil.CreateContextMenu(self, function(_, menu)
                for _, key in ipairs({ "quests", "npcs", "npcModels", "guides", "labels" }) do
                    if key ~= "npcModels" or pinLayer.hasNPCModels then
                        menu:CreateCheckbox(text.filters[key], addon.IsPinLayerEnabled, addon.TogglePinLayer, key)
                    end
                end
                if #pinLayer.unknown > 0 then
                    menu:CreateDivider()
                    menu:CreateTitle(text.pinUnavailable)
                    for index = 1, math.min(#pinLayer.unknown, 6) do
                        menu:CreateTitle(pinLayer.unknown[index])
                    end
                    if #pinLayer.unknown > 6 then
                        menu:CreateTitle(text.pinMore:format(#pinLayer.unknown - 6))
                    end
                elseif (pinLayer.visibleCount or 0) == 0 then
                    menu:CreateDivider()
                    menu:CreateTitle(text.pinEmpty)
                end
            end)
        end)
    else
        layers:Hide()
    end
    local emptyTitle = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    emptyTitle:SetPoint("CENTER", viewer, "CENTER", 0, 10)
    emptyTitle:SetText(text.title)
    local emptyMessage = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyMessage:SetPoint("TOP", emptyTitle, "BOTTOM", 0, -10)
    emptyMessage:SetText(text.empty)

    local function updateMarker()
        local region, x, y = playerPosition(regions)
        if region ~= markedRegion or x ~= markedX or y ~= markedY then
            markedRegion, markedX, markedY = region, x, y
            if region and region == activeRegion then
                viewer:SetMarker(x, y)
            else
                viewer:SetMarker()
            end
        end
        locate:SetEnabled(region ~= nil)
    end

    local function showRegion(region, x, y, span)
        if region ~= activeRegion and hideZoneLabels then
            hideZoneLabels()
        end
        activeRegion = region
        selector:SetText(region.title)
        status:Hide()
        footer:SetHeight(28)
        viewer:SetTerrain(region.key, x, y, span)
        if pinLayer then
            pinLayer:SetRegion(region, lastMapID)
        end
        if markedRegion == region then
            viewer:SetMarker(markedX, markedY)
        else
            viewer:SetMarker()
        end
    end

    local function openSelectedMap(mapID, opening)
        lastMapID = isNumber(mapID) and mapID or nil
        local region, x, y, span = selectedMapView(regions, lastMapID)
        if region then
            showRegion(region, x, y, span)
        elseif defaultRegion then
            if opening or not activeRegion then
                showRegion(playerPosition(regions) or activeRegion or defaultRegion)
            end
            local message = isWorldOverview(lastMapID) and text.world or text.missing
            status:SetText(message:format(activeRegion.title))
            status:Show()
            footer:SetHeight(44)
            if pinLayer then
                pinLayer:SetRegion(activeRegion, lastMapID)
            end
        end
        if viewer.GetViewCenter then
            firstX, firstY = viewer:GetViewCenter()
            firstSpan = viewer:GetViewSpan()
        end
        chosenRegion = false
    end

    local function show2D(transfer)
        overlay:Hide()
        toggle:SetText("3D")
        markedRegion, markedX, markedY = nil, nil, nil
        viewer:SetMarker()
        if pinLayer then
            pinLayer:Clear()
        end
        if transfer and viewer.GetViewCenter then
            local x, y = viewer:GetViewCenter()
            local span = viewer:GetViewSpan()
            if chosenRegion or (firstX and x and (math.abs(x - firstX) > 0.0001
                or math.abs(y - firstY) > 0.0001 or math.abs(span - firstSpan) > 0.01)) then
                returnToNativeMap(map, canvas, activeRegion, x, y, span, chosenRegion)
            end
        end
    end

    toggle:SetScript("OnClick", function()
        if overlay:IsShown() then
            show2D(true)
        else
            updateObjects()
            openSelectedMap(map:GetMapID(), true)
            overlay:Show()
            toggle:SetText("2D")
            updateMarker()
        end
        if GameTooltip:IsOwned(toggle) then
            GameTooltip:SetText(overlay:IsShown() and text.hide or text.show)
        end
    end)
    selector:SetScript("OnClick", function(self)
        MenuUtil.CreateContextMenu(self, function(_, rootDescription)
            local extras
            for _, region in ipairs(regions) do
                local menu = rootDescription
                if not region.uiMapID then
                    if not extras then
                        extras = rootDescription:CreateButton(text.extraRegions)
                    end
                    menu = extras
                end
                menu:CreateRadio(region.title, function(candidate)
                    return activeRegion == candidate
                end, function(candidate)
                    showRegion(candidate)
                    chosenRegion = true
                end, region)
            end
        end)
    end)
    zoomIn:SetScript("OnClick", function()
        viewer:Zoom(1.3)
    end)
    zoomOut:SetScript("OnClick", function()
        viewer:Zoom(1 / 1.3)
    end)
    reset:SetScript("OnClick", function()
        viewer:ResetView()
    end)
    locate:SetScript("OnClick", function()
        local region, x, y = playerPosition(regions)
        if region then
            markedRegion, markedX, markedY = region, x, y
            showRegion(region, x, y, 4)
            chosenRegion = true
        end
    end)
    overlay:SetScript("OnUpdate", function(_, elapsed)
        if pinLayer then
            pinLayer:Update(elapsed)
        end
        refreshElapsed = refreshElapsed + elapsed
        if refreshElapsed >= PLAYER_REFRESH_SECONDS then
            refreshElapsed = 0
            updateMarker()
        end
    end)
    overlay:SetScript("OnSizeChanged", function(_, width)
        layoutToolbar(width)
    end)
    if #regions == 0 then
        viewer:Hide()
        toolbar:Hide()
        footer:Hide()
        overlay:SetScript("OnUpdate", nil)
    else
        local hasAlternatives = #regions > 1
        selector:SetEnabled(hasAlternatives)
        emptyTitle:Hide()
        emptyMessage:Hide()
    end

    map:HookScript("OnHide", function()
        show2D()
    end)
    hooksecurefunc(map, "OnMapChanged", function()
        if overlay:IsShown() then
            local mapID = map:GetMapID()
            if not isNumber(mapID) or mapID ~= lastMapID then
                openSelectedMap(mapID)
            end
        end
    end)
end

local events = CreateFrame("Frame")
local function attach()
    if combatLocked() then
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    events:UnregisterEvent("PLAYER_REGEN_ENABLED")
    local map = WorldMapFrame
    if not map or not map.ScrollContainer then
        return
    end
    installOnMap(map, map.BorderFrame or map, map.ScrollContainer)
    events:UnregisterAllEvents()
end
events:SetScript("OnEvent", function(_, event, loadedAddon)
    if event ~= "ADDON_LOADED" or loadedAddon == "Blizzard_WorldMap" then
        attach()
    end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
attach()
