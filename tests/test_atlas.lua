local callback, frame, invalidations
invalidations = 0
function GetLocale() return "esMX" end
function CreateFrame()
    frame = { SetScript = function(self, _, handler) self.handler = handler end, RegisterEvent = function() end }
    return frame
end
local secret = {}
function issecretvalue(value) return value == secret end
local combat = false
function InCombatLockdown() return combat end

local ready = false
C_QuestLog = {
    GetNumQuestLogEntries = function() return 1 end,
    GetInfo = function() return { questID = 15, title = "Misión de prueba" } end,
    ReadyForTurnIn = function() return ready end,
    IsQuestFlaggedCompleted = function(questID) return questID == 17 end,
    GetTitleForQuestID = function(questID) return questID == 16 and "Inicio antiguo" or nil end,
    GetQuestObjectives = function()
        return {
            { text = "Objetivo ya completado", finished = true },
            { text = "Objetivo vigente", finished = false },
        }
    end,
}
local ns = {
    RegisterPinProvider = function(name, provider)
        assert(name == "Atlas")
        callback = provider
    end,
    InvalidatePins = function() invalidations = invalidations + 1 end,
    terrain = { Azeroth = { continentID = 0 }, Kalimdor = { continentID = 1 } },
    atlas = {
        npcs = { Azeroth = {
            { 1, 0.520, 0.55, 1429, 71139, true, "NPC del atlas" },
            { 2, 0.750, 0.55, 1429, 71139, false, "Fuera de la vista" },
        } },
        quests = {
            [15] = {
                { "Azeroth", 0.525, 0.55, 1429, 71139, "quest", 0, 1 },
                { "Azeroth", 0.526, 0.55, 1429, 71139, "quest", 0, 2 },
                { "Azeroth", 0.529, 0.55, 1429, 71139, "start", 1, 0 },
                { "Azeroth", 0.532, 0.55, 1429, 71139, "end", 1, 0 },
                { "Kalimdor", 0.533, 0.55, 1411, 71139, "end", 2, 0 },
            },
            [16] = {
                { "Azeroth", 0.529, 0.55, 1429, 71139, "quest", 0, 0 },
                { "Azeroth", 0.531, 0.55, 1429, 71139, "start", 3, 0 },
            },
            [17] = { { "Azeroth", 0.533, 0.55, 1429, 71139, "start", 3, 0 } },
        },
    },
}
assert(loadfile("WorldTerrain/Atlas.lua"))("WorldTerrain", ns)
local context = {
    regionKey = "Azeroth",
    uiMapID = 1429,
    span = 4,
    gridBounds = { left = 0.5, top = 0.5, right = 0.55, bottom = 0.6 },
}
local function pins()
    local output = {}
    callback(context, function(pin)
        output[#output + 1] = pin
    end)
    return output
end
local result = pins()
assert(#result == 3, "expected one active objective, one historical start and one nearby NPC")
assert(result[1].kind == "quest" and result[1].label == "Misión de prueba")
assert(result[1].description:find("Objetivo vigente", 1, true) and result[1].grid)
assert(result[2].kind == "start" and result[2].label == "Inicio antiguo")
assert(result[2].description:find("sin confirmar", 1, true), "historical starts have uncertain eligibility")
assert(result[3].npcID == 1 and result[3].source:find("71139", 1, true))
ready = true
result = pins()
assert(result[1].kind == "end" and result[1].npcID == 1)
context.span = 50
assert(#pins() == 1, "should reserve continent overview for quests")

local guid = "Creature-0-0-0-0-9-1234"
function UnitGUID(unit) return unit == "npc" and guid end
function UnitName() return "PNJ observado" end
C_Map = {
    GetBestMapForUnit = function() return 1429 end,
    GetPlayerMapPosition = function() return {} end,
    GetWorldPosFromMapPos = function()
        return 0, { GetXY = function() return -1710, -345 end }
    end,
}
C_GossipInfo = {
    GetAvailableQuests = function() return { { questID = 16, title = "Oferta observada" } } end,
    GetActiveQuests = function() return { { questID = 15, isComplete = true } } end,
}
frame:handler("GOSSIP_SHOW")
frame:handler("GOSSIP_SHOW")
assert(#WorldTerrainAtlasObservations.npcs == 1 and #WorldTerrainAtlasObservations.quests == 2,
    "duplicate visits should replace a nearby observation")
assert(invalidations == 2, "interaction must refresh pins")
assert(WorldTerrainAtlasObservations.npcs[1].guid == nil, "persist only the NPC ID")
result = pins()
assert(#result == 2 and result[1].source == "Tu observación" and result[1].npcID == 9)
context.span = 4
result = pins()
local foundLocalStart
for _, pin in ipairs(result) do
    if pin.kind == "start" and pin.questID == 16 then
        assert(not foundLocalStart, "local offer should replace the historical offer")
        assert(pin.label == "Oferta observada" and pin.source == "Tu observación")
        foundLocalStart = true
    end
end
assert(foundLocalStart, "local offers should be visible before acceptance")
guid = secret
frame:handler("GOSSIP_SHOW")
guid = "Player-123-456"
frame:handler("GOSSIP_SHOW")
guid = "Creature-0-0-0-0-111-1234"
combat = true
frame:handler("GOSSIP_SHOW")
assert(invalidations == 2 and #WorldTerrainAtlasObservations.npcs == 1,
    "players, secret GUIDs and combat interactions should be ignored")
print("Atlas provider checks passed")
