local _, addon = ...

local SPAN_YARDS = 64 * 1600 / 3
local ORIGIN_YARDS = SPAN_YARDS / 2
local MEDIA_PATH = "Interface\\AddOns\\WorldTerrain\\Media\\"
local FLIGHT_SPAN = 56
local TRANSPORT_SPAN = 60
local CAVE_SPAN = 24
local MIN_ROUTE_SPAN = 6.5
local ROUTE_SPAN = 56
local MAX_ROUTE_LINES = 260

local locale = GetLocale and GetLocale() or "enUS"
local spanish = locale == "esES" or locale == "esMX"

local text = spanish and {
    source = "Enciclopedia",
    levelFmt = "Nivel %d–%d",
    levelSingleFmt = "Nivel %d",
    bossesPrefix = "Jefes: ",
    moreBosses = " (+%d más)",
    alliance = "Alianza",
    horde = "Horda",
    neutral = "Neutral",
    contested = "En disputa",
    sanctuary = "Santuario",
    territoryAlliance = "Territorio de la Alianza",
    territoryHorde = "Territorio de la Horda",
    territoryContested = "Territorio en disputa",
    territorySanctuary = "Santuario",
    flightMaster = "Maestro de vuelo",
    boat = "Barco",
    zeppelin = "Zepelín",
    airship = "Dirigible",
    cave = "Entrada de cueva / mina",
    dungeon = "Mazmorra",
    raid = "Banda",
    capital = "Capital",
} or {
    source = "Atlas",
    levelFmt = "Level %d–%d",
    levelSingleFmt = "Level %d",
    bossesPrefix = "Bosses: ",
    moreBosses = " (+%d more)",
    alliance = "Alliance",
    horde = "Horde",
    neutral = "Neutral",
    contested = "Contested",
    sanctuary = "Sanctuary",
    territoryAlliance = "Alliance territory",
    territoryHorde = "Horde territory",
    territoryContested = "Contested territory",
    territorySanctuary = "Sanctuary",
    flightMaster = "Flight master",
    boat = "Boat",
    zeppelin = "Zeppelin",
    airship = "Airship",
    cave = "Cave / mine entrance",
    dungeon = "Dungeon",
    raid = "Raid",
    capital = "Capital",
}

local ZoneInfo = {}
addon.ZoneInfo = ZoneInfo

local function finite(v)
    return (not issecretvalue or not issecretvalue(v))
        and type(v) == "number" and v == v and math.abs(v) < math.huge
end

local function worldBounds(region)
    local bounds = region and region.worldBounds
    if bounds then
        return bounds.left or ORIGIN_YARDS, bounds.top or ORIGIN_YARDS,
            bounds.right or -ORIGIN_YARDS, bounds.bottom or -ORIGIN_YARDS
    end
    return ORIGIN_YARDS, ORIGIN_YARDS, -ORIGIN_YARDS, -ORIGIN_YARDS
end

function ZoneInfo.WorldToGrid(region, north, west)
    if not region or not finite(north) or not finite(west) then
        return
    end
    local left, top, right, bottom = worldBounds(region)
    if right == left or bottom == top then
        return
    end
    local x = (west - left) / (right - left)
    local y = (north - top) / (bottom - top)
    if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
        return x, y
    end
end

function ZoneInfo.GridToWorld(region, gridX, gridY)
    if not region or not finite(gridX) or not finite(gridY) then
        return
    end
    local left, top, right, bottom = worldBounds(region)
    local west = left + gridX * (right - left)
    local north = top + gridY * (bottom - top)
    return north, west
end

function ZoneInfo.GetPlayerLevel()
    if UnitLevel then
        local lvl = UnitLevel("player")
        if finite(lvl) and lvl > 0 then
            return lvl
        end
    end
    return nil
end

function ZoneInfo.GetPlayerFactionMask()
    if UnitFactionGroup then
        local faction = UnitFactionGroup("player")
        if faction == "Alliance" then
            return 1
        elseif faction == "Horde" then
            return 2
        end
    end
    return 3
end

