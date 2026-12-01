local _, addon = ...

local providers, providerOrder = {}, {}
local revision = 0
local REFRESH_INTERVAL = 0.18
local CONTEXT_RECHECK_SECONDS = 2
local MAX_DATA_PINS = 3600
local MAX_VISIBLE_PINS = 110
local NPC_SPAN = 10
local NPC_INSPECT_SPAN = 0.12 -- 64 yards across
local QUEST_FOCUS_SPAN = 0.48 -- 256 yards across
local MEDIA_PATH = "Interface\\AddOns\\WorldTerrain\\Media\\"
local ART = {
    quest = { "•", 1, 0.83, 0.38, 50, "quests", atlas = "Quest-In-Progress-Icon-yellow", medallion = true },
    start = { "!", 1, 0.88, 0.50, 36, "quests", atlas = "QuestNormal" },
    ["end"] = { "?", 1, 0.92, 0.62, 64, "quests", atlas = "UI-QuestPoi-QuestBangTurnIn", medallion = true },
    npc = { "•", 0.83, 0.90, 0.77, 12, "npcs", texture = [[Interface\Minimap\Tracking\Target]] },
    service = { "S", 0.96, 0.88, 0.56, 26, "services", texture = [[Interface\Minimap\Tracking\Innkeeper]], medallion = true, medallionAlways = true },
    route = { "›", 0.74, 0.88, 1, 74, "guides", atlas = "Waypoint-MapPin-Untracked" },
    dungeon = { "D", 0.48, 0.79, 1.00, 44, "dungeons", texture = MEDIA_PATH .. "pin_dungeon.tga", medallion = true, medallionAlways = true },
    raid = { "B", 0.40, 0.92, 0.60, 48, "dungeons", texture = MEDIA_PATH .. "pin_raid.tga", medallion = true, medallionAlways = true },
    flight = { "F", 0.95, 0.82, 0.48, 34, "flights", texture = MEDIA_PATH .. "pin_flight_neutral.tga", medallion = true, medallionAlways = true },
    transport = { "T", 0.65, 0.85, 0.98, 32, "transports", texture = MEDIA_PATH .. "pin_boat.tga", medallion = true, medallionAlways = true },
    cave = { "^", 0.82, 0.74, 0.62, 16, "caves", texture = MEDIA_PATH .. "pin_cave.tga", medallion = true, medallionAlways = true },
}
local CITY_ZOOM_SPAN = 2.2
local KEY_CITY_SERVICE_RANK = {
    Auctioneer = 1,
    Banker = 2,
    Innkeeper = 3,
    flight = 4,
    Mailbox = 5,
}

local function public(value)
    return not issecretvalue or not issecretvalue(value)
end

local function number(value)
    return public(value) and type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function stringValue(value)
    return public(value) and type(value) == "string" and value ~= "" and value or nil
end

local function array(value)
    return public(value) and type(value) == "table" and value or {}
end

local function unitInterval(value)
    return number(value) and value >= 0 and value <= 1
end

function addon.InvalidatePins()
    revision = revision + 1
end

