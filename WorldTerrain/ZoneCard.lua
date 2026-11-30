local _, addon = ...

local locale = GetLocale and GetLocale() or "enUS"
local spanish = locale == "esES" or locale == "esMX"

local text = spanish and {
    capital = "Capital",
    dungeons = "Mazmorras y bandas",
    travel = "Vuelos y transporte",
    caves = "Cuevas y minas",
    collapseTip = "Ocultar detalles de zona",
    expandTip = "Mostrar detalles de zona",
    focusTip = "Clic para centrar el mapa en la entrada",
    alliance = "Alianza",
    horde = "Horda",
    neutral = "Neutral",
    raidTag = "Banda",
    dungeonTag = "Mazmorra",
    more = "+%d más",
} or {
    capital = "Capital",
    dungeons = "Dungeons & raids",
    travel = "Flights & travel",
    caves = "Caves & mines",
    collapseTip = "Hide zone details",
    expandTip = "Show zone details",
    focusTip = "Click to center the map on this entrance",
    alliance = "Alliance",
    horde = "Horde",
    neutral = "Neutral",
    raidTag = "Raid",
    dungeonTag = "Dungeon",
    more = "+%d more",
}

local MAX_DUNGEON_ROWS = 5
local MEDIA_PATH = "Interface\\AddOns\\WorldTerrain\\Media\\"

local function isCollapsed()
    return type(WorldTerrainSettings) == "table" and WorldTerrainSettings.zoneCardCollapsed == true
end

local function setCollapsed(value)
    if type(WorldTerrainSettings) ~= "table" then
        WorldTerrainSettings = {}
    end
    WorldTerrainSettings.zoneCardCollapsed = value == true
end

local function addBorder(frame, r, g, b, a)
    local top = frame:CreateTexture(nil, "BORDER")
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    top:SetHeight(1)
    top:SetColorTexture(r, g, b, a)
    local bottom = frame:CreateTexture(nil, "BORDER")
    bottom:SetPoint("BOTTOMLEFT")
    bottom:SetPoint("BOTTOMRIGHT")
    bottom:SetHeight(1)
    bottom:SetColorTexture(r, g, b, a)
    local left = frame:CreateTexture(nil, "BORDER")
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    left:SetWidth(1)
    left:SetColorTexture(r, g, b, a)
    local right = frame:CreateTexture(nil, "BORDER")
    right:SetPoint("TOPRIGHT")
    right:SetPoint("BOTTOMRIGHT")
    right:SetWidth(1)
    right:SetColorTexture(r, g, b, a)
end