function ZoneInfo.LevelColor(minLevel, maxLevel, playerLevel)
    if not finite(minLevel) or not finite(maxLevel) then
        return 0.90, 0.85, 0.72
    end
    local level = finite(playerLevel) and playerLevel or ZoneInfo.GetPlayerLevel()
    if not level then
        return 0.96, 0.84, 0.48
    end
    local mid = (minLevel + maxLevel) * 0.5
    local diff = mid - level
    if diff <= -8 then
        return 0.65, 0.65, 0.65
    elseif diff <= -3 then
        return 0.45, 0.88, 0.45
    elseif diff <= 2 then
        return 0.98, 0.87, 0.40
    elseif diff <= 6 then
        return 1.00, 0.58, 0.25
    else
        return 1.00, 0.36, 0.36
    end
end

function ZoneInfo.FormatLevelRange(minLevel, maxLevel, playerLevel)
    if not finite(minLevel) or not finite(maxLevel) then
        return nil, 0.90, 0.85, 0.72
    end
    local r, g, b = ZoneInfo.LevelColor(minLevel, maxLevel, playerLevel)
    local label = minLevel == maxLevel and tostring(minLevel) or (minLevel .. "–" .. maxLevel)
    return label, r, g, b
end

function ZoneInfo.TerritoryInfo(territory)
    if territory == "alliance" then
        return text.territoryAlliance, 0.35, 0.68, 1.00
    elseif territory == "horde" then
        return text.territoryHorde, 0.96, 0.38, 0.38
    elseif territory == "sanctuary" then
        return text.territorySanctuary, 0.48, 0.88, 0.92
    end
    return text.territoryContested, 0.95, 0.78, 0.38
end

function ZoneInfo.GetZoneMeta(uiMapID)
    local data = addon.zoneData
    return data and data.zones and data.zones[uiMapID] or nil
end

local function resolveZoneName(uiMapID, fallback)
    if C_Map and C_Map.GetMapInfo and finite(uiMapID) then
        local info = C_Map.GetMapInfo(uiMapID)
        if info and (not issecretvalue or not issecretvalue(info))
            and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    return fallback
end

local function factionMatches(nodeMask, playerMask)
    if not finite(nodeMask) or nodeMask == 3 or not finite(playerMask) or playerMask == 3 then
        return true
    end
    if nodeMask == 1 then
        return playerMask == 1
    elseif nodeMask == 2 then
        return playerMask == 2
    end
    return true
end

local function transportFactionMatches(faction, playerMask)
    if not faction or not finite(playerMask) or playerMask == 3 then
        return true
    end
    if faction == "Alliance" then
        return playerMask == 1
    elseif faction == "Horde" then
        return playerMask == 2
    end
    return true
end

local function flightTexture(factionMask)
    if factionMask == 1 then
        return MEDIA_PATH .. "pin_flight_alliance.tga"
    elseif factionMask == 2 then
        return MEDIA_PATH .. "pin_flight_horde.tga"
    end
    return MEDIA_PATH .. "pin_flight_neutral.tga"
end

local function flightFactionLabel(factionMask)
    if factionMask == 1 then
        return text.alliance
    elseif factionMask == 2 then
        return text.horde
    end
    return text.neutral
end

local function resolveInstancePoint(region, entry, toGrid)
    if entry.continent ~= nil then
        if entry.continent ~= region.continentID then
            return
        end
        return ZoneInfo.WorldToGrid(region, entry.north, entry.west)
    elseif entry.map and entry.mx and entry.my and toGrid then
        return toGrid(region, entry.map, entry.mx, entry.my)
    end
end

