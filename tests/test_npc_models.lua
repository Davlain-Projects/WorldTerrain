local ns = {}
assert(loadfile("WorldTerrain/NPCModels.lua"))("WorldTerrain", ns)
local made, clock = {}, 0
local unsupported, noDisplayAPI
local build = 71139
local methods = {}
function methods:SetScript(script, callback) self.scripts[script] = callback end
function methods:SetAllPoints() end
function methods:SetFrameLevel() end
function methods:GetFrameLevel() return 8 end
function methods:SetSize(width, height) self.width, self.height = width, height end
function methods:ClearAllPoints() end
function methods:SetPoint(...) self.anchor = { ... } end
function methods:EnableMouse(on) self.mouse = on end
function methods:EnableMouseWheel(on) self.wheel = on end
function methods:SetMouseMotionEnabled() end
function methods:SetMouseClickEnabled() end
function methods:SetAlpha(alpha) self.alpha = alpha end
function methods:SetPaused(paused) self.paused = paused end
function methods:SetKeepModelOnHide() end
function methods:SetParticlesEnabled(on) self.particles = on end
function methods:SetPortraitZoom() end
function methods:UseModelCenterToTransform() end
function methods:SetPosition() end
function methods:SetCameraTarget(...) self.target = { ... } end
function methods:SetCameraPosition(...) self.camera = { ... } end
function methods:MakeCurrentCameraCustom() end
function methods:SetAnimation() end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:SetShown(shown) self.shown = shown end
function methods:ClearModel() self.file = 0; self.cancelled = true end
function methods:GetModelFileID() return self.file or 0 end
function methods:SetCreature(id)
    self.calls[#self.calls + 1] = id
    if id == 44 then return false end
    self.creature = id
end
function methods:SetDisplayInfo(id)
    self.displays[#self.displays + 1] = id
    if id == 3303 then return false end
    self.displayID = id
end
function methods:Arrive(file)
    self.file = file
    if self.scripts.OnModelLoaded then self.scripts.OnModelLoaded(self) end
end

function CreateFrame(kind)
    if kind == "PlayerModel" and unsupported then error("unsupported model widget") end
    local frame = setmetatable({kind = kind, scripts = {}, calls = {}, displays = {}}, {__index = methods})
    if noDisplayAPI then frame.SetDisplayInfo = false end
    made[#made + 1] = frame
    return frame
end
function GetTime() return clock end
function GetBuildInfo() return "1.60.1", tostring(build), "", 16001 end

local yaw, pitch, scale, visible = 0, math.pi / 6, 4, true
local hidden, occluded, ready
local hud = setmetatable({}, {__index=methods})
local viewer = {
    GetAnnotationLayer = function() return hud end,
    IsVisible = function() return visible end,
    HookScript = function(_, key, callback) if key == "OnHide" then hidden = callback end end,
    GetCameraOrientation = function() if ready then return yaw, pitch, scale end end,
    ProjectNPCPoint = function(_, x) if not (occluded and x == 0.3) then return 40, 50 end end,
}
local function candidate(id, x, y, gridX, gridY)
    return {pin={kind="npc", npcID=id, x=gridX or x/400, y=gridY or y/400}, x=x, y=y}
end
local function models()
    local result = {}
    for _, item in ipairs(made) do
        if item.kind == "PlayerModel" then result[#result+1] = item end
    end
    return result
end
local function tick(delta)
    clock = clock + delta
    for _, item in ipairs(made) do
        if item.kind == "Frame" and item.scripts.OnUpdate then item.scripts.OnUpdate(item, delta) end
    end
end

local layer = ns.CreateNPCModelLayer(viewer)
layer:Draw({ candidate(1, 40, 50) })
assert(#made == 0, "do not create a model before camera and terrain are ready")
ready = true
layer:Draw({ candidate(44, 80, 50), candidate(123, 40, 50), candidate(9, 46, 50) })
local frames = models()
assert(#frames <= 2)
local first
for _, frame in ipairs(frames) do if frame.creature == 123 then first = frame end end
assert(first and first.alpha == 0, "wait for exact native model")
assert(first.mouse == false and first.wheel == false and first.particles == false)
assert(first.calls[1] == 123, "SetCreature must receive the NPC entry ID")
first:Arrive(56789)
assert(first.shown and first.alpha > 0 and not first.paused)
assert(first.anchor[1] == "CENTER" and first.anchor[4] == 40 and first.anchor[5] == 50)
assert(first.target[1] == 0 and first.target[2] == 0 and first.target[3] == 0)
local width, cameraX, cameraZ = first.width, first.camera[1], first.camera[3]

-- The native widget can rebuild its camera as dressed appearance assets
-- finish loading after its base model. A second load at the same camera
-- must restore the map framing without another creature request.
first.camera = { 0.5, 0, 1.5 }
first.target = { 0, 0, 1 }
first:Arrive(56789)
assert(first.camera[1] == cameraX and first.camera[3] == cameraZ and first.target[3] == 0)
assert(first.shown and first.alpha == 1 and not first.paused and #first.calls == 1)

yaw, pitch, scale = math.pi / 2, math.pi / 3, 8
layer:Draw({ candidate(123, 51, 52, 40/400, 50/400) })
assert(#models() <= 2 and #first.calls == 1)
assert(first.width > width and first.camera[1] ~= cameraX and first.camera[3] ~= cameraZ)
assert(first.anchor[4] == 51 and first.anchor[5] == 52)

layer:Clear()
assert(not first.shown and first.file == 0 and first.paused)
layer:Draw({ candidate(23, 50, 50) })
local pending
for _, frame in ipairs(models()) do if frame.creature == 23 then pending = frame end end
assert(pending and pending.alpha == 0)
layer:Draw({ candidate(24, 52, 50) })
pending:Arrive(56790)
assert(pending.alpha == 0 and pending.creature == 23, "late arrival of a removed NPC cannot become the new NPC")
tick(0.25)
local current
for _, frame in ipairs(models()) do if frame.creature == 24 then current = frame end end
assert(current and current.alpha == 0)
current:Arrive(67890)
assert(current.alpha > 0)
layer:Draw({ candidate(24, 52, 50, 0.3) })
occluded = true
layer:Draw({ candidate(24, 52, 50, 0.3) })
assert(current.alpha == 0, "terrain or scenery can obscure the actor; the native marker remains")

occluded = false
layer:Draw({ candidate(25, 65, 50) })
tick(4)
for _, frame in ipairs(models()) do assert(frame.alpha == 0, "a model that never loads stays invisible") end
local function totalRequests(id)
    local count = 0
    for _, frame in ipairs(models()) do
        for _, request in ipairs(frame.calls) do
            if request == id then count = count + 1 end
        end
    end
    return count
end
layer:Draw({ candidate(25, 65, 50), candidate(44, 120, 50) })
assert(totalRequests(25) == 1 and totalRequests(44) == 1, "failed models don't retry on every camera redraw")
scale = 1
layer:Draw({ candidate(25, 65, 50) })
for _, frame in ipairs(models()) do assert(not frame.shown and frame.paused) end

scale = 5
local npcsOn = true
ns.IsPinLayerEnabled = function(key) return key ~= "npcs" or npcsOn end
local starter = candidate(650, 180, 100)
starter.pin.kind, starter.pin.questID, starter.pin.modelNPC = "start", 9999, true
local ender = candidate(651, 220, 100)
ender.pin.kind, ender.pin.questID, ender.pin.modelNPC = "end", 9998, true
local objective = candidate(652, 260, 100)
objective.pin.kind, objective.pin.questID, objective.pin.modelNPC = "quest", 9997, true
local unknown = candidate(nil, 300, 100)
unknown.pin.kind, unknown.pin.questID, unknown.pin.modelNPC = "start", 9996, true
local hint = candidate(653, 340, 100)
hint.pin.kind, hint.pin.questID = "quest", 9995
local requests = { candidate(650, 180, 100), candidate(660, 184, 100), starter, ender, objective, unknown, hint }
npcsOn = false
layer:Draw(requests)
assert(totalRequests(650) == 0, "retaining quest pins doesn't bypass the master NPC filter")
npcsOn = true
layer:Draw(requests)
assert(totalRequests(650) == 1, "a co-located quest marker and sighting instantiate one model")
assert(totalRequests(651) == 1 and totalRequests(652) == 1, "confirmed end and objective NPCs appear")
assert(totalRequests(660) == 0, "the quest NPC gets precedence in a crowded area")
assert(totalRequests(9996) == 0, "a quest ID must never serve as a creature ID")
assert(totalRequests(653) == 0, "an unverified quest hint must not place a creature")
layer:Clear()
tick(0.25)

local many = {}
for i = 1, 12 do many[i] = candidate(i * 11, i * 25, 80) end
layer:Draw(many)
assert(#models() <= 6)
visible = false
hidden()
for _, frame in ipairs(models()) do assert(not frame.shown and frame.paused) end
for _, frame in ipairs(made) do
    assert(frame.scripts.OnUpdate == nil, "hidden models don't keep a poll loop")
end

visible, unsupported = true, true
local unsupportedLayer = ns.CreateNPCModelLayer(viewer)
local before = #models()
unsupportedLayer:Draw({ candidate(123, 80, 50) })
unsupportedLayer:Draw({ candidate(99, 40, 50) })
assert(#models() == before)

unsupported = false
ns.npcDisplayFallbacks = { [3001] = 3301, [3002] = 3302, [3003] = 3303, [3004] = 3304,
    [3005] = 3305, [3006] = 3306, [44] = 3344 }
local fallback = ns.CreateNPCModelLayer(viewer)
local function model(id)
    for _, frame in ipairs(models()) do
        if frame.creature == id then return frame end
    end
end
local function displayAttempts(id)
    local count = 0
    for _, frame in ipairs(models()) do
        for _, attempted in ipairs(frame.displays) do
            if attempted == id then count = count + 1 end
        end
    end
    return count
end
fallback:Draw({ candidate(3001, 100, 100) })
local verified = assert(model(3001))
assert(verified.displayID == nil, "native SetCreature runs first")
tick(3.1)
assert(verified.displayID == 3301 and verified.alpha == 0, "load only the exact verified display ID")
verified:Arrive(801)
assert(verified.alpha > 0)

local other, third = candidate(3002, 140, 100), candidate(3003, 180, 100)
fallback:Draw({ candidate(3001, 100, 100), other, third })
model(3003):Arrive(803)
model(3002):Arrive(802)
assert(not verified.paused and not model(3002).paused and model(3003).paused, "idle budget follows current request order")
tick(0.15)
assert(fallback.holder.scripts.OnUpdate == nil, "native idle animation needs no addon polling")
fallback:Clear()
assert(verified.paused and model(3002).paused and model(3003).paused)

build = 71140
fallback:Draw({ candidate(3004, 100, 100) })
tick(3.1)
assert(displayAttempts(3304) == 0, "another client build cannot use the verified display")
fallback:Clear()
build = 71139
fallback:Draw({ candidate(3005, 100, 100) })
local formerRegion = assert(model(3005))
fallback:Clear()
fallback:Draw({ candidate(3006, 100, 100) })
formerRegion:Arrive(805)
assert(formerRegion.alpha == 0 and displayAttempts(3305) == 0, "a cleared region cannot request or show a stale NPC")
tick(3.1)
local nextRegion = assert(model(3006))
assert(nextRegion ~= formerRegion and nextRegion.displayID == 3306 and nextRegion.alpha == 0)
tick(3.1)
assert(displayAttempts(3306) == 1, "a fallback is attempted only once per load")

local rejected = ns.CreateNPCModelLayer(viewer)
rejected:Draw({ candidate(3003, 180, 100) })
tick(3.1)
assert(displayAttempts(3303) == 1 and rejected.slots[1].frame.alpha == 0)
rejected:Clear()
rejected:Draw({ candidate(44, 180, 100) })
assert(displayAttempts(3344) == 1, "an immediate native rejection can use the verified display")
rejected:Clear()

noDisplayAPI = true
local noDisplayLayer = ns.CreateNPCModelLayer(viewer)
noDisplayLayer:Draw({ candidate(3002, 100, 100) })
tick(3.1)
assert(displayAttempts(3302) == 0 and noDisplayLayer.slots[1].frame.alpha == 0)
assert(not noDisplayLayer.slots[1].frame.shown, "an unavailable display API leaves only the pin")
print("Native NPC model pool, verified fallback, idle budget, async binding, camera and occlusion checks passed")
