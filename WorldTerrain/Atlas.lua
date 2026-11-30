local _, ns = ...
local atlas = ns.atlas
if not atlas or not ns.RegisterPinProvider then
    return
end

local locale = GetLocale()
local spanish = locale == "esES" or locale == "esMX"
local text = spanish and {
    npc = "PNJ %d",
    quest = "Misión %d",
    objective = "Objetivo %d",
    start = "Inicio observado de la misión.",
    historical = "Inicio observado. Disponibilidad sin confirmar.",
    finish = "Entrega observada de la misión.",
    progress = "Aquí se registró progreso de la misión.",
    interaction = "Interacción observada cerca de este punto.",
    encounter = "Encuentro observado en esta zona.",
    localSource = "Tu observación",
} or {
    npc = "NPC %d",
    quest = "Quest %d",
    objective = "Objective %d",
    start = "Observed quest start.",
    historical = "Observed quest start. Availability unconfirmed.",
    finish = "Observed quest turn-in.",
    progress = "Quest progress was observed near this location.",
    interaction = "An interaction was observed near this location.",
    encounter = "An encounter was observed in this area.",
    localSource = "Your observation",
}

local MAX_NPC_SPAN = 4.5
local MAX_NPC_PINS = 24
local MAX_QUEST_PINS = 160
local MAX_START_PINS = 24
local MAX_LOCAL_NPCS = 384
local MAX_LOCAL_QUESTS = 384
local SPAN_YARDS = 64 * 1600 / 3
local localNames = {}
local atlasStarts, atlasNPCs = {}, {}
local GRID_SIDE = 64

local function cell(value)
    return math.max(0, math.min(GRID_SIDE - 1, math.floor(value * GRID_SIDE)))
end