function ZoneInfo.FindZoneAtPoint(region, gridX, gridY, toGrid)
    if not region or not finite(gridX) or not finite(gridY) then
        return
    end
    local north, west = ZoneInfo.GridToWorld(region, gridX, gridY)
    if not north then
        return
    end

    -- Prefer Blizzard's native map hit-testing when available.
    if C_Map and C_Map.GetMapPosFromWorldPos and C_Map.GetMapInfoAtPosition
        and finite(region.continentID) and finite(region.uiMapID) and CreateVector2D then
        local ok, resolved, pos = pcall(C_Map.GetMapPosFromWorldPos, region.continentID, CreateVector2D(north, west), region.uiMapID)
        if ok and resolved == region.uiMapID and pos and pos.GetXY then
            local mx, my = pos:GetXY()
            if finite(mx) and finite(my) and mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then
                local child = C_Map.GetMapInfoAtPosition(region.uiMapID, mx, my)
                if child and (not issecretvalue or not issecretvalue(child)) and finite(child.mapID)
                    and child.mapID ~= region.uiMapID then
                    local meta = ZoneInfo.GetZoneMeta(child.mapID)
                    local name = resolveZoneName(child.mapID, meta and meta.name)
                    return child.mapID, name, meta
                end
            end
        end
    end

    -- Fallback: nearest known zone center on this continent within reasonable range.
    local data = addon.zoneData
    local bestID, bestDist, bestMeta
    if data and data.zones and finite(region.continentID) then
        for mapID, meta in pairs(data.zones) do
            if meta.continent == region.continentID and finite(meta.north) and finite(meta.west) then
                local dn, dw = meta.north - north, meta.west - west
                local dist2 = dn * dn + dw * dw
                -- Cities have small footprints; require closer proximity to prefer a city over its surrounding zone.
                local limit2 = meta.city and (650 * 650) or (2600 * 2600)
                if dist2 <= limit2 and (not bestDist or dist2 < bestDist) then
                    bestID, bestDist, bestMeta = mapID, dist2, meta
                end
            end
        end
    end
    if bestID then
        return bestID, resolveZoneName(bestID, bestMeta.name), bestMeta
    end

    -- Secondary fallback for regions without continent zone entries (e.g. Zephras Isle).
    if finite(region.uiMapID) then
        local meta = ZoneInfo.GetZoneMeta(region.uiMapID)
        return region.uiMapID, resolveZoneName(region.uiMapID, region.title or (meta and meta.name)), meta
    end
end

local function pointZoneID(region, gridX, gridY, toGrid)
    local mapID = ZoneInfo.FindZoneAtPoint(region, gridX, gridY, toGrid)
    return mapID
end

function ZoneInfo.GetZoneSummary(region, uiMapID, toGrid)
    if not region or not finite(uiMapID) then
        return
    end
    local cache = region._zoneSummaryCache
    if not cache then
        cache = {}
        region._zoneSummaryCache = cache
    end
    local cached = cache[uiMapID]
    if cached then
        return cached
    end

    local data = addon.zoneData
    local meta = ZoneInfo.GetZoneMeta(uiMapID)
    local summary = {
        mapID = uiMapID,
        name = resolveZoneName(uiMapID, meta and meta.name) or region.title or "",
        meta = meta,
        dungeons = {},
        flights = {},
        transports = {},
        caves = {},
    }

    if data then
        for _, inst in ipairs(data.instances or {}) do
            local gx, gy = resolveInstancePoint(region, inst, toGrid)
            if gx and (inst.map == uiMapID or pointZoneID(region, gx, gy, toGrid) == uiMapID) then
                for _, wing in ipairs(inst.wings or {}) do
                    summary.dungeons[#summary.dungeons + 1] = {
                        id = wing.id,
                        name = wing.name,
                        raid = wing.raid,
                        min = wing.min,
                        max = wing.max,
                        x = gx,
                        y = gy,
                        bosses = data.bosses and data.bosses[wing.id] or nil,
                    }
                end
            end
        end

        for _, node in pairs(data.flights and data.flights.nodes or {}) do
            if node.continent == region.continentID then
                local gx, gy = ZoneInfo.WorldToGrid(region, node.north, node.west)
                if gx and pointZoneID(region, gx, gy, toGrid) == uiMapID then
                    summary.flights[#summary.flights + 1] = {
                        name = node.name,
                        faction = node.faction,
                        x = gx,
                        y = gy,
                    }
                end
            end
        end
        table.sort(summary.flights, function(a, b) return a.name < b.name end)

        local seenRoutes = {}
        for _, tr in ipairs(data.transports or {}) do
            if tr.continent == region.continentID and not seenRoutes[tr.route] then
                local gx, gy = ZoneInfo.WorldToGrid(region, tr.north, tr.west)
                if gx and pointZoneID(region, gx, gy, toGrid) == uiMapID then
                    seenRoutes[tr.route] = true
                    summary.transports[#summary.transports + 1] = {
                        kind = tr.kind,
                        route = tr.route,
                        x = gx,
                        y = gy,
                    }
                end
            end
        end

        for _, cave in ipairs(data.caves or {}) do
            if cave.continent == region.continentID then
                local gx, gy = ZoneInfo.WorldToGrid(region, cave.north, cave.west)
                if gx and pointZoneID(region, gx, gy, toGrid) == uiMapID then
                    summary.caves[#summary.caves + 1] = {
                        name = cave.name,
                        x = gx,
                        y = gy,
                    }
                end
            end
        end
        table.sort(summary.caves, function(a, b) return a.name < b.name end)
    end

    cache[uiMapID] = summary
    return summary