function addon.RegisterPinProvider(name, callback)
    assert(type(name) == "string" and name ~= "", "pin provider requires a name")
    assert(type(callback) == "function", "pin provider requires a callback")
    if not providers[name] then
        providerOrder[#providerOrder + 1] = name
    end
    providers[name] = callback
    addon.InvalidatePins()
end

local function settings()
    local saved = WorldTerrainSettings
    return type(saved) == "table" and type(saved.layers) == "table" and saved.layers or nil
end

function addon.IsPinLayerEnabled(key)
    local layers = settings()
    return not layers or layers[key] ~= false
end

function addon.TogglePinLayer(key)
    if type(WorldTerrainSettings) ~= "table" then
        WorldTerrainSettings = {}
    end
    if type(WorldTerrainSettings.layers) ~= "table" then
        WorldTerrainSettings.layers = {}
    end
    WorldTerrainSettings.layers[key] = not addon.IsPinLayerEnabled(key)
    addon.InvalidatePins()
end

local function addMapID(list, seen, id)
    if number(id) and id > 0 and not seen[id] then
        seen[id] = true
        list[#list + 1] = id
    end
end

local function contains(bounds, x, y)
    return not bounds or (x >= bounds.left and x <= bounds.right and y >= bounds.top and y <= bounds.bottom)
end

local function makeContext(layer)
    local region, viewer = layer.region, layer.viewer
    local left, top, right, bottom = viewer:GetVisibleTerrainBounds()
    local span = viewer:GetViewSpan()
    local current = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local playerMapID = number(current) and current or nil
    local old = layer.lastView
    if layer.contextKey and layer.revision == revision and layer.contextAge < CONTEXT_RECHECK_SECONDS
        and old and old.left == left and old.top == top and old.right == right and old.bottom == bottom
        and old.span == span and old.playerMapID == playerMapID then
        return
    end
    layer.lastView = { left = left, top = top, right = right, bottom = bottom, span = span, playerMapID = playerMapID }
    layer.contextAge = 0
    local bounds
    if left then
        bounds = { left = left, top = top, right = right, bottom = bottom }
    end
    local zoneMapIDs = {}
    local seen = {}
    addMapID(zoneMapIDs, seen, region.uiMapID)
    local ids = layer.zoneMapIDs
    if not ids then
        ids = {}
        local mapped = {}
        for _, zone in ipairs(region.zones or {}) do
            addMapID(ids, mapped, zone[1])
        end
        if number(region.uiMapID) and C_Map and C_Map.GetMapChildrenInfo then
            local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone
            for _, info in ipairs(array(C_Map.GetMapChildrenInfo(region.uiMapID, zoneType, true))) do
                if public(info) then
                    addMapID(ids, mapped, info.mapID)
                end
            end
        end
        layer.zoneMapIDs = ids
    end

    local nativeMapID = layer.nativeMapID
    if number(nativeMapID) then
        local x = layer.toGrid(region, nativeMapID, 0.5, 0.5)
        if x or nativeMapID == region.uiMapID then
            addMapID(zoneMapIDs, seen, nativeMapID)
        end
    end

    if playerMapID and layer.toGrid(region, playerMapID, 0.5, 0.5) then
        addMapID(zoneMapIDs, seen, playerMapID)
    end

    for _, zoneMapID in ipairs(ids) do
        if not seen[zoneMapID] then
            local centerX, centerY = layer.toGrid(region, zoneMapID, 0.5, 0.5)
            if not bounds or not centerX or contains(bounds, centerX, centerY) then
                addMapID(zoneMapIDs, seen, zoneMapID)
            else
                local x0, y0 = layer.toGrid(region, zoneMapID, 0, 0)
                local x1, y1 = layer.toGrid(region, zoneMapID, 1, 1)
                if not x0 or not x1
                    or (math.min(x0, x1) <= right and math.max(x0, x1) >= left
                    and math.min(y0, y1) <= bottom and math.max(y0, y1) >= top) then
                    addMapID(zoneMapIDs, seen, zoneMapID)
                end
            end
        end
    end

    return {
        uiMapID = nativeMapID,
        regionMapID = region.uiMapID,
        regionKey = region.key,
        region = region,
        continentID = region.continentID,
        zoneMapIDs = zoneMapIDs,
        playerMapID = playerMapID,
        span = span,
        mapVisible = true,
        gridBounds = bounds,
        centerX = left and (left + right) / 2,
        centerY = top and (top + bottom) / 2,
    }
end

local function contextKey(context)
    local bounds = context.gridBounds
    local span = context.span or 64
    local key = {
        context.regionKey, context.uiMapID or "-", context.playerMapID or "-",
        span <= NPC_SPAN and "near" or "far",
    }
    if bounds then
        local resolution = span <= NPC_SPAN and 128 or 32
        key[#key + 1] = math.floor(bounds.left * resolution)
        key[#key + 1] = math.floor(bounds.top * resolution)
        key[#key + 1] = math.ceil(bounds.right * resolution)
        key[#key + 1] = math.ceil(bounds.bottom * resolution)
    end
    for _, mapID in ipairs(context.zoneMapIDs) do
        key[#key + 1] = mapID
    end
    return table.concat(key, ":")
end

local function pinIdentity(pin)
    local id = pin.questID or pin.npcID or pin.label
    return table.concat({
        pin.kind, id, math.floor(pin.x * 4096 + 0.5), math.floor(pin.y * 4096 + 0.5),
    }, ":")
end

local function getQuestStatus(questID)
    local status = {}
    if not C_QuestLog then
        return status
    end
    local watchType = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(questID)
    -- Both automatic (0) and manual (1) watches count. Supertracking is separate.
    status.watched = number(watchType)
    if C_QuestLog.GetQuestObjectives then
        for _, objective in ipairs(array(C_QuestLog.GetQuestObjectives(questID))) do
            if public(objective) and objective and public(objective.finished) and not objective.finished then
                status.progress = stringValue(objective.text)
                if status.progress then
                    break
                end
            end
        end
    end
    return status
end

local function isQuestKind(kind)
    return kind == "quest" or kind == "start" or kind == "end"
end

local function isWorldPOIKind(kind)
    return kind == "dungeon" or kind == "raid" or kind == "flight" or kind == "transport" or kind == "cave"
end

local function collectPins(layer, context)
    local pins, keys, unknown = {}, {}, {}
    local questStates = {}
    local questNPCs = {}

    function context.reportUnlocated(questID, label)
        if number(questID) and unknown[questID] == nil and stringValue(label) then
            unknown[questID] = label
        end
    end

    for _, provider in ipairs(providerOrder) do
        local function emit(candidate)
            if not public(candidate) or type(candidate) ~= "table"
                or not unitInterval(candidate.x) or not unitInterval(candidate.y) then
                return
            end
            local kind = stringValue(candidate.kind)
            local art = ART[kind]
            local label = stringValue(candidate.label)
            if not art or not label or not addon.IsPinLayerEnabled(art[6]) then
                return
            end
            if provider == "SNet" and not addon.IsPinLayerEnabled("guides") then
                return
            end

            local x, y = candidate.x, candidate.y
            local mapID = number(candidate.mapID) and candidate.mapID or nil
            if not public(candidate.grid) or candidate.grid ~= true then
                if not mapID then
                    return
                end
                x, y = layer.toGrid(layer.region, mapID, x, y)
                if not x then
                    return
                end
            end

            local claimedPriority = number(candidate.priority) and candidate.priority or 0
            local texture = number(candidate.texture) and candidate.texture or stringValue(candidate.texture)
            local questID = number(candidate.questID) and candidate.questID or nil
            local npcID = number(candidate.npcID) and candidate.npcID > 0 and candidate.npcID or nil
            local status
            if questID and questID > 0 and (kind == "quest" or kind == "end") then
                status = questStates[questID]
                if not status then
                    status = getQuestStatus(questID)
                    questStates[questID] = status
                end
            end
            local pin = {
                x = x, y = y, mapX = candidate.x, mapY = candidate.y, mapID = mapID,
                kind = kind, serviceType = stringValue(candidate.serviceType),
                label = label, source = stringValue(candidate.source) or provider,
                description = stringValue(candidate.description),
                details = public(candidate.details) and type(candidate.details) == "table" and candidate.details or nil,
                maxSpan = number(candidate.maxSpan) and candidate.maxSpan > 0 and candidate.maxSpan or nil,
                focusSpan = number(candidate.focusSpan) and candidate.focusSpan > 0 and candidate.focusSpan or nil,
                questID = questID,
                npcID = npcID,
                modelNPC = npcID and (kind == "npc" or (isQuestKind(kind) and (provider == "Atlas"
                    or (provider == "Questie" and public(candidate.modelNPC) and candidate.modelNPC == true)))),
                priority = art[5] + math.max(-15, math.min(claimedPriority, 100))
                    + (status and status.watched and 18 or 0),
                watched = status and status.watched,
                progress = kind == "quest" and status and status.progress,
                atlas = stringValue(candidate.atlas),
                texture = texture,
                questieArt = provider == "Questie" and (texture ~= nil or stringValue(candidate.atlas) ~= nil),
                onClick = public(candidate.onClick) and type(candidate.onClick) == "function" and candidate.onClick,
                actionLabel = stringValue(candidate.actionLabel),
            }
            if pin.questID then
                unknown[pin.questID] = false
                if pin.npcID and (kind == "start" or kind == "end") then
                    questNPCs[pin.npcID] = true
                end
            end

            local identity = pinIdentity(pin)
            local index = keys[identity]
            if index then
                local existing = pins[index]
                if existing.priority < pin.priority or (pin.onClick and not existing.onClick) then
                    if not pin.modelNPC and existing.modelNPC then
                        pin.modelNPC, pin.npcID = true, existing.npcID
                    end
                    if existing.questieArt and not (pin.questieArt or (pin.onClick and (pin.atlas or pin.texture))) then
                        pin.atlas, pin.texture, pin.questieArt = existing.atlas, existing.texture, true
                    end
                    pins[index] = pin
                else
                    if pin.modelNPC and not existing.modelNPC then
                        existing.modelNPC, existing.npcID = true, pin.npcID
                    end
                    if pin.questieArt and not (existing.questieArt or (existing.onClick and (existing.atlas or existing.texture))) then
                        existing.atlas, existing.texture, existing.questieArt = pin.atlas, pin.texture, true
                    end
                end
            elseif #pins < MAX_DATA_PINS then
                pins[#pins + 1] = pin
                keys[identity] = #pins
            end
            return true
        end
        -- Optional providers can be out of date without taking the map down.
        pcall(providers[provider], context, emit)
    end

    local unlocated = {}
    for _, label in pairs(unknown) do
        if label then
            unlocated[#unlocated + 1] = label
        end
    end
    table.sort(unlocated)
    return pins, unlocated, questNPCs
end

local function canInspectNPC(layer, pin)
    return pin and pin.modelNPC and layer.hasNPCModels and layer.viewer.FocusMapPoint
        and addon.IsPinLayerEnabled("npcs") and addon.IsPinLayerEnabled("npcModels")
end

local function canFocusQuest(layer, pin)
    return pin and isQuestKind(pin.kind) and layer.viewer.FocusMapPoint
end

local function canFocusWorldPOI(layer, pin)
    return pin and (isWorldPOIKind(pin.kind) or pin.kind == "service") and layer.viewer.FocusMapPoint
end

local function canActivatePin(layer, pin)
    return pin and (pin.onClick or canInspectNPC(layer, pin) or canFocusQuest(layer, pin) or canFocusWorldPOI(layer, pin))
end

local function showTooltip(frame, layer)
    local pin = frame.pin
    if not pin then
        return
    end
    local text = layer.text
    local style = ART[pin.kind]
    GameTooltip:SetOwner(frame, "ANCHOR_CURSOR_RIGHT")
    GameTooltip:SetText(pin.label, 1, 0.94, 0.80, 1, true)
    local kindLabel = text.pinKinds and text.pinKinds[pin.kind] or pin.kind
    GameTooltip:AddLine(kindLabel .. " · " .. pin.source, style[2], style[3], style[4], true)
    if pin.watched then
        GameTooltip:AddLine(text.pinWatched, 0.81, 0.90, 1, true)
    end
    if pin.mapID and C_Map and C_Map.GetMapInfo then
        local info = C_Map.GetMapInfo(pin.mapID)
        local location = public(info) and info and stringValue(info.name)
        if location then
            GameTooltip:AddLine(("%s  %.1f, %.1f"):format(location, pin.mapX * 100, pin.mapY * 100),
                0.8, 0.83, 0.86, true)
        end
    end
    if pin.description then
        GameTooltip:AddLine(pin.description, 0.84, 0.86, 0.89, true)
    end
    if pin.details then
        for _, line in ipairs(pin.details) do
            if type(line) == "table" and stringValue(line.text) then
                GameTooltip:AddLine(line.text, line.r or 0.88, line.g or 0.85, line.b or 0.78, true)
            elseif stringValue(line) then
                GameTooltip:AddLine(line, 0.86, 0.86, 0.86, true)
            end
        end
    end
    if pin.progress and (not pin.description or not pin.description:find(pin.progress, 1, true)) then
        GameTooltip:AddLine(pin.progress, 0.84, 0.86, 0.89, true)
    end
    if pin.onClick and pin.actionLabel then
        GameTooltip:AddLine(pin.actionLabel, 0.82, 0.93, 1, true)
    end
    if canInspectNPC(layer, pin) then
        GameTooltip:AddLine(pin.onClick and text.pinInspectShift or text.pinInspect, 0.82, 0.93, 1, true)
    elseif canFocusQuest(layer, pin) then
        local hint = pin.onClick and text.pinFocusQuestShift or text.pinFocusQuest
        if hint then
            GameTooltip:AddLine(hint, 0.82, 0.93, 1, true)
        end
    elseif canFocusWorldPOI(layer, pin) and text.pinFocusLocation then
        GameTooltip:AddLine(text.pinFocusLocation, 0.82, 0.93, 1, true)
    end
    local nearby = frame.nearby
    if nearby and #nearby > 0 then
        GameTooltip:AddLine(text.pinNearby, 0.76, 0.78, 0.82, true)
        for index = 1, math.min(#nearby, 5) do
            GameTooltip:AddLine(nearby[index].label, 0.9, 0.87, 0.79, true)
        end
        if #nearby > 5 then
            GameTooltip:AddLine(text.pinMore:format(#nearby - 5), 0.82, 0.83, 0.86)
        end
    end
    GameTooltip:Show()
end

local function makePinFrame(layer, parent)
    local frame = CreateFrame("Button", nil, parent)
    frame:SetSize(22, 22)
    frame:RegisterForClicks("LeftButtonUp")
    frame:SetMouseMotionEnabled(true)
    frame:SetMouseClickEnabled(false)
    if frame.SetPassThroughButtons then
        frame:SetPassThroughButtons("RightButton", "MiddleButton")
    end

    local backing = frame:CreateTexture(nil, "BACKGROUND")
    backing:SetSize(26, 26)
    backing:SetPoint("CENTER", frame, "CENTER", 0, 0)
    frame.backing = backing
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("UI-QuestPoi-QuestNumber") then
        backing:SetAtlas("UI-QuestPoi-QuestNumber")
        frame.hasMedallion = true
    elseif backing:SetTexture([[Interface\Minimap\UI-Minimap-Background]]) ~= false then
        frame.hasMedallion = true
    else
        backing:SetColorTexture(0.06, 0.05, 0.04, 0.85)
        frame.hasMedallion = true
    end
    local hover = frame:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetTexture([[Interface\Buttons\UI-Common-MouseHilight]])
    local sign = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    sign:SetPoint("CENTER", 0, 0)
    frame.sign = sign
    local icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:Hide()
    frame.icon = icon
    local label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", frame, "RIGHT", 4, 0)
    label:SetTextColor(1, 0.94, 0.81)
    label:SetShadowColor(0, 0, 0, 1)
    label:SetShadowOffset(1, -1)
    frame.label = label
    local labelBg = frame:CreateTexture(nil, "ARTWORK")
    labelBg:SetColorTexture(0.04, 0.04, 0.05, 0.72)
    labelBg:SetPoint("TOPLEFT", label, "TOPLEFT", -4, 2)
    labelBg:SetPoint("BOTTOMRIGHT", label, "BOTTOMRIGHT", 4, -2)
    labelBg:Hide()
    frame.labelBg = labelBg

    frame:SetScript("OnEnter", function(self)
        showTooltip(self, layer)
    end)
    frame:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    frame:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and canActivatePin(layer, self.pin) then
            self.downPin = self.pin
            self.downX, self.downY = GetCursorPosition()
            local drag = layer.viewer:GetScript("OnMouseDown")
            if drag then
                drag(layer.viewer, button)
            end
        end
    end)
    frame:SetScript("OnMouseUp", function(_, button)
        local drag = layer.viewer:GetScript("OnMouseUp")
        if drag then
            drag(layer.viewer, button)
        end
    end)
    frame:SetScript("OnClick", function(self)
        local pin = self.downPin
        self.downPin = nil
        if pin and pin == self.pin then
            local x, y = GetCursorPosition()
            if math.abs(x - self.downX) + math.abs(y - self.downY) < 8 then
                local useFocus = not pin.onClick or (IsShiftKeyDown and IsShiftKeyDown())
                local span
                if useFocus then
                    if canInspectNPC(layer, pin) then
                        span = NPC_INSPECT_SPAN
                    elseif canFocusQuest(layer, pin) then
                        span = math.min(layer.viewer:GetViewSpan() or QUEST_FOCUS_SPAN, QUEST_FOCUS_SPAN)
                    elseif canFocusWorldPOI(layer, pin) then
                        local defaultSpan = pin.kind == "service" and 0.35 or 1.8
                        local targetSpan = pin.focusSpan or defaultSpan
                        span = math.min(layer.viewer:GetViewSpan() or targetSpan, targetSpan)
                    end
                end
                if span then
                    GameTooltip:Hide()
                    layer.viewer:FocusMapPoint(pin.x, pin.y, span)
                elseif pin.onClick then
                    GameTooltip:Hide()
                    pcall(pin.onClick)
                end
            end
        end
    end)
    return frame
end

local function canDrawAtlas(atlas)
    return atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)
end

local function setPinArt(frame, pin, style)
    -- The pooled art only changes when the source art or role changes.
    if frame.artStyle == style and frame.artAtlas == pin.atlas and frame.artTexture == pin.texture then
        return
    end
    frame.artStyle, frame.artAtlas, frame.artTexture = style, pin.atlas, pin.texture
    local custom = false
    local visible = true
    if canDrawAtlas(pin.atlas) then
        frame.icon:SetAtlas(pin.atlas)
        custom = true
    elseif pin.texture and frame.icon:SetTexture(pin.texture) ~= false then
        custom = true
    elseif canDrawAtlas(style.atlas) then
        frame.icon:SetAtlas(style.atlas)
    elseif not style.texture or frame.icon:SetTexture(style.texture) == false then
        visible = false
    end
    local showBacking = visible and frame.hasMedallion and (style.medallionAlways or (not custom and style.medallion)) or false
    frame.backing:SetShown(showBacking)
    frame.icon:ClearAllPoints()
    if showBacking and style.medallionAlways then
        frame.icon:SetSize(18, 18)
        frame.icon:SetPoint("CENTER", frame, "CENTER", 0, 0)
    else
        frame.icon:SetAllPoints()
    end
    frame.icon:SetShown(visible)
    frame.sign:SetShown(not visible)
    frame.sign:SetText(style[1])
    frame.sign:SetTextColor(style[2], style[3], style[4])
end

local function showPin(layer, frame, candidate, showLabel)
    local pin, style = candidate.pin, ART[candidate.pin.kind]
    if frame.pin ~= pin and GameTooltip:IsOwned(frame) then
        GameTooltip:Hide()
    end
    frame.pin = pin
    frame.nearby = candidate.nearby
    frame:SetMouseClickEnabled(not not canActivatePin(layer, pin))
    if frame.x ~= candidate.x or frame.y ~= candidate.y then
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", frame:GetParent(), "BOTTOMLEFT", candidate.x, candidate.y)
        frame.x, frame.y = candidate.x, candidate.y
    end
    setPinArt(frame, pin, style)
    frame.label:SetShown(showLabel)
    if frame.labelBg then
        frame.labelBg:SetShown(showLabel)
    end
    if showLabel then
        frame.label:SetText(pin.label)
    end
    frame:Show()
end

local function hidePins(layer, start)
    for index = start, #layer.frames do
        local frame = layer.frames[index]
        if GameTooltip:IsOwned(frame) then
            GameTooltip:Hide()
        end
        frame.pin, frame.nearby = nil, nil
        if frame.labelBg then
            frame.labelBg:Hide()
        end
        frame:Hide()
    end
end

local function screenCandidates(layer)
    local viewer = layer.viewer
    local width, height = viewer:GetSize()
    local span = viewer:GetViewSpan() or 64
    local left, top, right, bottom = viewer:GetVisibleTerrainBounds()
    local candidates = {}
    for _, pin in ipairs(layer.pins) do
        if (pin.kind ~= "npc" or span <= NPC_SPAN)
            and (not pin.maxSpan or span <= pin.maxSpan)
            and (not left or (pin.x >= left and pin.x <= right and pin.y >= top and pin.y <= bottom)) then
            local x, y = viewer:ProjectMapPoint(pin.x, pin.y, true)
            if x and x > 11 and x < width - 11 and y > 11 and y < height - 11
                and (x < width - 56 or y < height - 57) then
                local dx, dy = (x - width / 2) / width, (y - height / 2) / height
                candidates[#candidates + 1] = { pin = pin, x = x, y = y, score = pin.priority - 8 * (dx * dx + dy * dy) }
            end
        end
    end
    table.sort(candidates, function(a, b)
        return a.score == b.score and a.pin.label < b.pin.label or a.score > b.score
    end)
    return candidates, width, span
end

local function keyCityServiceRole(pin)
    if not pin then return nil end
    if pin.kind == "flight" then return "flight" end
    if pin.kind ~= "service" then return nil end
    if pin.serviceType and KEY_CITY_SERVICE_RANK[pin.serviceType] then
        return pin.serviceType
    end
    local hint = ((pin.description or "") .. " " .. (pin.label or "")):lower()
    if hint:find("auction", 1, true) or hint:find("subast", 1, true) then return "Auctioneer" end
    if hint:find("bank", 1, true) or hint:find("banco", 1, true) then return "Banker" end
    if hint:find("innkeep", 1, true) or hint:find("posad", 1, true) or hint:find("tabern", 1, true) then return "Innkeeper" end
    if hint:find("mailbox", 1, true) or hint:find("buz", 1, true) or hint:find("correo", 1, true) then return "Mailbox" end
    return nil
end

local function pinLayout(layer)
    local candidates, width, span = screenCandidates(layer)
    local placed = {}
    local npcCandidates = {}
    local checked = 0
    for _, candidate in ipairs(candidates) do
        checked = checked + 1
        if checked > 420 or #placed >= MAX_VISIBLE_PINS then
            break
        end
        if layer.viewer:ProjectMapPoint(candidate.pin.x, candidate.pin.y) then
            if layer.hasNPCModels and candidate.pin.modelNPC then
                -- A collapsed NPC badge can share a tooltip with a quest pin.
                -- Keep its verified position for the figure at close zoom.
                npcCandidates[#npcCandidates + 1] = candidate
            end
            local colliding
            for _, previous in ipairs(placed) do
                if math.abs(candidate.x - previous.x) < 22 and math.abs(candidate.y - previous.y) < 22 then
                    colliding = previous
                    break
                end
            end
            if colliding then
                colliding.nearby = colliding.nearby or {}
                colliding.nearby[#colliding.nearby + 1] = candidate.pin
            else
                placed[#placed + 1] = candidate
            end
        end
    end

    for index, candidate in ipairs(placed) do
        local frame = layer.frames[index]
        if not frame then
            frame = makePinFrame(layer, layer.pinParent)
            layer.frames[index] = frame
        end
        candidate.frame = frame
        candidate.right = candidate.x + 11
        candidate.showLabel = false
    end

    local labelsEnabled = addon.IsPinLayerEnabled("labels") and span < 6
    if labelsEnabled then
        local labelsUsed = 0
        local maxLabels = 8
        local function tryPlaceLabel(candidate)
            if candidate.showLabel or labelsUsed >= maxLabels then
                return false
            end
            candidate.frame.label:SetText(candidate.pin.label)
            local labelLeft = candidate.x + 11
            local right = candidate.x + 21 + candidate.frame.label:GetStringWidth()
            if right >= width - 8 then
                return false
            end
            for _, other in ipairs(placed) do
                if other ~= candidate and math.abs(candidate.y - other.y) < 19 then
                    local otherLeft = other.x - 12
                    local otherRight = other.showLabel and (other.right + 4) or (other.x + 12)
                    if labelLeft < otherRight and right > otherLeft then
                        return false
                    end
                end
            end
            candidate.showLabel = true
            candidate.right = right
            labelsUsed = labelsUsed + 1
            return true
        end

        -- At city zoom (span < 2.2), prioritize key city services (Auctioneer, Banker,
        -- Innkeeper, Flight Master, Mailbox) before quests/other pins consume label slots.
        if span < CITY_ZOOM_SPAN then
            local keyCandidates = {}
            for _, candidate in ipairs(placed) do
                local role = keyCityServiceRole(candidate.pin)
                if role then
                    keyCandidates[#keyCandidates + 1] = {
                        candidate = candidate,
                        role = role,
                        rank = KEY_CITY_SERVICE_RANK[role] or 9,
                    }
                end
            end
            table.sort(keyCandidates, function(a, b)
                if a.rank ~= b.rank then return a.rank < b.rank end
                if a.candidate.score ~= b.candidate.score then return a.candidate.score > b.candidate.score end
                return a.candidate.pin.label < b.candidate.pin.label
            end)
            -- Pass 1a: one visible label per key service role first
            local seenRole = {}
            for _, entry in ipairs(keyCandidates) do
                if not seenRole[entry.role] and tryPlaceLabel(entry.candidate) then
                    seenRole[entry.role] = true
                end
            end
            -- Pass 1b: remaining key city services (up to 5 key labels max so quests still have room)
            for _, entry in ipairs(keyCandidates) do
                if labelsUsed >= 5 then break end
                tryPlaceLabel(entry.candidate)
            end
        end

        -- Pass 2: remaining label slots in normal priority order
        for _, candidate in ipairs(placed) do
            if labelsUsed >= maxLabels then break end
            tryPlaceLabel(candidate)
        end
    end

    for _, candidate in ipairs(placed) do
        showPin(layer, candidate.frame, candidate, candidate.showLabel)
    end
    hidePins(layer, #placed + 1)
    layer.visibleCount = #placed
    layer.placed, layer.npcCandidates = placed, npcCandidates
end

function addon.CreatePinLayer(viewer, toGrid, text)
    local pinParent = CreateFrame("Frame", nil, viewer:GetAnnotationLayer())
    pinParent:SetAllPoints()
    local npcModels = addon.CreateNPCModelLayer and addon.CreateNPCModelLayer(viewer)
    local layer = {
        viewer = viewer, toGrid = toGrid, text = text, pinParent = pinParent,
        frames = {}, pins = {}, unknown = {}, questNPCs = {}, elapsed = REFRESH_INTERVAL,
        hasNPCModels = not not npcModels,
    }

    function layer:SetRegion(region, nativeMapID)
        if region ~= self.region then
            self.zoneMapIDs = nil
            self.pins, self.unknown, self.questNPCs = {}, {}, {}
            self.visibleCount = 0
            self.placed, self.npcCandidates = nil, nil
            hidePins(self, 1)
            if npcModels then
                npcModels:Clear()
            end
        end
        self.region, self.nativeMapID = region, nativeMapID
        self.contextKey = nil
        self.elapsed = REFRESH_INTERVAL
    end

    function layer:Draw()
        if self.region and viewer:IsVisible() then
            pinLayout(self)
            if npcModels and addon.IsPinLayerEnabled("npcs") and addon.IsPinLayerEnabled("npcModels") then
                local candidates = self.npcCandidates
                local width, height = viewer:GetSize()
                local centerX, centerY = width / 2, height / 2
                for _, candidate in ipairs(candidates) do
                    candidate.centerDistance = (candidate.x - centerX)^2 + (candidate.y - centerY)^2
                end
                table.sort(candidates, function(a, b)
                    local aQuest = a.pin.kind ~= "npc" or self.questNPCs[a.pin.npcID] == true
                    local bQuest = b.pin.kind ~= "npc" or self.questNPCs[b.pin.npcID] == true
                    if aQuest ~= bQuest then return aQuest end
                    if a.centerDistance ~= b.centerDistance then return a.centerDistance < b.centerDistance end
                    return a.pin.npcID < b.pin.npcID
                end)
                npcModels:Draw(candidates)
                return
            end
        end
        if npcModels then
            npcModels:Clear()
        end
    end

    function layer:Intersects(left, bottom, right, top)
        for _, candidate in ipairs(self.placed or {}) do
            if left < candidate.right and right > candidate.x - 11
                and bottom < candidate.y + 11 and top > candidate.y - 11 then
                return true
            end
        end
        return false
    end

    function layer:Update(elapsed)
        self.contextAge = (self.contextAge or 0) + elapsed
        self.elapsed = self.elapsed + elapsed
        if self.elapsed < REFRESH_INTERVAL or not self.region
            or (InCombatLockdown and InCombatLockdown()) then
            return
        end
        self.elapsed = 0
        local context = makeContext(self)
        if not context then return end
        local key = contextKey(context)
        if self.contextKey ~= key or self.revision ~= revision then
            self.contextKey, self.revision = key, revision
            self.pins, self.unknown, self.questNPCs = collectPins(self, context)
            if viewer.OnViewChanged then
                viewer:OnViewChanged()
            else
                self:Draw()
            end
        end
    end

    function layer:Clear()
        self:SetRegion(nil)
    end

    return layer
end

local function nativeQuestPins(context, emit)
    if not C_QuestLog or not addon.IsPinLayerEnabled("quests") then
        return
    end

    local present = {}
    local function questLabel(questID, label)
        return stringValue(label)
            or (C_QuestLog.GetTitleForQuestID and stringValue(C_QuestLog.GetTitleForQuestID(questID)))
    end

    local supertracked = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID
        and C_SuperTrack.GetSuperTrackedQuestID()
    for _, mapID in ipairs(context.zoneMapIDs) do
        if C_QuestLog.GetQuestsOnMap then
            for _, quest in ipairs(array(C_QuestLog.GetQuestsOnMap(mapID))) do
                if public(quest) and number(quest.questID) and unitInterval(quest.x) and unitInterval(quest.y) then
                    local questID = quest.questID
                    local title = questLabel(questID, quest.title)
                    if title then
                        local complete = C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID)
                        local focused = public(supertracked) and questID == supertracked
                        if emit({ mapID = mapID, x = quest.x, y = quest.y, questID = questID, label = title,
                            kind = public(complete) and complete and "end" or "quest", priority = focused and 25 or 5 })
                        then
                            present[questID] = true
                        end
                    end
                end
            end
        end

        if C_QuestLine and C_QuestLine.GetAvailableQuestLines then
            for _, quest in ipairs(array(C_QuestLine.GetAvailableQuestLines(mapID))) do
                if public(quest) and number(quest.questID) and unitInterval(quest.x) and unitInterval(quest.y) then
                    local questID = quest.questID
                    local active = C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID)
                    local complete = C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(questID)
                    local title = questLabel(questID, quest.questName)
                    if title and public(active) and not active and public(complete) and not complete
                        and public(quest.isQuestStart) and quest.isQuestStart ~= false
                        and public(quest.isHidden) and not quest.isHidden and public(quest.inProgress) and not quest.inProgress then
                        emit({ mapID = mapID, x = quest.x, y = quest.y, questID = questID,
                            label = title, kind = "start", atlas = "QuestNormal" })
                    end
                end
            end
        end

        if number(supertracked) and supertracked > 0 and C_QuestLog.GetNextWaypointForMap then
            local x, y = C_QuestLog.GetNextWaypointForMap(supertracked, mapID)
            local title = questLabel(supertracked)
            if title and unitInterval(x) and unitInterval(y) then
                if emit({ mapID = mapID, x = x, y = y, questID = supertracked, label = title, kind = "quest", priority = 25 }) then
                    present[supertracked] = true
                end
            end
        end
    end

    if C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        local entries = C_QuestLog.GetNumQuestLogEntries()
        if number(entries) then
            for index = 1, entries do
                local quest = C_QuestLog.GetInfo(index)
                if public(quest) and quest and public(quest.isHeader) and not quest.isHeader
                    and number(quest.questID) and not present[quest.questID] then
                    context.reportUnlocated(quest.questID, quest.title)
                end
            end
        end
    end
end

addon.RegisterPinProvider("WoW", nativeQuestPins)
local events = CreateFrame("Frame")
for _, event in ipairs({
    "ADDON_LOADED", "QUEST_LOG_UPDATE", "QUEST_POI_UPDATE", "QUEST_WATCH_LIST_CHANGED", "QUESTLINE_UPDATE",
    "QUEST_DATA_LOAD_RESULT", "SUPER_TRACKING_CHANGED", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
    "GOSSIP_SHOW", "PLAYER_REGEN_ENABLED",
}) do
    events:RegisterEvent(event)
end
events:SetScript("OnEvent", addon.InvalidatePins)