local function indexPoint(index, region, x, y, point)
    local bins = index[region]
    if not bins then
        bins = {}
        index[region] = bins
    end
    local key = cell(y) * GRID_SIDE + cell(x)
    local bin = bins[key]
    if not bin then
        bin = {}
        bins[key] = bin
    end
    bin[#bin + 1] = point
end

-- Each observation belongs to one bin. The existing precise viewport and
-- eligibility checks still decide which points in the visited bins are shown.
local function visitVisible(index, context, visit)
    local bins = index[context.regionKey]
    if not bins then return end
    local bounds = context.gridBounds
    if not bounds then
        for _, bin in pairs(bins) do
            for _, point in ipairs(bin) do visit(point) end
        end
        return
    end
    local left, right = cell(bounds.left), cell(bounds.right)
    for y = cell(bounds.top), cell(bounds.bottom) do
        for x = left, right do
            local bin = bins[y * GRID_SIDE + x]
            if bin then
                for _, point in ipairs(bin) do visit(point) end
            end
        end
    end
end

for region, points in pairs(atlas.npcs) do
    for _, pin in ipairs(points) do
        indexPoint(atlasNPCs, region, pin[2], pin[3], pin)
    end
end
for questID, pins in pairs(atlas.quests) do
    for _, pin in ipairs(pins) do
        if pin[6] == "start" then
            indexPoint(atlasStarts, pin[1], pin[2], pin[3], { questID = questID, pin = pin })
        end
    end
end

local function plain(value)
    return not issecretvalue or not issecretvalue(value)
end

local function id(value)
    return plain(value) and type(value) == "number" and value > 0 and value < math.huge
        and value % 1 == 0
end

local function finite(value)
    return plain(value) and type(value) == "number" and value > -math.huge and value < math.huge
end

local function validText(value)
    return plain(value) and type(value) == "string" and value ~= ""
end

local function combatLocked()
    return InCombatLockdown and InCombatLockdown()
end

local function recorded()
    if type(WorldTerrainAtlasObservations) ~= "table" or WorldTerrainAtlasObservations.version ~= 1 then
        WorldTerrainAtlasObservations = { version = 1, npcs = {}, quests = {} }
    end
    local data = WorldTerrainAtlasObservations
    if type(data.npcs) ~= "table" then data.npcs = {} end
    if type(data.quests) ~= "table" then data.quests = {} end
    return data
end

local function inView(context, x, y, zoneID)
    if not finite(x) or not finite(y) or x < 0 or x > 1 or y < 0 or y > 1 then
        return false
    end
    local bounds = context.gridBounds
    if bounds then
        return x >= bounds.left and x <= bounds.right and y >= bounds.top and y <= bounds.bottom
    end
    return zoneID == context.uiMapID or context.regionMapID == context.uiMapID
end

local function pinSource(build)
    if build then
        return "EG Link · 1.60.1." .. build
    end
    return text.localSource
end

local function emitQuestPins(context, emit, data)
    if combatLocked() or not C_QuestLog or not C_QuestLog.GetNumQuestLogEntries or not C_QuestLog.GetInfo then
        return
    end
    local count = C_QuestLog.GetNumQuestLogEntries()
    if not finite(count) then
        return
    end
    local emitted, used, activeIDs = 0, {}, {}
    local current = {}
    for _, observation in ipairs(data.quests) do
        if type(observation) == "table" and id(observation.questID) then
            local entries = current[observation.questID] or {}
            entries[#entries + 1] = observation
            current[observation.questID] = entries
        end
    end
    for index = 1, math.min(count, 200) do
        local quest = C_QuestLog.GetInfo(index)
        if plain(quest) and type(quest) == "table" and plain(quest.isHeader)
            and not quest.isHeader and id(quest.questID) then
            local questID = quest.questID
            activeIDs[questID] = true
            local baseline = atlas.quests[questID] or {}
            local observations = current[questID] or {}
            local ready = C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID)
            if plain(ready) and not ready and C_QuestLog.IsComplete then
                ready = C_QuestLog.IsComplete(questID)
            end
            if plain(ready) and (#baseline > 0 or #observations > 0) then
                local title = validText(quest.title) and quest.title or text.quest:format(questID)
                local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questID)
                if not plain(objectives) or type(objectives) ~= "table" then objectives = {} end
                local perQuest = 0
                local function add(region, x, y, zoneID, build, kind, npcID, objective, allowStart)
                    if region ~= context.regionKey or not inView(context, x, y, zoneID)
                        or perQuest >= 12 or emitted >= MAX_QUEST_PINS
                        or (ready and kind ~= "end")
                        or (not ready and (kind == "end" or (kind == "start" and not allowStart))) then
                        return
                    end
                    local step = objective and objectives[objective]
                    if plain(step) and type(step) == "table" and plain(step.finished) and step.finished then
                        return
                    end
                    local cell = string.format("%d:%s:%d:%d:%d", questID, kind, objective or 0,
                        math.floor(x * 512), math.floor(y * 512))
                    if used[cell] then return end
                    used[cell] = true
                    local description = kind == "end" and text.finish
                        or (kind == "start" and text.start or text.progress)
                    if objective and objective > 0 then
                        local objectiveText = plain(step) and type(step) == "table" and step.text
                        description = (validText(objectiveText) and objectiveText
                            or text.objective:format(objective)) .. " · " .. description
                    end
                    emit({
                        grid = true, x = x, y = y, kind = kind, label = title, questID = questID,
                        npcID = id(npcID) and npcID or nil, source = pinSource(build),
                        description = description, priority = build and -5 or 2,
                    })
                    emitted, perQuest = emitted + 1, perQuest + 1
                end
                for _, observation in ipairs(observations) do
                    if observation.kind == "end" then
                        add(observation.region, observation.x, observation.y, observation.zone,
                            nil, observation.kind, observation.npcID)
                    end
                end
                local initialCount = perQuest
                for _, pin in ipairs(baseline) do
                    if pin[6] ~= "start" then
                        add(unpack(pin))
                    end
                end
                if not ready and perQuest == initialCount then
                    for _, observation in ipairs(observations) do
                        if observation.kind == "start" then
                            add(observation.region, observation.x, observation.y, observation.zone,
                                nil, observation.kind, observation.npcID, nil, true)
                        end
                    end
                    for _, pin in ipairs(baseline) do
                        if pin[6] == "start" then
                            add(pin[1], pin[2], pin[3], pin[4], pin[5], pin[6], pin[7], pin[8], true)
                        end
                    end
                end
            end
        end
    end
    return activeIDs
end

local function emitHistoricalStarts(context, emit, data, activeIDs)
    if not activeIDs or not finite(context.span) or context.span > MAX_NPC_SPAN then return end
    local centerX, centerY = context.centerX or 0.5, context.centerY or 0.5
    local candidates, availability = {}, {}
    local function candidate(questID, x, y, zoneID, build, npcID, title)
        if not id(questID) or activeIDs[questID] or not inView(context, x, y, zoneID) then return end
        if availability[questID] == nil then
            local complete = C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(questID)
            local active = C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID)
            availability[questID] = plain(complete) and not complete and plain(active) and not active
        end
        if availability[questID] then
            candidates[#candidates + 1] = {
                questID = questID, x = x, y = y, build = build, npcID = npcID, title = title,
                distance = (x - centerX) ^ 2 + (y - centerY) ^ 2,
            }
        end
    end
    for _, observation in ipairs(data.quests) do
        if type(observation) == "table" and observation.region == context.regionKey and observation.kind == "start" then
            candidate(observation.questID, observation.x, observation.y, observation.zone, nil,
                observation.npcID, observation.title)
        end
    end
    visitVisible(atlasStarts, context, function(entry)
        local pin = entry.pin
        candidate(entry.questID, pin[2], pin[3], pin[4], pin[5], pin[7])
    end)
    table.sort(candidates, function(a, b)
        local aIsLocal, bIsLocal = a.build == nil, b.build == nil
        if aIsLocal ~= bIsLocal then return aIsLocal end
        if a.distance ~= b.distance then return a.distance < b.distance end
        if a.questID ~= b.questID then return a.questID < b.questID end
        return (a.build or math.huge) > (b.build or math.huge)
    end)
    local seen, count = {}, 0
    for _, pin in ipairs(candidates) do
        local questID = pin.questID
        if not seen[questID] then
            seen[questID] = true
            local title = pin.title
            if not validText(title) and C_QuestLog.GetTitleForQuestID then
                title = C_QuestLog.GetTitleForQuestID(questID)
            end
            emit({
                grid = true, x = pin.x, y = pin.y, kind = "start", questID = questID,
                npcID = id(pin.npcID) and pin.npcID or nil,
                label = validText(title) and title or text.quest:format(questID),
                source = pinSource(pin.build), description = text.historical, priority = -12,
            })
            count = count + 1
            if count >= MAX_START_PINS then break end
        end
    end
