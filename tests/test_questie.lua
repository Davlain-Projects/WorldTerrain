local sources, changed = {}, 0
local ns = {
    RegisterPinProvider = function(name, callback) sources[name] = callback end,
    InvalidatePins = function() changed = changed + 1 end,
}
local listeners = {}
function CreateFrame()
    return {RegisterEvent = function() end, SetScript = function(_, key, cb) listeners[key] = cb end}
end
assert(loadfile("WorldTerrain/Questie.lua"))("WorldTerrain", ns)
local function pins()
    local out = {}
    sources.Questie({regionMapID=1414,zoneMapIDs={1411},uiMapID=1411}, function(pin) out[#out+1]=pin end)
    return out
end
assert(#pins()==0)
Questie={db={profile={enabled=true}},API={isReady=true},usedIcons={[7]="questTexture"}}
local map={questIdFrames={[93]={a="QuestieFrame1",b="QuestieFrame2",c="QuestieFrame3",d="QuestieFrame4"}}}
QuestieLoader={ImportModule=function(_,key) assert(key=="QuestieMap");return map end}
QuestieFrame1={UiMapID=1411,x=32,y=65,miniMapIcon=false,data={Id=93,Type="available",Icon=7,Name="Example NPC",QuestData={name="Example quest"}}}
QuestieFrame2={UiMapID=1411,x=32,y=65,miniMapIcon=true,data=QuestieFrame1.data}
QuestieFrame3={UiMapID=1429,x=32,y=65,miniMapIcon=false,data=QuestieFrame1.data}
QuestieFrame4={UiMapID=1411,x=32,y=65,miniMapIcon=false,hidden=true,data=QuestieFrame1.data}
local p=pins()
assert(#p==1 and p[1].questID==93 and p[1].kind=="start" and p[1].x==0.32 and p[1].texture=="questTexture")
QuestieFrame1.data.Type="complete"
assert(pins()[1].kind=="end")
local patrol={uiMapId=1411,route="m_42:14:1",data={Name="Moving guard"},
    points={{x=44,y=15},{x=45,y=16},{x=46,y=15}}}
patrol.owner = { data = patrol.data }
local paths={paths={[patrol]=true},WorldMapAlpha=function() return 1 end}
QuestieLoader.ImportModule=function(_,name) return name=="QuestieWaypoints" and paths or map end
local route=pins()
assert(#route==4 and route[1].npcID==42 and route[2].x==0.45 and route[3].kind=="npc")
paths.WorldMapAlpha=function() return nil end
assert(#pins()==1)
Questie.db.profile.enabled=false
assert(#pins()==0)

-- Questie 12.16 queues and reuses world pins. A recycled QuestieFrame can
-- still be named by a stale quest row until that coroutine removes the row.
local handlers, timers = {}, {}
function hooksecurefunc(object, method, callback)
    assert(type(object[method]) == "function")
    handlers[method] = callback
end
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
local publicQuest, ordinaryFrame = Questie, QuestieFrame1
publicQuest.db.profile.enabled = true
publicQuest.db.profile.enableMapIcons = true
ordinaryFrame._loaded = true
ordinaryFrame.data.Type = "monster"
ordinaryFrame.data.ObjectiveTargetId = 42
ordinaryFrame.AreaID = 14
ordinaryFrame.data.ObjectiveData = {
    spawnList = { [42] = { Id = 42, TooltipKey = "m_42", Spawns = { [14] = {{32,65}} } } },
}
local otherRef = {}
local stale = { UiMapID = 1411, x = 21, y = 50, data = {Id = 321, Name = "Other addon"}, _loaded = true }
local realOwnerPins = { [ordinaryFrame] = true }
local dragonPins = {
    worldmapPinRegistry = { [publicQuest] = realOwnerPins, [otherRef] = { [stale] = true } },
    worldmapPins = { [ordinaryFrame] = {uiMapID = 1411}, [stale] = {uiMapID = 1411} },
    AddWorldMapIconMap = function() end, RemoveWorldMapIcon = function() end,
}
QuestieLoader.ImportModule = function(_, key)
    if key == "QuestieMap" then return map end
    if key == "HBDPins" then return dragonPins end
end
local port = pins()
assert(#port == 1 and port[1].npcID == 42 and port[1].modelNPC, "verified quest NPC lost its identity")
ordinaryFrame.x = 33
assert(pins()[1].npcID == nil, "dungeon proxy must keep marker without inventing a body")
ordinaryFrame.x = 32
ordinaryFrame._needsUnload = true
assert(#pins() == 0, "queued obsolete markers must disappear immediately")
ordinaryFrame._needsUnload = nil
publicQuest.db.profile.enableMapIcons = false
assert(#pins() == 0, "3D must follow Questie world map visibility")
publicQuest.db.profile.enableMapIcons = true
realOwnerPins[ordinaryFrame] = nil
assert(#pins() == 0, "an unloaded frame cannot be revived from the quest id table")
realOwnerPins[ordinaryFrame] = true

handlers.AddWorldMapIconMap(dragonPins, otherRef, stale)
assert(#timers == 0, "do not subscribe to unrelated addons' map activity")
local beforeQueue = changed
handlers.AddWorldMapIconMap(dragonPins, publicQuest, ordinaryFrame)
handlers.AddWorldMapIconMap(dragonPins, publicQuest, ordinaryFrame)
handlers.RemoveWorldMapIcon(dragonPins, publicQuest, ordinaryFrame)
assert(#timers == 1 and changed == beforeQueue, "only one invalidation for a Questie update burst")
timers[1]()
assert(changed == beforeQueue + 1, "the actual draw queue and removal must invalidate 3D pins")

local wrong = { UiMapID = 1429, x = 32, y = 65, data = ordinaryFrame.data }
dragonPins.worldmapPins[ordinaryFrame].uiMapID = wrong.UiMapID
assert(#pins() == 0, "a reused frame whose map differs from the registry is stale")
dragonPins.worldmapPins[ordinaryFrame].uiMapID = 1411
ordinaryFrame.texture = { GetAtlas = function() return "QuestNormal" end }
assert(pins()[1].atlas == "QuestNormal", "preserve the native atlas when provided")

local quest = ordinaryFrame.data.QuestData
local npc = {id = 42, name = ordinaryFrame.data.Name, spawns = { [14] = {{32,65}} }}
local lookup = {GetNPC = function(_, id) if id == npc.id then return npc end end}
QuestieLoader.ImportModule = function(_, key)
    if key == "HBDPins" then return dragonPins end
    if key == "QuestieDB" then return lookup end
end
quest.Finisher = {NPC = {42}}
ordinaryFrame.data.Type = "available"
assert(pins()[1].npcID == nil, "a finisher must not be inferred as a quest giver")
quest.Starts = {NPC = {42}}
assert(pins()[1].npcID == 42, "use the quest's verified outdoor starter")
ordinaryFrame.data.StarterInDungeon = true
assert(pins()[1].npcID == nil, "Questie placed a proxy at a dungeon entrance")
ordinaryFrame.data.StarterInDungeon = nil
ordinaryFrame.data.Type = "complete"
assert(pins()[1].npcID == 42, "use the quest's verified outdoor finisher")
-- Verify Questie Townsfolk city services are indexed ONCE per session (zero per-pan DB stall)
local queryCount = 0
local townsfolkMock = {
    townsfolk = {
        Auctioneer = { 8719 },
        Banker = { 3318 },
    },
}
local zoneDBMock = {
    GetUiMapIdByAreaId = function(_, areaID)
        if areaID == 1637 then return 1411 end
    end,
}
lookup.QueryNPCSingle = function(id, field)
    queryCount = queryCount + 1
    if id == 8719 then
        if field == "spawns" then return { [1637] = { { 55, 63 } } } end
        if field == "name" then return "Auctioneer Wabang" end
        if field == "subName" then return "Auctioneer" end
        if field == "friendlyToFaction" then return "H" end
    elseif id == 3318 then
        if field == "spawns" then return { [1637] = { { 49, 69 } } } end
        if field == "name" then return "Koma" end
        if field == "subName" then return "Banker" end
        if field == "friendlyToFaction" then return "H" end
    end
end
lookup.IsFriendlyToPlayer = function(f) return f == "H" end
QuestieLoader.ImportModule = function(_, key)
    if key == "HBDPins" then return dragonPins end
    if key == "QuestieDB" then return lookup end
    if key == "Townsfolk" then return townsfolkMock end
    if key == "ZoneDB" then return zoneDBMock end
end
ns.IsPinLayerEnabled = function(key) return key == "services" or key == "quests" end
local function closePins()
    local list = {}
    sources.Questie({ zoneMapIDs = { 1411 }, uiMapID = 1411, span = 3.5 }, function(pin) list[#list + 1] = pin end)
    return list
end
local firstBatch = closePins()
local sawAuctioneer = false
for _, p in ipairs(firstBatch) do
    if p.kind == "service" and p.npcID == 8719 then sawAuctioneer = true end
end
assert(sawAuctioneer, "Questie Townsfolk services must emit city Auctioneer pins at city zoom")
local countAfterFirst = queryCount
assert(countAfterFirst > 0, "initial Townsfolk index should query QuestieDB")
local secondBatch = closePins()
assert(queryCount == countAfterFirst, "subsequent pans must use cached Townsfolk index with zero DB queries")
assert(#secondBatch == #firstBatch, "cached Townsfolk index must return identical service pins on pan")

-- TDD: Extended city services (Mailbox, Profession Trainer, Weapon Master), missing-table safety,
-- serviceType metadata, and ES/EN localized role descriptions.
do
    local prevLocale, prevFaction, prevClass = GetLocale, UnitFactionGroup, UnitClass
    local prevLoader, prevQuestie = QuestieLoader, Questie

    local function runServiceSuite(localeTag, townsfolkData, withObjectAPI, mailboxSpawns)
        GetLocale = function() return localeTag end
        UnitFactionGroup = function() return "Alliance" end
        UnitClass = function() return "Mage", "MAGE" end
        local svcSources = {}
        local svcNs = {
            RegisterPinProvider = function(name, cb) svcSources[name] = cb end,
            InvalidatePins = function() end,
            IsPinLayerEnabled = function(key) return key == "services" or key == "quests" end,
        }
        assert(loadfile("WorldTerrain/Questie.lua"))("WorldTerrain", svcNs)
        Questie = { db = { profile = { enabled = true, enableMapIcons = true } }, API = { isReady = true } }
        local dbMock = {
            IsFriendlyToPlayer = function(f) return f == "A" or f == "AH" end,
            QueryNPCSingle = function(id, field)
                local npcs = {
                    [8719] = { spawns = { [1519] = { { 55, 63 } } }, name = "Auctioneer Jaxon", subName = "Auctioneer", friendlyToFaction = "A" },
                    [3318] = { spawns = { [1519] = { { 62, 71 } } }, name = "Olivia Burnside", subName = "Banker", friendlyToFaction = "A" },
                    [6740] = { spawns = { [1519] = { { 52, 65 } } }, name = "Innkeeper Allison", subName = "Innkeeper", friendlyToFaction = "A" },
                    [11867] = { spawns = { [1519] = { { 57, 57 } } }, name = "Woo Ping", subName = "Weapon Master", friendlyToFaction = "A" },
                    [5511] = { spawns = { [1519] = { { 43, 64 } } }, name = "Therum Deepforge", subName = "Blacksmithing Trainer", friendlyToFaction = "A" },
                    [5497] = { spawns = { [1519] = { { 49, 87 } } }, name = "Jennea Cannon", subName = "Mage Trainer", friendlyToFaction = "A" },
                    [99001] = { spawns = { [1519] = { { 60, 68 } } }, name = "Mailbox", subName = "", friendlyToFaction = "AH" },
                }
                return npcs[id] and npcs[id][field] or nil
            end,
            QueryObjectSingle = withObjectAPI and function(id, field)
                if id == 173221 then
                    if field == "spawns" then return mailboxSpawns or { [1519] = { { 61, 70 } } } end
                    if field == "name" then return "Mailbox" end
                end
            end or nil,
        }
        local zoneMock = {
            GetUiMapIdByAreaId = function(_, areaID)
                if areaID == 1519 then return 1453 end
            end,
        }
        local emptyHbd = { worldmapPinRegistry = { [Questie] = {} }, worldmapPins = {} }
        QuestieLoader = {
            ImportModule = function(_, key)
                if key == "HBDPins" then return emptyHbd end
                if key == "QuestieDB" then return dbMock end
                if key == "Townsfolk" then return townsfolkData end
                if key == "ZoneDB" then return zoneMock end
            end,
        }
        local out = {}
        svcSources.Questie({ zoneMapIDs = { 1453 }, uiMapID = 1453, span = 2.0 }, function(pin)
            out[#out + 1] = pin
        end)
        return out
    end

    -- Spanish locale with full Townsfolk (factionSpecificTownsfolk Mailbox object, Weapon Master, professionTrainers)
    local esPins = runServiceSuite("esES", {
        townsfolk = {
            Auctioneer = { 8719 },
            Banker = { 3318 },
            Innkeeper = { 6740 },
            ["Weapon Master"] = { 11867 },
        },
        factionSpecificTownsfolk = {
            Alliance = { Mailbox = { 173221 } },
        },
        professionTrainers = {
            [164] = { 5511 },
        },
        classSpecificTownsfolk = {
            MAGE = { ["Class Trainer"] = { 5497 } },
        },
    }, true)

    local byType = {}
    for _, pin in ipairs(esPins) do
        if pin.kind == "service" and pin.serviceType then
            byType[pin.serviceType] = pin
        end
    end
    assert(byType.Auctioneer and byType.Auctioneer.description:lower():find("subast", 1, true),
        "Auctioneer service must carry serviceType and localized Spanish description")
    assert(byType.Banker and byType.Banker.description:lower():find("banco", 1, true),
        "Banker service must carry serviceType and localized Spanish description")
    assert(byType.Innkeeper and byType.Innkeeper.description:lower():find("posad", 1, true),
        "Innkeeper service must carry serviceType and localized Spanish description")
    assert(byType.Mailbox and byType.Mailbox.modelNPC == false and byType.Mailbox.description:lower():find("buz", 1, true),
        "Mailbox object from factionSpecificTownsfolk must emit non-NPC service pin with Spanish description")
    assert(byType["Weapon Master"] and byType["Weapon Master"].description:lower():find("armas", 1, true),
        "Weapon Master must emit service pin with Spanish description")
    assert(byType["Profession Trainer"] and byType["Profession Trainer"].description:lower():find("profesi", 1, true),
        "Profession Trainer from professionTrainers must emit service pin with Spanish description")
    assert(byType["Class Trainer"] and byType["Class Trainer"].description:lower():find("clase", 1, true),
        "Class Trainer must carry serviceType and Spanish description")

    -- English locale with direct townsfolk.townsfolk Mailbox/Profession Trainer and missing optional tables
    local enPins = runServiceSuite("enUS", {
        townsfolk = {
            Mailbox = { 99001 },
            ["Profession Trainer"] = { 5511 },
        },
    }, false)
    local enByType = {}
    for _, pin in ipairs(enPins) do
        if pin.kind == "service" and pin.serviceType then
            enByType[pin.serviceType] = pin
        end
    end
    assert(enByType.Mailbox and enByType.Mailbox.description:lower():find("mail", 1, true),
        "Direct townsfolk.townsfolk Mailbox fallback must emit English service pin")
    assert(enByType["Profession Trainer"] and enByType["Profession Trainer"].description:lower():find("profession", 1, true),
        "Direct townsfolk.townsfolk Profession Trainer must emit English service pin")

    -- One mailbox object ID owns many spawns in the same area: every coordinate
    -- is indexed, same-cell duplicates collapse, and the per-map cap (8) holds.
    local manySpawns = { [1519] = {
        { 61, 70 }, { 61.5, 70.5 }, -- same 2% cell: one pin
        { 30, 40 }, { 34, 44 }, { 38, 48 }, { 42, 52 },
        { 46, 56 }, { 50, 60 }, { 54, 64 }, { 58, 68 }, { 70, 20 }, -- past the cap
    } }
    local multiPins = runServiceSuite("enUS", {
        factionSpecificTownsfolk = { Alliance = { Mailbox = { 173221 } } },
    }, true, manySpawns)
    local mailboxes, seen = 0, {}
    for _, pin in ipairs(multiPins) do
        if pin.serviceType == "Mailbox" then
            mailboxes = mailboxes + 1
            local key = math.floor(pin.x * 50) .. ":" .. math.floor(pin.y * 50)
            assert(not seen[key], "mailbox spawns in the same cell must be deduplicated")
            seen[key] = true
        end
    end
    assert(mailboxes == 8, "every mailbox spawn must be indexed up to the per-map cap, got " .. mailboxes)
    local twoSpawns = runServiceSuite("enUS", {
        factionSpecificTownsfolk = { Alliance = { Mailbox = { 173221 } } },
    }, true, { [1519] = { { 61, 70 }, { 30, 40 } } })
    local twoCount = 0
    for _, pin in ipairs(twoSpawns) do
        if pin.serviceType == "Mailbox" then twoCount = twoCount + 1 end
    end
    assert(twoCount == 2, "a second mailbox spawn in the same area must get its own pin, got " .. twoCount)

    -- Graceful handling when Townsfolk subtables are nil or empty
    local emptyPins = runServiceSuite("enUS", { townsfolk = {} }, false)
    assert(#emptyPins == 0, "empty townsfolk tables must not error")

    GetLocale, UnitFactionGroup, UnitClass = prevLocale, prevFaction, prevClass
    QuestieLoader, Questie = prevLoader, prevQuestie
end

Questie.API = "unrecognized API"
assert(#pins() == 0, "a changed Questie API must degrade harmlessly")
print("Questie adapter: absent, version changes, native art, visibility, deferred lifecycle, stale frames, cached townsfolk and confirmed NPCs passed")