end

local function formatBosses(bossList)
    if type(bossList) ~= "table" or #bossList == 0 then
        return nil
    end
    local shown = {}
    local limit = math.min(#bossList, 7)
    for i = 1, limit do
        shown[i] = bossList[i]
    end
    local line = text.bossesPrefix .. table.concat(shown, ", ")
    if #bossList > limit then
        line = line .. text.moreBosses:format(#bossList - limit)
    end
    return line
end

local function emitWorldPOIs(context, emit)
    local data = addon.zoneData
    local region = context.region
    if not data or not region then
        return
    end
    local playerLevel = ZoneInfo.GetPlayerLevel()
    local playerMask = ZoneInfo.GetPlayerFactionMask()
    local showAllFactions = type(WorldTerrainSettings) == "table" and WorldTerrainSettings.showAllFactions == true

    -- 1. Dungeons & Raids
    if addon.IsPinLayerEnabled("dungeons") then
        for _, inst in ipairs(data.instances or {}) do
            local gx, gy
            local mapID, mx, my
            if inst.continent ~= nil then
                if inst.continent == region.continentID then
                    gx, gy = ZoneInfo.WorldToGrid(region, inst.north, inst.west)
                end
            elseif inst.map and inst.mx and inst.my then
                -- Let Pins.lua convert map coordinates via toGrid when the zone is active.
                local knownZone = false
                for _, zid in ipairs(context.zoneMapIDs or {}) do
                    if zid == inst.map then
                        knownZone = true
                        break
                    end
                end
                if knownZone then
                    mapID, mx, my = inst.map, inst.mx, inst.my
                end
            end
            if gx or mapID then
                local wings = inst.wings or {}
                local hasRaid = false
                local title
                if #wings == 1 then
                    title = wings[1].name
                    hasRaid = wings[1].raid == true
                elseif #wings > 1 then
                    local names = {}
                    for _, w in ipairs(wings) do
                        if w.raid then hasRaid = true end
                        names[#names + 1] = w.name
                    end
                    title = wings[1].name:match("^([^%-]+)") or wings[1].name
                    title = title:gsub("%s+$", "")
                end
                if title then
                    local details = {}
                    local seenBossMaps = {}
                    for _, w in ipairs(wings) do
                        local lvlText, r, g, b = ZoneInfo.FormatLevelRange(w.min, w.max, playerLevel)
                        local tag = w.raid and text.raid or text.dungeon
                        details[#details + 1] = {
                            text = ("%s (%s · %s)"):format(w.name, tag, lvlText or "?"),
                            r = r, g = g, b = b,
                        }
                        if not seenBossMaps[w.id] and data.bosses and data.bosses[w.id] then
                            seenBossMaps[w.id] = true
                            local bossLine = formatBosses(data.bosses[w.id])
                            if bossLine then
                                details[#details + 1] = { text = bossLine, r = 0.82, g = 0.84, b = 0.88 }
                            end
                        end
                    end
                    local candidate = {
                        kind = hasRaid and "raid" or "dungeon",
                        label = title,
                        source = text.source,
                        details = details,
                        priority = hasRaid and 18 or 12,
                        focusSpan = 1.4,
                    }
                    if gx then
                        candidate.x, candidate.y, candidate.grid = gx, gy, true
                    else
                        candidate.mapID, candidate.x, candidate.y = mapID, mx, my
                    end
                    emit(candidate)
                end
            end
        end
    end

    -- 2. Flight Masters
    if addon.IsPinLayerEnabled("flights") and finite(region.continentID) then
        for _, node in pairs(data.flights and data.flights.nodes or {}) do
            if node.continent == region.continentID
                and (showAllFactions or factionMatches(node.faction, playerMask)) then
                local gx, gy = ZoneInfo.WorldToGrid(region, node.north, node.west)
                if gx then
                    emit({
                        kind = "flight",
                        label = node.name,
                        x = gx,
                        y = gy,
                        grid = true,
                        source = flightFactionLabel(node.faction),
                        description = text.flightMaster,
                        texture = flightTexture(node.faction),
                        maxSpan = FLIGHT_SPAN,
                        focusSpan = 1.8,
                        priority = 6,
                    })
                end
            end
        end
    end

    -- 3. Boats, Zeppelins & Airships
    if addon.IsPinLayerEnabled("transports") and finite(region.continentID) then
        for _, tr in ipairs(data.transports or {}) do
            if tr.continent == region.continentID
                and (showAllFactions or transportFactionMatches(tr.faction, playerMask)) then
                local gx, gy = ZoneInfo.WorldToGrid(region, tr.north, tr.west)
                if gx then
                    local kindLabel = tr.kind == "boat" and text.boat
                        or (tr.kind == "zeppelin" and text.zeppelin or text.airship)
                    local tex = tr.kind == "boat" and (MEDIA_PATH .. "pin_boat.tga")
                        or (MEDIA_PATH .. "pin_zeppelin.tga")
                    emit({
                        kind = "transport",
                        label = tr.route,
                        x = gx,
                        y = gy,
                        grid = true,
                        source = kindLabel,
                        texture = tex,
                        maxSpan = TRANSPORT_SPAN,
                        focusSpan = 2.0,
                        priority = 4,
                    })
                end
            end
        end
    end

    -- 4. Caves & Mines
    if addon.IsPinLayerEnabled("caves") and finite(region.continentID) then
        for _, cave in ipairs(data.caves or {}) do
            if cave.continent == region.continentID then
                local gx, gy = ZoneInfo.WorldToGrid(region, cave.north, cave.west)
                if gx then
                    emit({
                        kind = "cave",
                        label = cave.name,
                        x = gx,
                        y = gy,
                        grid = true,
                        source = text.source,
                        description = text.cave,
                        maxSpan = CAVE_SPAN,
                        focusSpan = 0.85,
                        priority = 0,
                    })
                end
            end
        end
    end
end

if addon.RegisterPinProvider then
    addon.RegisterPinProvider("WorldPOIs", emitWorldPOIs)
end

-- Flight & Maritime Route Line Renderer on the Viewer's Annotation Layer.
function addon.CreateRouteOverlay(viewer)
    local parent = viewer:GetAnnotationLayer()
    local host = CreateFrame("Frame", nil, parent)
    host:SetAllPoints()
    local lines = {}
    local activeRegion
    local usedCount = 0
    local visibleCount = 0

    local function acquireLine(index)
        local line = lines[index]
        if not line then
            if host.CreateLine then
                line = host:CreateLine(nil, "BACKGROUND")
                line._isNativeLine = true
            else
                line = host:CreateTexture(nil, "BACKGROUND")
                line:SetColorTexture(1, 1, 1, 1)
                line._isNativeLine = false
            end
            lines[index] = line
        end
        return line
    end

    local function clipSegment(x1, y1, x2, y2, width, height)
        if not finite(width) or not finite(height) or width <= 2 or height <= 2 then
            return x1, y1, x2, y2
        end
        local dx, dy = x2 - x1, y2 - y1
        local t0, t1 = 0, 1
        local p = { -dx, dx, -dy, dy }
        local q = { x1, width - x1, y1, height - y1 }
        for i = 1, 4 do
            local pi, qi = p[i], q[i]
            if pi == 0 then
                if qi < 0 then
                    return nil
                end
            else
                local r = qi / pi
                if pi < 0 then
                    if r > t1 then return nil end
                    if r > t0 then t0 = r end
                else
                    if r < t0 then return nil end
                    if r < t1 then t1 = r end
                end
            end
        end
        return x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
    end

    local function drawSegment(x1, y1, x2, y2, r, g, b, a, thickness, width, height)
        if usedCount >= MAX_ROUTE_LINES then
            return
        end
        local cx1, cy1, cx2, cy2 = clipSegment(x1, y1, x2, y2, width, height)
        if not cx1 then
            return
        end
        local dx, dy = cx2 - cx1, cy2 - cy1
        local len = math.sqrt(dx * dx + dy * dy)
        if len < 2 then
            return
        end
        usedCount = usedCount + 1
        local line = acquireLine(usedCount)
        -- Camera movement usually changes the endpoints and leaves the style alone.
        if line._routeRed ~= r or line._routeGreen ~= g or line._routeBlue ~= b or line._routeAlpha ~= a then
            line:SetColorTexture(r, g, b, a)
            line._routeRed, line._routeGreen, line._routeBlue, line._routeAlpha = r, g, b, a
        end
        if line._isNativeLine then
            if line._routeThickness ~= thickness then
                line:SetThickness(thickness)
                line._routeThickness = thickness
            end
            line:SetStartPoint("BOTTOMLEFT", host, cx1, cy1)
            line:SetEndPoint("BOTTOMLEFT", host, cx2, cy2)
        else
            line:SetSize(len, thickness)
            line:ClearAllPoints()
            line:SetPoint("CENTER", host, "BOTTOMLEFT", (cx1 + cx2) * 0.5, (cy1 + cy2) * 0.5)
            if line.SetRotation then
                line:SetRotation(math.atan2(dy, dx))
            end
        end
        if usedCount > visibleCount then
            line:Show()
            visibleCount = usedCount
        end
    end

    local function hideUnused()
        for i = usedCount + 1, visibleCount do
            lines[i]:Hide()
        end
        visibleCount = usedCount
    end

    local overlay = {}

    function overlay:SetRegion(region)
        activeRegion = region
    end

    function overlay:Clear()
        usedCount = 0
        hideUnused()
    end

    function overlay:Draw()
        usedCount = 0
        local data = addon.zoneData
        if not activeRegion or not data or not viewer:IsVisible()
            or not addon.IsPinLayerEnabled("routes") then
            hideUnused()
            return
        end
        local span = viewer:GetViewSpan() or 64
        -- Hide flight/sea vectors at close city zoom so straight lines never slash across cities.
        if span < MIN_ROUTE_SPAN or span > ROUTE_SPAN then
            hideUnused()
            return
        end
        local fade = math.min(1, math.max(0.25, (span - MIN_ROUTE_SPAN) / 6.5))
        local viewW, viewH
        if viewer.GetSize then
            viewW, viewH = viewer:GetSize()
        end
        local project = viewer.ProjectWorldPoint or viewer.ProjectMapPoint
        local playerMask = ZoneInfo.GetPlayerFactionMask()
        local showAllFactions = type(WorldTerrainSettings) == "table" and WorldTerrainSettings.showAllFactions == true

        -- Flight network arcs
        if addon.IsPinLayerEnabled("flights") then
            for _, link in ipairs(data.flights and data.flights.links or {}) do
                if link.continent == activeRegion.continentID
                    and (showAllFactions or factionMatches(link.faction, playerMask)) then
                    local pts = link.points
                    local r, g, b = 0.94, 0.80, 0.44
                    if link.faction == 1 then
                        r, g, b = 0.45, 0.72, 1.00
                    elseif link.faction == 2 then
                        r, g, b = 0.98, 0.46, 0.44
                    end
                    local prevX, prevY
                    for i = 1, #pts - 1, 2 do
                        local gx, gy = ZoneInfo.WorldToGrid(activeRegion, pts[i], pts[i + 1])
                        if gx then
                            local sx, sy = project(viewer, gx, gy, 24)
                            if sx and prevX then
                                drawSegment(prevX, prevY, sx, sy, r, g, b, 0.30 * fade, 1.3, viewW, viewH)
                            end
                            prevX, prevY = sx, sy
                        else
                            prevX, prevY = nil, nil
                        end
                    end
                end
            end
        end

        -- Boat / Zeppelin / Airship sea routes
        if addon.IsPinLayerEnabled("transports") then
            for _, sail in ipairs(data.sailings or {}) do
                local r, g, b = 0.62, 0.84, 0.98
                local lift = 4
                if sail.kind ~= "boat" then
                    r, g, b = 0.96, 0.72, 0.44
                    lift = 45
                end
                for _, piece in ipairs(sail.pieces or {}) do
                    if piece.continent == activeRegion.continentID then
                        local pts = piece.points
                        local prevX, prevY
                        for i = 1, #pts - 1, 2 do
                            local gx, gy = ZoneInfo.WorldToGrid(activeRegion, pts[i], pts[i + 1])
                            if gx then
                                local sx, sy = project(viewer, gx, gy, lift)
                                if sx and prevX then
                                    drawSegment(prevX, prevY, sx, sy, r, g, b, 0.40 * fade, 1.4, viewW, viewH)
                                end
                                prevX, prevY = sx, sy
                            else
                                prevX, prevY = nil, nil
                            end
                        end
                    end
                end
            end
        end

        hideUnused()
    end

    return overlay
end