end

local function emitNPCPins(context, emit, data)
    local span = context.span
    if not finite(span) or span > MAX_NPC_SPAN then return end
    local centerX, centerY = context.centerX or 0.5, context.centerY or 0.5
    local candidates = {}
    local function candidate(npcID, x, y, uiMapID, build, stable, name)
        if id(npcID) and inView(context, x, y, uiMapID) then
            local distance = (x - centerX) ^ 2 + (y - centerY) ^ 2
            candidates[#candidates + 1] = {
                id = npcID, x = x, y = y, build = build, stable = stable, name = name,
                rank = (not build and 3) or (stable and 2) or 1, distance = distance,
            }
        end
    end
    for _, record in ipairs(data.npcs) do
        if type(record) == "table" and record.region == context.regionKey then
            candidate(record.npcID, record.x, record.y, record.zone, nil, true, record.name)
        end
    end
    visitVisible(atlasNPCs, context, function(pin)
        candidate(unpack(pin))
    end)
    table.sort(candidates, function(a, b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.id < b.id
    end)
    local used = {}
    local count = 0
    local cellsPerWorld = 64 * 27 / math.max(span, 0.24)
    for _, pin in ipairs(candidates) do
        local cell = math.floor(pin.x * cellsPerWorld) .. ":" .. math.floor(pin.y * cellsPerWorld)
        if not used[cell] then
            used[cell] = true
            local name = localNames[pin.id] or pin.name
            local desc = pin.stable and text.interaction or text.encounter
            if type(LibQuestieDB) == "table" and type(LibQuestieDB.Npc) == "table"
                and type(LibQuestieDB.Npc.Get) == "function" then
                local ok, sub = pcall(LibQuestieDB.Npc.Get, pin.id, "subName")
                if ok and validText(sub) then
                    desc = "<" .. sub .. ">"
                end
            end
            emit({
                grid = true, x = pin.x, y = pin.y, kind = "npc", npcID = pin.id,
                label = validText(name) and name or text.npc:format(pin.id),
                description = desc,
                texture = pin.stable and [[Interface\GossipFrame\GossipGossipIcon]] or nil,
                source = pinSource(pin.build), priority = pin.rank,
            })
            count = count + 1
            if count >= MAX_NPC_PINS then break end
        end
    end
end

ns.RegisterPinProvider("Atlas", function(context, emit)
    local data = recorded()
    local activeIDs = emitQuestPins(context, emit, data)
    emitHistoricalStarts(context, emit, data, activeIDs)
    emitNPCPins(context, emit, data)
end)

local function interactionLocation()
    if combatLocked() or not C_Map or not C_Map.GetBestMapForUnit
        or not C_Map.GetPlayerMapPosition or not C_Map.GetWorldPosFromMapPos or not UnitGUID then
        return
    end
    local npcID, name
    for _, unit in ipairs({ "npc", "questnpc" }) do
        local guid = UnitGUID(unit)
        if plain(guid) and type(guid) == "string" then
            npcID = tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
            if id(npcID) then
                name = UnitName and UnitName(unit)
                break
            end
        end
    end
    if not id(npcID) then return end
    local mapID = C_Map.GetBestMapForUnit("player")
    if not id(mapID) then return end
    local position = C_Map.GetPlayerMapPosition(mapID, "player")
    if not plain(position) or not position then return end
    local continent, worldPosition = C_Map.GetWorldPosFromMapPos(mapID, position)
    if not finite(continent) or not plain(worldPosition) or not worldPosition then return end
    local north, west = worldPosition:GetXY()
    if not finite(north) or not finite(west) then return end
    local x, y = 0.5 - west / SPAN_YARDS, 0.5 - north / SPAN_YARDS
    if x < 0 or x > 1 or y < 0 or y > 1 then return end
    for region, terrain in pairs(ns.terrain or {}) do
        if terrain.continentID == continent then
            if validText(name) then
                name = name:gsub("[%c|]", ""):sub(1, 100)
            else
                name = nil
            end
            return { region = region, zone = mapID, npcID = npcID, x = x, y = y, name = name }
        end
    end
end

local function store(list, record, limit)
    for index = #list, 1, -1 do
        local old = list[index]
        if type(old) == "table" and record.npcID == old.npcID and record.questID == old.questID
            and record.kind == old.kind and record.region == old.region
            and finite(old.x) and finite(old.y)
            and math.abs(record.x - old.x) < 0.001 and math.abs(record.y - old.y) < 0.001 then
            table.remove(list, index)
            break
        end
    end
    list[#list + 1] = record
    while #list > limit do table.remove(list, 1) end
end

local function rememberQuest(data, location, questID, kind, title)
    if id(questID) then
        store(data.quests, {
            npcID = location.npcID, region = location.region, zone = location.zone,
            x = location.x, y = location.y, questID = questID, kind = kind,
            title = validText(title) and title:gsub("[%c|]", ""):sub(1, 200) or nil,
        }, MAX_LOCAL_QUESTS)
    end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "QUEST_LOG_UPDATE" or event == "PLAYER_REGEN_ENABLED" then
        ns.InvalidatePins()
        return
    end
    local location = interactionLocation()
    if not location then return end
    local data = recorded()
    store(data.npcs, location, MAX_LOCAL_NPCS)
    if location.name then localNames[location.npcID] = location.name end
    if event == "GOSSIP_SHOW" and C_GossipInfo then
        local offers = C_GossipInfo.GetAvailableQuests and C_GossipInfo.GetAvailableQuests()
        if plain(offers) and type(offers) == "table" then
            for _, offer in ipairs(offers) do
                if plain(offer) and type(offer) == "table" then
                    rememberQuest(data, location, offer.questID, "start", offer.title)
                end
            end
        end
        local active = C_GossipInfo.GetActiveQuests and C_GossipInfo.GetActiveQuests()
        if plain(active) and type(active) == "table" then
            for _, quest in ipairs(active) do
                if plain(quest) and type(quest) == "table" and plain(quest.isComplete) and quest.isComplete then
                    rememberQuest(data, location, quest.questID, "end")
                end
            end
        end
    elseif event == "QUEST_DETAIL" and GetQuestID then
        rememberQuest(data, location, GetQuestID(), "start", GetTitleText and GetTitleText())
    elseif event == "QUEST_COMPLETE" and GetQuestID then
        rememberQuest(data, location, GetQuestID(), "end")
    end
    ns.InvalidatePins()
end)
for _, event in ipairs({
    "QUEST_LOG_UPDATE", "PLAYER_REGEN_ENABLED", "GOSSIP_SHOW", "QUEST_DETAIL", "QUEST_COMPLETE",
    "MERCHANT_SHOW", "TRAINER_SHOW", "TAXIMAP_OPENED", "BANKFRAME_OPENED",
}) do
    events:RegisterEvent(event)
end
