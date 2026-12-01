local _, addon = ...

local function importModule(name)
    if type(QuestieLoader) ~= "table" or type(QuestieLoader.ImportModule) ~= "function" then return end
    local ok, module = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
    if ok and type(module) == "table" then return module end
end

-- The public quest callback can fire before the world icon reaches Questie's
-- draw queue. Secure post-hooks catch delivery/removal and coalesce batches.
local attachedAPI
local hooked = setmetatable({}, { __mode = "k" })
local refreshQueued
local function invalidateSoon()
    if refreshQueued then return end
    if not C_Timer or not C_Timer.After then
        addon.InvalidatePins()
        return
    end
    refreshQueued = true
    C_Timer.After(0.10, function()
        refreshQueued = false
        addon.InvalidatePins()
    end)
end

local function hook(module, method, callback)
    if not hooksecurefunc or not module or type(module[method]) ~= "function" then return end
    local methods = hooked[module]
    if not methods then
        methods = {}
        hooked[module] = methods
    end
    if not methods[method] and pcall(hooksecurefunc, module, method, callback) then
        methods[method] = true
    end
end

local function mapRegistryChanged(_, owner)
    if owner == Questie then invalidateSoon() end
end

local function worldFrameChanged(frame)
    if frame and not frame.miniMapIcon then invalidateSoon() end
end

local function attachModules()
    local hbd = importModule("HBDPins")
    hook(hbd, "AddWorldMapIconMap", mapRegistryChanged)
    hook(hbd, "AddWorldMapIconWorld", mapRegistryChanged)
    hook(hbd, "RemoveWorldMapIcon", mapRegistryChanged)
    hook(hbd, "RemoveAllWorldMapIcons", mapRegistryChanged)
    local visibility = importModule("MapIconVisibility")
    for _, method in ipairs({ "ToggleWorldMap", "ShowQuestIcons", "HideQuestIcons", "ShowManualIcons", "HideManualIcons" }) do
        hook(visibility, method, invalidateSoon)
    end
    local paths = importModule("QuestieWaypoints")
    hook(paths, "Add", worldFrameChanged)
    hook(paths, "RemoveOwner", worldFrameChanged)
    hook(paths, "OwnerChanged", worldFrameChanged)
    hook(paths, "SetSolo", invalidateSoon)
    hook(paths, "Refresh", invalidateSoon)
    return hbd, paths
end

local function listenForUpdates()
    local api = type(Questie) == "table" and Questie.API
    if type(api) ~= "table" or api == attachedAPI then return end
    attachedAPI = api
    local function onReady()
        attachModules()
        invalidateSoon()
    end
    if type(api.RegisterForQuestUpdates) == "function" then
        pcall(api.RegisterForQuestUpdates, invalidateSoon)
    end
    if type(api.RegisterOnReady) == "function" then
        pcall(api.RegisterOnReady, onReady)
    elseif api.isReady then
        onReady()
    end
end

local function positiveID(id)
    return type(id) == "number" and id > 0 and id < math.huge and id % 1 == 0
end

local function percent(value)
    return type(value) == "number" and value >= 0 and value <= 100
end

local function knownSpawn(spawns, frame)
    local entries = type(spawns) == "table" and frame.AreaID and spawns[frame.AreaID]
    if type(entries) ~= "table" then return false end
    for _, point in ipairs(entries) do
        if type(point) == "table" and point[1] == frame.x and point[2] == frame.y then
            return true
        end
    end
    return false
end