function addon.CreateZoneCard(parent, viewer)
    local ZoneInfo = addon.ZoneInfo
    if not ZoneInfo then
        return nil
    end

    local card = CreateFrame("Frame", "WorldTerrainZoneCard", parent)
    card:SetSize(272, 44)
    card:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 10, 10)
    if card.SetFrameLevel and parent.GetFrameLevel then
        card:SetFrameLevel(viewer and viewer.overlayLevel or parent:GetFrameLevel() + 12)
    end
    card:EnableMouse(true)
    card:Hide()

    local bg = card:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    if bg:SetTexture(MEDIA_PATH .. "panel_parchment.tga") == false then
        bg:SetColorTexture(0.075, 0.062, 0.048, 0.90)
    else
        bg:SetVertexColor(0.92, 0.88, 0.80, 0.94)
    end
    addBorder(card, 0.72, 0.56, 0.30, 0.90)

    local headerBg = card:CreateTexture(nil, "ARTWORK")
    headerBg:SetPoint("TOPLEFT", 1, -1)
    headerBg:SetPoint("TOPRIGHT", -1, -1)
    headerBg:SetHeight(40)
    headerBg:SetColorTexture(0.115, 0.090, 0.062, 0.78)

    local factionDot = card:CreateTexture(nil, "OVERLAY")
    factionDot:SetSize(8, 8)
    factionDot:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -10)
    factionDot:SetColorTexture(0.95, 0.78, 0.38, 1)

    local toggleBtn = CreateFrame("Button", nil, card)
    toggleBtn:SetSize(20, 20)
    toggleBtn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -6, -6)
    local toggleBg = toggleBtn:CreateTexture(nil, "BACKGROUND")
    toggleBg:SetAllPoints()
    toggleBg:SetColorTexture(0.18, 0.14, 0.09, 0.9)
    local toggleText = toggleBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    toggleText:SetPoint("CENTER")
    toggleText:SetTextColor(0.96, 0.85, 0.56)

    local levelText = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    levelText:SetPoint("RIGHT", toggleBtn, "LEFT", -6, 0)
    levelText:SetJustifyH("RIGHT")

    local titleText = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    titleText:SetPoint("LEFT", factionDot, "RIGHT", 6, 0)
    titleText:SetPoint("RIGHT", levelText, "LEFT", -6, 0)
    titleText:SetJustifyH("LEFT")
    if titleText.SetWordWrap then
        titleText:SetWordWrap(false)
    end
    titleText:SetTextColor(0.98, 0.91, 0.72)

    local subText = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subText:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -24)
    subText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -24)
    subText:SetJustifyH("LEFT")
    subText:SetTextColor(0.75, 0.68, 0.55)

    local body = CreateFrame("Frame", nil, card)
    body:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -44)
    body:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -44)
    body:SetHeight(1)

    local dungeonHeader = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dungeonHeader:SetText(text.dungeons)
    dungeonHeader:SetTextColor(0.88, 0.73, 0.42)
    dungeonHeader:SetJustifyH("LEFT")

    local dungeonRows = {}
    for index = 1, MAX_DUNGEON_ROWS do
        local row = CreateFrame("Button", nil, body)
        row:SetHeight(18)
        local rowBg = row:CreateTexture(nil, "BACKGROUND")
        rowBg:SetAllPoints()
        rowBg:SetColorTexture(0.14, 0.11, 0.08, 0.75)
        local hi = row:CreateTexture(nil, "HIGHLIGHT")
        hi:SetAllPoints()
        hi:SetColorTexture(0.85, 0.68, 0.35, 0.22)
        local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        name:SetPoint("LEFT", row, "LEFT", 5, 0)
        name:SetPoint("RIGHT", row, "RIGHT", -44, 0)
        name:SetJustifyH("LEFT")
        if name.SetWordWrap then
            name:SetWordWrap(false)
        end
        local lvl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lvl:SetPoint("RIGHT", row, "RIGHT", -5, 0)
        lvl:SetJustifyH("RIGHT")
        row.nameText, row.levelText = name, lvl
        row:SetScript("OnClick", function(self)
            if self.targetX and self.targetY and viewer.FocusMapPoint then
                viewer:FocusMapPoint(self.targetX, self.targetY, 1.4)
            end
        end)
        row:SetScript("OnEnter", function(self)
            if GameTooltip and self.dungeon then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.dungeon.name, 1, 0.94, 0.80, 1, true)
                local tag = self.dungeon.raid and text.raidTag or text.dungeonTag
                local lstr, r, g, b = ZoneInfo.FormatLevelRange(self.dungeon.min, self.dungeon.max)
                GameTooltip:AddLine(tag .. " · " .. (lstr or ""), r, g, b, true)
                if self.dungeon.bosses and #self.dungeon.bosses > 0 then
                    local list = {}
                    for i = 1, math.min(#self.dungeon.bosses, 8) do
                        list[i] = self.dungeon.bosses[i]
                    end
                    local line = table.concat(list, ", ")
                    if #self.dungeon.bosses > 8 then
                        line = line .. " " .. text.more:format(#self.dungeon.bosses - 8)
                    end
                    GameTooltip:AddLine(line, 0.84, 0.86, 0.90, true)
                end
                GameTooltip:AddLine(text.focusTip, 0.82, 0.93, 1, true)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function(self)
            if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
                GameTooltip:Hide()
            end
        end)
        row:Hide()
        dungeonRows[index] = row
    end

    local travelHeader = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    travelHeader:SetText(text.travel)
    travelHeader:SetTextColor(0.88, 0.73, 0.42)
    travelHeader:SetJustifyH("LEFT")

    local travelBody = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    travelBody:SetJustifyH("LEFT")
    travelBody:SetTextColor(0.88, 0.84, 0.74)

    local caveHeader = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    caveHeader:SetText(text.caves)
    caveHeader:SetTextColor(0.88, 0.73, 0.42)
    caveHeader:SetJustifyH("LEFT")

    local caveBody = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    caveBody:SetJustifyH("LEFT")
    caveBody:SetTextColor(0.82, 0.78, 0.70)

    local currentRegion, currentMapID, currentSummary

    local function renderLayout()
        local collapsed = isCollapsed()
        toggleText:SetText(collapsed and "+" or "-")
        if not currentSummary then
            card:Hide()
            return
        end
        card:Show()
        if collapsed then
            body:Hide()
            card:SetHeight(42)
            return
        end

        local y = 0
        local hasAnySection = false

        -- Dungeons section
        local dungeons = currentSummary.dungeons or {}
        if #dungeons > 0 then
            hasAnySection = true
            dungeonHeader:ClearAllPoints()
            dungeonHeader:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
            dungeonHeader:Show()
            y = y + 15
            for i = 1, MAX_DUNGEON_ROWS do
                local row = dungeonRows[i]
                local d = dungeons[i]
                if d then
                    row.dungeon = d
                    row.targetX, row.targetY = d.x, d.y
                    row.nameText:SetText(d.name)
                    if d.raid then
                        row.nameText:SetTextColor(0.45, 0.92, 0.65)
                    else
                        row.nameText:SetTextColor(0.55, 0.82, 1.00)
                    end
                    local lstr, r, g, b = ZoneInfo.FormatLevelRange(d.min, d.max)
                    row.levelText:SetText(lstr or "")
                    row.levelText:SetTextColor(r, g, b)
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
                    row:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -y)
                    row:Show()
                    y = y + 20
                else
                    row:Hide()
                end
            end
            y = y + 4
        else
            dungeonHeader:Hide()
            for i = 1, MAX_DUNGEON_ROWS do
                dungeonRows[i]:Hide()
            end
        end

        -- Flights & Transports section
        local travelItems = {}
        for _, f in ipairs(currentSummary.flights or {}) do
            local tag = f.faction == 1 and text.alliance or (f.faction == 2 and text.horde or text.neutral)
            travelItems[#travelItems + 1] = f.name .. " (" .. tag .. ")"
        end
        for _, tr in ipairs(currentSummary.transports or {}) do
            travelItems[#travelItems + 1] = tr.route
        end
        if #travelItems > 0 then
            hasAnySection = true
            travelHeader:ClearAllPoints()
            travelHeader:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
            travelHeader:Show()
            y = y + 14
            local shown = {}
            for i = 1, math.min(#travelItems, 5) do
                shown[i] = "• " .. travelItems[i]
            end
            if #travelItems > 5 then
                shown[#shown + 1] = text.more:format(#travelItems - 5)
            end
            travelBody:ClearAllPoints()
            travelBody:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
            travelBody:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -y)
            travelBody:SetText(table.concat(shown, "\n"))
            travelBody:Show()
            y = y + #shown * 13 + 6
        else
            travelHeader:Hide()
            travelBody:Hide()
        end

        -- Caves section
        local caves = currentSummary.caves or {}
        if #caves > 0 then
            hasAnySection = true
            caveHeader:ClearAllPoints()
            caveHeader:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
            caveHeader:Show()
            y = y + 14
            local names = {}
            for i = 1, math.min(#caves, 5) do
                names[i] = caves[i].name
            end
            local caveLine = table.concat(names, " · ")
            if #caves > 5 then
                caveLine = caveLine .. " " .. text.more:format(#caves - 5)
            end
            caveBody:ClearAllPoints()
            caveBody:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
            caveBody:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -y)
            caveBody:SetText(caveLine)
            caveBody:Show()
            y = y + 18
        else
            caveHeader:Hide()
            caveBody:Hide()
        end

        if hasAnySection then
            body:SetHeight(y)
            body:Show()
            card:SetHeight(46 + y + 6)
        else
            body:Hide()
            card:SetHeight(42)
        end
    end

    toggleBtn:SetScript("OnClick", function()
        setCollapsed(not isCollapsed())
        renderLayout()
    end)
    toggleBtn:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(isCollapsed() and text.expandTip or text.collapseTip, 1, 0.94, 0.82, 1, true)
            GameTooltip:Show()
        end
    end)
    toggleBtn:SetScript("OnLeave", function(self)
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)

    local controller = { frame = card }

    function controller:SetZone(region, uiMapID, toGrid)
        if not region or not uiMapID then
            currentRegion, currentMapID, currentSummary = nil, nil, nil
            card:Hide()
            return
        end
        if currentRegion == region and currentMapID == uiMapID and currentSummary then
            return
        end
        currentRegion, currentMapID = region, uiMapID
        currentSummary = ZoneInfo.GetZoneSummary(region, uiMapID, toGrid)
        if not currentSummary then
            card:Hide()
            return
        end

        local meta = currentSummary.meta
        titleText:SetText(currentSummary.name)
        local territoryLabel, tr, tg, tb = ZoneInfo.TerritoryInfo(meta and meta.territory)
        factionDot:SetColorTexture(tr, tg, tb, 1)
        subText:SetText(territoryLabel .. (region.title and (" · " .. region.title) or ""))
        if meta and meta.city then
            levelText:SetText(text.capital)
            levelText:SetTextColor(0.96, 0.85, 0.56)
        elseif meta and meta.min and meta.max then
            local lstr, r, g, b = ZoneInfo.FormatLevelRange(meta.min, meta.max)
            levelText:SetText(lstr)
            levelText:SetTextColor(r, g, b)
        else
            levelText:SetText("")
        end
        renderLayout()
    end

    function controller:SetRegion(region)
        if region ~= currentRegion then
            currentRegion, currentMapID, currentSummary = region, nil, nil
            card:Hide()
        end
    end

    function controller:GetCurrentMapID()
        return currentMapID
    end

    function controller:Clear()
        currentRegion, currentMapID, currentSummary = nil, nil, nil
        card:Hide()
    end

    return controller
end