local function questNPC(frame, data, quest, getNPC)
    if data.Type == "available" or data.Type == "complete" then
        if data.StarterInDungeon or (data.StarterType and data.StarterType ~= "NPC") then return end
        if not quest then return end
        local relation = quest.Finisher
        if data.Type == "available" then relation = quest.Starts end
        if type(relation) ~= "table" or type(relation.NPC) ~= "table" then return end
        local selected
        for _, id in ipairs(relation.NPC) do
            local npc = getNPC(id)
            -- Native notes for NPCs inside dungeons can be projected to an
            -- entrance. Require the actual NPC's spawn on this exact map.
            if npc and npc.name == data.Name and knownSpawn(npc.spawns, frame) then
                if selected and selected ~= id then return end
                selected = id
            end
        end
        return selected
    end

    local id = data.ObjectiveTargetId
    local objective = data.ObjectiveData
    if not positiveID(id) or type(objective) ~= "table" or type(objective.spawnList) ~= "table" then return end
    -- Item drops can share an ID with a game object. Questie's typed
    -- objective tooltips retain the original entity namespace.
    local key = "m_" .. id
    local spawn = objective.spawnList[key] or objective.spawnList[id]
    if type(spawn) == "table" and spawn.TooltipKey == key and knownSpawn(spawn.Spawns, frame) then
        return id
    end
end

local function readFrame(frame, allowed, emit, getNPC)
    if frame.hidden or frame.miniMapIcon or frame._needsUnload or not allowed[frame.UiMapID] then return end
    local data = frame.data
    if type(data) ~= "table" or not positiveID(data.Id) or not percent(frame.x) or not percent(frame.y) then return end
    local quest = type(data.QuestData) == "table" and data.QuestData or nil
    local label = data.Name or (quest and quest.name)
    if type(label) ~= "string" or label == "" then return end

    local kind, id = "quest"
    local description = quest and quest.name
    if frame.isManualIcon then
        if frame.manualType == "Flight Master"
            and addon.IsPinLayerEnabled and addon.IsPinLayerEnabled("flights") then
            return
        end
        kind = "npc"
        local npc = data.npcData
        if type(npc) == "table" then
            if knownSpawn(npc.spawns, frame) then id = data.Id end
            if type(npc.subName) == "string" and npc.subName ~= "" then
                description = "<" .. npc.subName .. ">"
            end
        end
        if not description and type(data.ManualTooltipData) == "table"
            and type(data.ManualTooltipData.Title) == "string" and data.ManualTooltipData.Title ~= "" then
            description = data.ManualTooltipData.Title
        elseif not description and type(frame.manualType) == "string" and frame.manualType ~= "" then
            description = frame.manualType
        end
    else
        if data.Type == "available" then kind = "start" end
        if data.Type == "complete" then kind = "end" end
        id = questNPC(frame, data, quest, getNPC)
    end
    local region = frame.texture
    local atlas = region and type(region.GetAtlas) == "function" and region:GetAtlas()
    local texture = region and type(region.GetTexture) == "function" and region:GetTexture()
    emit({
        mapID = frame.UiMapID, x = frame.x / 100, y = frame.y / 100, kind = kind,
        questID = not frame.isManualIcon and data.Id or nil, npcID = id, modelNPC = id ~= nil,
        label = label, description = description, source = "Questie", atlas = atlas,
        texture = texture or (Questie.usedIcons and Questie.usedIcons[data.Icon]),
    })
end

local function readPatrols(registry, allowed, emit, registered)
    if not registry or type(registry.paths) ~= "table" or type(registry.WorldMapAlpha) ~= "function" then return end
    local language = GetLocale and GetLocale()
    local caption = (language == "esES" or language == "esMX") and "Patrulla · %d/%d" or "Patrol · %d/%d"
    local seen = {}
    for path in pairs(registry.paths) do
        if type(path) == "table" and allowed[path.uiMapId] and type(path.route) == "string"
            and not seen[path.route] and type(path.points) == "table" and type(path.data) == "table"
            and type(path.owner) == "table" and path.owner.data == path.data and not path.owner._needsUnload
            and (not registered or registered[path.owner]) then
            local npcID = tonumber(path.route:match("^m_(%d+):"))
            local alpha = positiveID(npcID) and registry.WorldMapAlpha(path)
            if type(alpha) == "number" and alpha > 0 and type(path.data.Name) == "string" then
                seen[path.route] = true
                for index, point in ipairs(path.points) do
                    if type(point) == "table" and percent(point.x) and percent(point.y) then
                        emit({mapID = path.uiMapId, x = point.x / 100, y = point.y / 100,
                            kind = "npc", npcID = npcID, source = "Questie", label = path.data.Name,
                            description = caption:format(index, #path.points), priority = 12})
                    end
                end
            end
        end
    end
end

local function readNamedFrames(map, read)
    local seen = {}
    local function collect(id, notes, manual)
        if not positiveID(id) or type(notes) ~= "table" then return end
        for _, name in pairs(notes) do
            local frame = type(name) == "string" and _G[name]
            local data = type(frame) == "table" and frame.data
            if type(data) == "table" and data.Id == id and (not not frame.isManualIcon) == manual
                and not seen[frame] then
                seen[frame] = true
                read(frame)
            end
        end
    end
    if type(map.questIdFrames) == "table" then
        for id, notes in pairs(map.questIdFrames) do collect(id, notes, false) end
    end
    if type(map.manualFrames) == "table" then
        for _, category in pairs(map.manualFrames) do
            if type(category) == "table" then
                for id, notes in pairs(category) do collect(id, notes, true) end
            end
        end
    end
end

local SERVICE_SPAN = 5.5
local SERVICE_CHUNK_SIZE = 120
local SERVICE_ICONS = {
    Banker = [[Interface\Minimap\Tracking\Banker]],
    Auctioneer = [[Interface\Minimap\Tracking\Auctioneer]],
    Innkeeper = [[Interface\Minimap\Tracking\Innkeeper]],
    Repair = [[Interface\Minimap\Tracking\Repair]],
    ["Class Trainer"] = [[Interface\Minimap\Tracking\Class]],
    ["Portal Trainer"] = [[Interface\Minimap\Tracking\Class]],
    ["Stable Master"] = [[Interface\Minimap\Tracking\StableMaster]],
    ["Weapon Master"] = [[Interface\Minimap\Tracking\Class]],
    ["Profession Trainer"] = [[Interface\Minimap\Tracking\Profession]],
    Mailbox = [[Interface\Minimap\Tracking\Mailbox]],
    Transmogrifier = [[Interface\Minimap\Tracking\Transmogrifier]],
    Barber = [[Interface\Minimap\Tracking\Barbershop]],
}
local SERVICE_TYPES = {
    "Auctioneer", "Banker", "Innkeeper", "Mailbox", "Repair",
    "Transmogrifier", "Barber", "Weapon Master", "Profession Trainer",
}
local SERVICE_CAPS = {
    Auctioneer = 6,
    Banker = 6,
    Innkeeper = 6,
    Mailbox = 8,
    Repair = 6,
    ["Class Trainer"] = 6,
    ["Portal Trainer"] = 4,
    ["Stable Master"] = 4,
    ["Weapon Master"] = 4,
    ["Profession Trainer"] = 8,
    Transmogrifier = 4,
    Barber = 4,
}
local SERVICE_PRIORITY = {
    Auctioneer = 18,
    Banker = 16,
    Innkeeper = 15,
    Mailbox = 14,
    Repair = 11,
    ["Class Trainer"] = 10,
    ["Portal Trainer"] = 10,
    ["Stable Master"] = 9,
    Transmogrifier = 9,
    ["Weapon Master"] = 8,
    ["Profession Trainer"] = 8,
    Barber = 8,
}
local SERVICE_LABELS_ES = {
    Banker = "Banco",
    Auctioneer = "Casa de subastas",
    Innkeeper = "Posada",
    Repair = "Reparación",
    Mailbox = "Buzón de correo",
    ["Class Trainer"] = "Instructor de clase",
    ["Portal Trainer"] = "Instructor de portales",
    ["Stable Master"] = "Maestro de establos",
    ["Weapon Master"] = "Maestro de armas",
    ["Profession Trainer"] = "Instructor de profesión",
    Transmogrifier = "Transfiguración",
    Barber = "Peluquería",
}
local SERVICE_LABELS_EN = {
    Banker = "Banker",
    Auctioneer = "Auctioneer",
    Innkeeper = "Innkeeper",
    Repair = "Repair",
    Mailbox = "Mailbox",
    ["Class Trainer"] = "Class Trainer",
    ["Portal Trainer"] = "Portal Trainer",
    ["Stable Master"] = "Stable Master",
    ["Weapon Master"] = "Weapon Master",
    ["Profession Trainer"] = "Profession Trainer",
    Transmogrifier = "Transmogrifier",
    Barber = "Barber",
}

local function serviceRoleLabel(serviceType)
    local language = GetLocale and GetLocale()
    local labels = (language == "esES" or language == "esMX") and SERVICE_LABELS_ES or SERVICE_LABELS_EN
    return labels[serviceType] or serviceType
end

local serviceIndex = {
    state = "idle", -- "idle" | "building" | "ready"
    byMap = {},
}

local function queryNPCField(db, getNPC, npcID, field)
    if db and type(db.QueryNPCSingle) == "function" then
        local ok, val = pcall(db.QueryNPCSingle, npcID, field)
        if ok then return val end
    end
    local npc = getNPC(npcID)
    return type(npc) == "table" and npc[field] or nil
end

local function queryObjectField(db, objectID, field)
    if db and type(db.QueryObjectSingle) == "function" then
        local ok, val = pcall(db.QueryObjectSingle, objectID, field)
        if ok and val ~= nil then return val end
    end
    if db and type(db.GetObject) == "function" then
        local ok, obj = pcall(db.GetObject, db, objectID)
        if ok and type(obj) == "table" then return obj[field] end
    end
    return nil
end

local function startServiceIndex(getNPC)
    if serviceIndex.state ~= "idle" then return end
    local townsfolk = importModule("Townsfolk")
    local zoneDB = importModule("ZoneDB")
    local db = importModule("QuestieDB")
    if type(townsfolk) ~= "table"
        or not zoneDB or type(zoneDB.GetUiMapIdByAreaId) ~= "function" then
        return
    end
    local isFriendly = db and type(db.IsFriendlyToPlayer) == "function" and db.IsFriendlyToPlayer or nil
    local queue = {}
    local seenNPCs = {}
    local seenObjects = {}
    local function enqueueList(serviceType, idList, maxPerMap, isObject)
        if type(idList) ~= "table" then return end
        local seen = isObject and seenObjects or seenNPCs
        local cap = maxPerMap or SERVICE_CAPS[serviceType] or 8
        for _, entityID in ipairs(idList) do
            if positiveID(entityID) and not seen[entityID] then
                seen[entityID] = true
                queue[#queue + 1] = { id = entityID, kind = serviceType, cap = cap, isObject = isObject == true }
            end
        end
    end

    if type(townsfolk.townsfolk) == "table" then
        for _, serviceType in ipairs(SERVICE_TYPES) do
            enqueueList(serviceType, townsfolk.townsfolk[serviceType], SERVICE_CAPS[serviceType], serviceType == "Mailbox")
        end
    end
    if type(townsfolk.factionSpecificTownsfolk) == "table" then
        local faction = type(UnitFactionGroup) == "function" and UnitFactionGroup("player") or nil
        local factionMap = faction and townsfolk.factionSpecificTownsfolk[faction]
        if type(factionMap) == "table" then
            enqueueList("Mailbox", factionMap["Mailbox"], SERVICE_CAPS.Mailbox, true)
        end
    end
    if type(UnitClass) == "function" and type(townsfolk.classSpecificTownsfolk) == "table" then
        local _, classToken = UnitClass("player")
        local classMap = classToken and townsfolk.classSpecificTownsfolk[classToken]
        if type(classMap) == "table" then
            for _, serviceType in ipairs({ "Class Trainer", "Portal Trainer", "Stable Master" }) do
                enqueueList(serviceType, classMap[serviceType], SERVICE_CAPS[serviceType], false)
            end
        end
    end
    if type(townsfolk.professionTrainers) == "table" then
        for _, idList in pairs(townsfolk.professionTrainers) do
            enqueueList("Profession Trainer", idList, SERVICE_CAPS["Profession Trainer"], false)
        end
    end

    if #queue == 0 then
        serviceIndex.state = "ready"
        return
    end

    serviceIndex.state = "building"
    local byMap = {}
    local countsByMapType = {}
    local cellsByMapType = {}
    local cursor = 1

    local function processChunk()
        local limit = math.min(#queue, cursor + SERVICE_CHUNK_SIZE - 1)
        for idx = cursor, limit do
            local item = queue[idx]
            local entityID, serviceType, isObject = item.id, item.kind, item.isObject
            local spawns
            local resolvedAsObject = false
            local allowedEntity = true
            if isObject then
                spawns = queryObjectField(db, entityID, "spawns")
                if type(spawns) == "table" then
                    resolvedAsObject = true
                else
                    -- Fallback if a table provided NPC IDs under Mailbox
                    local friendly = queryNPCField(db, getNPC, entityID, "friendlyToFaction")
                    allowedEntity = not isFriendly or not friendly or isFriendly(friendly)
                    if allowedEntity then
                        spawns = queryNPCField(db, getNPC, entityID, "spawns")
                    end
                end
            else
                local friendly = queryNPCField(db, getNPC, entityID, "friendlyToFaction")
                allowedEntity = not isFriendly or not friendly or isFriendly(friendly)
                if allowedEntity then
                    spawns = queryNPCField(db, getNPC, entityID, "spawns")
                end
            end
            if allowedEntity and type(spawns) == "table" then
                local name, subName
                local roleLabel = serviceRoleLabel(serviceType)
                for areaID, coords in pairs(spawns) do
                    local ok, uiMapID = pcall(zoneDB.GetUiMapIdByAreaId, zoneDB, areaID)
                    if ok and uiMapID and type(coords) == "table" then
                        -- One ID (a mailbox object above all) can own several
                        -- spawns per area; each gets the cell dedup and cap.
                        for _, pt in ipairs(coords) do
                            if type(pt) == "table" and percent(pt[1]) and percent(pt[2]) then
                                local typeKey = uiMapID .. ":" .. serviceType
                                local count = countsByMapType[typeKey] or 0
                                local cellKey = typeKey .. ":" .. math.floor(pt[1] * 0.5) .. ":" .. math.floor(pt[2] * 0.5)
                                if count < item.cap and not cellsByMapType[cellKey] then
                                    cellsByMapType[cellKey] = true
                                    countsByMapType[typeKey] = count + 1
                                    if name == nil then
                                        if resolvedAsObject then
                                            name = queryObjectField(db, entityID, "name") or roleLabel
                                            subName = ""
                                        else
                                            name = queryNPCField(db, getNPC, entityID, "name") or roleLabel
                                            subName = queryNPCField(db, getNPC, entityID, "subName") or ""
                                        end
                                        if serviceType == "Mailbox" and (name == "" or name == "Mailbox") then
                                            name = roleLabel
                                        end
                                    end
                                    local desc
                                    if type(subName) == "string" and subName ~= "" and subName:lower() ~= roleLabel:lower() then
                                        desc = roleLabel .. " · <" .. subName .. ">"
                                    else
                                        desc = roleLabel
                                    end
                                    local list = byMap[uiMapID]
                                    if not list then
                                        list = {}
                                        byMap[uiMapID] = list
                                    end
                                    list[#list + 1] = {
                                        mapID = uiMapID, x = pt[1] / 100, y = pt[2] / 100,
                                        kind = "service", serviceType = serviceType,
                                        npcID = not isObject and entityID or nil,
                                        modelNPC = not isObject,
                                        label = name, description = desc,
                                        source = "Questie", texture = SERVICE_ICONS[serviceType],
                                        maxSpan = SERVICE_SPAN, priority = SERVICE_PRIORITY[serviceType] or 8,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end
        cursor = limit + 1
        if cursor <= #queue then
            if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
                C_Timer.After(0, processChunk)
            else
                processChunk()
            end
        else
            serviceIndex.byMap = byMap
            serviceIndex.state = "ready"
            if addon.InvalidatePins then
                addon.InvalidatePins()
            end
        end
    end

    if type(C_Timer) == "table" and type(C_Timer.After) == "function" and #queue > SERVICE_CHUNK_SIZE then
        C_Timer.After(0, processChunk)
    else
        processChunk()
    end
end

local function emitTownsfolkServices(context, allowed, emit, getNPC)
    if not addon.IsPinLayerEnabled or not addon.IsPinLayerEnabled("services") then return end
    if type(context.span) ~= "number" or context.span > SERVICE_SPAN then return end
    if serviceIndex.state == "idle" then
        startServiceIndex(getNPC)
    end
    if serviceIndex.state ~= "ready" then return end
    local emitted = 0
    for mapID in pairs(allowed) do
        local list = serviceIndex.byMap[mapID]
        if list then
            for _, svc in ipairs(list) do
                emit(svc)
                emitted = emitted + 1
                if emitted >= 80 then return end
            end
        end
    end
end

addon.RegisterPinProvider("Questie", function(context, emit)
    if type(Questie) ~= "table" or type(Questie.API) ~= "table" or not Questie.API.isReady then return end
    local profile = type(Questie.db) == "table" and Questie.db.profile
    if type(profile) ~= "table" or not profile.enabled or profile.enableMapIcons == false then return end
    if profile.hideIconsOnContinents and context.uiMapID and C_Map and C_Map.GetMapInfo then
        local info = C_Map.GetMapInfo(context.uiMapID)
        local mapTypes = Enum and Enum.UIMapType
        if info and (not issecretvalue or not issecretvalue(info)) and mapTypes then
            local mapType = info.mapType
            if (not issecretvalue or not issecretvalue(mapType))
                and (mapType == mapTypes.Continent or mapType == mapTypes.World) then return end
        end
    end
    local hbd, paths = attachModules()
    local allowed = {}
    for _, mapID in ipairs(context.zoneMapIDs or {}) do allowed[mapID] = true end
    if context.regionMapID then allowed[context.regionMapID] = true end
    local db, npcCache
    local function getNPC(id)
        if not positiveID(id) then return end
        if not npcCache then
            db, npcCache = importModule("QuestieDB"), {}
        end
        local npc = npcCache[id]
        if npc == nil then
            if db and type(db.GetNPC) == "function" then
                local ok, record = pcall(db.GetNPC, db, id)
                if ok and type(record) == "table" and record.id == id then npc = record end
            end
            npcCache[id] = npc or false
        end
        return npc
    end
    local function read(frame) readFrame(frame, allowed, emit, getNPC) end

    if hbd and type(hbd.worldmapPinRegistry) == "table" and type(hbd.worldmapPins) == "table" then
        -- This owned set is authoritative after ProcessQueue, even when
        -- Blizzard's 2D canvas is hidden by our overlay. It omits both
        -- queued frames and the minimap twins of every quest note.
        local own = hbd.worldmapPinRegistry[Questie]
        if type(own) ~= "table" then return end
        readPatrols(paths, allowed, emit, own)
        for frame in pairs(own) do
            local point = hbd.worldmapPins[frame]
            if type(frame) == "table" and type(point) == "table" and point.uiMapID == frame.UiMapID
                and (HBD_PINS_WORLDMAP_SHOW_CURRENT == nil
                    or point.worldMapShowFlag ~= HBD_PINS_WORLDMAP_SHOW_CURRENT
                    or frame.UiMapID == context.uiMapID) then
                read(frame)
            end
        end
    else
        readPatrols(paths, allowed, emit)
        local map = importModule("QuestieMap")
        if map then readNamedFrames(map, read) end
    end
    emitTownsfolkServices(context, allowed, emit, getNPC)
end)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" or name == "Questie" then listenForUpdates() end
end)
listenForUpdates()
