local _, addon = ...

local MAX_MODELS = 6
local MAX_ANIMATED_MODELS = 2
local MIN_PIXELS_PER_YARD = 3
local LOAD_TIMEOUT = 3
local RETRY_AFTER = 45
local CANCEL_SETTLE = 0.15
local LOAD_POLL_INTERVAL = 0.1
local MODEL_FOV = math.rad(35)
local ORIGIN_CLEARANCE = 0.2
local QUEST_PINS = { start = true, ["end"] = true, quest = true }

local function finite(value)
    return (not issecretvalue or not issecretvalue(value))
        and type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function validNPC(id)
    return finite(id) and id > 0 and id % 1 == 0
end

local function verifiedDisplay(id)
    local displays = addon.npcDisplayFallbacks
    local displayID = displays and displays[id]
    if not validNPC(displayID) or not GetBuildInfo then
        return
    end
    local version, build, _, interface = GetBuildInfo()
    if version == "1.60.1" and tonumber(build) == 71139 and interface == 16001 then
        return displayID
    end
end

local function setPaused(slot, paused)
    if slot.paused ~= paused then
        slot.frame:SetPaused(paused)
        slot.paused = paused
    end
end

local function setVisible(slot, visible)
    local frame = slot.frame
    local shown = visible or slot.status == "loading"
    if slot.visible ~= visible then
        frame:SetAlpha(visible and 1 or 0)
        slot.visible = visible
    end
    if slot.shown ~= shown then
        frame:SetShown(shown)
        slot.shown = shown
    end
end

local function release(slot, now)
    local frame = slot.frame
    slot.reusableAt = slot.status == "loading" and now + CANCEL_SETTLE or nil
    slot.status, slot.request, slot.creature = nil, nil, nil
    slot.key, slot.deadline, slot.triedDisplay = nil, nil, nil
    slot.x, slot.y, slot.size = nil, nil, nil
    slot.yaw, slot.pitch, slot.distance = nil, nil, nil
    setVisible(slot, false)
    setPaused(slot, true)
    frame:ClearModel()
end

local function frameNPC(slot, camera, holder)
    local point, frame = slot.request, slot.frame
    -- A camera aimed at the model origin puts its ground contact at frame center.
    -- Size the transparent viewport independently of the magnification.
    local size = math.max(86, math.min(320, camera.scale * 16))
    local distance = size / (2 * math.tan(MODEL_FOV / 2) * camera.scale)
    local pitch = math.min(camera.pitch, math.pi / 2 - 0.005)
    if slot.x ~= point.x or slot.y ~= point.y then
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", holder, "BOTTOMLEFT", point.x, point.y)
        slot.x, slot.y = point.x, point.y
    end
    if slot.size ~= size then
        frame:SetSize(size, size)
        slot.size = size
    end
    if slot.yaw ~= camera.yaw or slot.pitch ~= pitch or slot.distance ~= distance then
        local horizontal = math.cos(pitch) * distance
        if not pcall(frame.SetCameraPosition, frame, horizontal * math.cos(camera.yaw),
            -horizontal * math.sin(camera.yaw), distance * math.sin(pitch)) then
            return false
        end
        slot.yaw, slot.pitch, slot.distance = camera.yaw, pitch, distance
    end
    setVisible(slot, true)
    return true
end

local function setupModel(frame)
    frame:MakeCurrentCameraCustom()
    if frame.UseModelCenterToTransform then
        frame:UseModelCenterToTransform(false)
    end
    if frame.SetPosition then
        frame:SetPosition(0, 0, 0)
    end
    frame:SetCameraTarget(0, 0, 0)
    if frame.SetAnimation then
        frame:SetAnimation(0)
    end
    frame:SetPaused(true)
end

local function fits(point, requests, spacing)
    for _, previous in ipairs(requests) do
        local dx, dy = point.x - previous.x, point.y - previous.y
        if dx * dx + dy * dy < spacing * spacing then
            return false
        end
    end
    return true
end

local function selectNPCs(viewer, placed, scale)
    local requests, byKey = {}, {}
    local spacing = math.max(20, math.min(48, 1.5 * scale))
    -- Quest-giver and objective references get first choice when their
    -- badge and a general sighting refer to the same small area.
    for pass = 1, 2 do
        for _, candidate in ipairs(placed) do
            local pin = candidate.pin
            local eligible = pass == 1 and QUEST_PINS[pin.kind] and pin.modelNPC == true
                or pass == 2 and pin.kind == "npc"
            if eligible and validNPC(pin.npcID) and finite(pin.x) and finite(pin.y)
                and finite(candidate.x) and finite(candidate.y) and fits(candidate, requests, spacing)
                and (not viewer.ProjectNPCPoint or viewer:ProjectNPCPoint(pin.x, pin.y, ORIGIN_CLEARANCE)) then
                local key = ("%d:%.5f:%.5f"):format(pin.npcID, pin.x, pin.y)
                if not byKey[key] then
                    local request = { key = key, id = pin.npcID, x = candidate.x, y = candidate.y }
                    requests[#requests + 1], byKey[key] = request, request
                    if #requests == MAX_MODELS then
                        return requests, byKey
                    end
                end
            end
        end
    end
    return requests, byKey
end

local function npcsEnabled()
    return not addon.IsPinLayerEnabled or addon.IsPinLayerEnabled("npcs")
end

function addon.CreateNPCModelLayer(viewer)
    local layer = { slots = {}, requests = {}, failed = {} }

    function layer:Clear()
        self.requests, self.byKey, self.camera = {}, {}, nil
        local now = GetTime()
        for _, slot in ipairs(self.slots) do
            if slot.status then
                release(slot, now)
            end
        end
        if self.holder then
            self.holder:SetScript("OnUpdate", nil)
        end
    end

    local function fail(slot, now)
        layer.failed[slot.creature] = now + RETRY_AFTER
        release(slot, now)
    end

    local function active(slot)
        return slot.request and layer.byKey[slot.key] == slot.request
            and viewer:IsVisible() and npcsEnabled()
    end

    local function useVerifiedDisplay(slot, now)
        if slot.triedDisplay or not active(slot) or type(slot.frame.SetDisplayInfo) ~= "function" then
            return false
        end
        local displayID = verifiedDisplay(slot.creature)
        if not displayID then
            return false
        end
        -- Change the native request only for this same creature. Ignore
        -- callbacks dispatched by ClearModel while clearing the old handle.
        slot.triedDisplay, slot.status = true, "switching"
        slot.frame:ClearModel()
        slot.status, slot.deadline = "loading", now + LOAD_TIMEOUT
        local ok, accepted = pcall(slot.frame.SetDisplayInfo, slot.frame, displayID)
        return ok and accepted ~= false
    end

    local function frameLoadedModel(slot, now)
        if not active(slot) then
            release(slot, now)
            return
        end
        -- Dressed appearances can finish loading in stages. The native
        -- widget can restore its portrait camera on a later model load.
        -- Force the map camera back onto the same actor even at rest.
        slot.status = "framing"
        slot.yaw, slot.pitch, slot.distance = nil, nil, nil
        if not pcall(setupModel, slot.frame) or not frameNPC(slot, layer.camera, layer.holder) then
            fail(slot, now)
        else
            slot.paused = true
            slot.status = "ready"
        end
    end

    local function resolve(slot, now, nativeLoad)
        if slot.status ~= "loading" and not (nativeLoad and slot.status == "ready") then
            return
        end
        local fileID = slot.frame:GetModelFileID()
        if finite(fileID) and fileID > 0 then
            -- The request stayed on the same widget until this result arrived.
            frameLoadedModel(slot, now)
        elseif slot.status == "loading" and now >= slot.deadline then
            if not active(slot) then
                release(slot, now)
            elseif not useVerifiedDisplay(slot, now) then
                fail(slot, now)
            end
        end
    end

    local function animateVisible()
        local visibleModels = {}
        for _, slot in ipairs(layer.slots) do
            if slot.status == "ready" and slot.visible then
                visibleModels[slot.key] = slot
            end
        end
        local count = 0
        for _, request in ipairs(layer.requests) do
            local slot = visibleModels[request.key]
            if slot then
                count = count + 1
                setPaused(slot, count > MAX_ANIMATED_MODELS)
            end
        end
    end

    local function acquire()
        local ok, frame = pcall(CreateFrame, "PlayerModel", nil, layer.holder)
        if not ok or not frame or type(frame.SetCreature) ~= "function"
            or type(frame.GetModelFileID) ~= "function" or type(frame.MakeCurrentCameraCustom) ~= "function"
            or type(frame.SetCameraPosition) ~= "function" or type(frame.SetCameraTarget) ~= "function"
            or type(frame.SetPaused) ~= "function" or type(frame.ClearModel) ~= "function" then
            if ok and frame then
                frame:Hide()
            end
            layer.unsupported = true
            return
        end
        frame:EnableMouse(false)
        frame:EnableMouseWheel(false)
        if frame.SetMouseMotionEnabled then frame:SetMouseMotionEnabled(false) end
        if frame.SetMouseClickEnabled then frame:SetMouseClickEnabled(false) end
        if frame.SetParticlesEnabled then frame:SetParticlesEnabled(false) end
        if frame.SetKeepModelOnHide then frame:SetKeepModelOnHide(true) end
        if frame.SetPortraitZoom then frame:SetPortraitZoom(0) end
        frame:SetPaused(true)
        local slot = { frame = frame, shown = false, paused = true }
        frame:Hide()
        layer.slots[#layer.slots + 1] = slot
        frame:SetScript("OnModelLoaded", function()
            resolve(slot, GetTime(), true)
            animateVisible()
        end)
        return slot
    end

    local function requestNPC(slot, request, now)
        slot.key, slot.request = request.key, request
        slot.status, slot.creature = "loading", request.id
        slot.deadline, slot.reusableAt = now + LOAD_TIMEOUT, nil
        setVisible(slot, false)
        local ok, accepted = pcall(slot.frame.SetCreature, slot.frame, request.id)
        if (not ok or accepted == false) and not useVerifiedDisplay(slot, now) then
            fail(slot, now)
        else
            resolve(slot, now)
        end
    end

    local function update()
        if not layer.camera or not viewer:IsVisible() or layer.unsupported or not npcsEnabled() then
            layer:Clear()
            return false
        end
        local now, bound, waiting = GetTime(), {}, false
        for _, slot in ipairs(layer.slots) do
            if slot.status then
                slot.request = layer.byKey[slot.key]
                if slot.status == "loading" then
                    if not slot.request then
                        -- Keep the native load attached to its original ID. A
                        -- late result can never fill a different NPC's slot.
                        setVisible(slot, false)
                    end
                    resolve(slot, now)
                elseif slot.request then
                    if not frameNPC(slot, layer.camera, layer.holder) then
                        fail(slot, now)
                    end
                else
                    release(slot, now)
                end
                if slot.status then
                    bound[slot.key] = true
                    waiting = waiting or slot.status == "loading"
                end
            end
        end
        for _, request in ipairs(layer.requests) do
            if not bound[request.key] and (layer.failed[request.id] or 0) <= now then
                local free
                for _, slot in ipairs(layer.slots) do
                    if not slot.status and (slot.reusableAt or 0) <= now then
                        free = slot
                        break
                    end
                end
                if not free and #layer.slots < MAX_MODELS then
                    free = acquire()
                end
                if not free then
                    waiting = not layer.unsupported
                    break
                end
                requestNPC(free, request, now)
                waiting = waiting or free.status == "loading"
            end
        end
        animateVisible()
        return waiting
    end

    local pollElapsed = 0
    local function onUpdate(holder, elapsed)
        pollElapsed = pollElapsed + elapsed
        if pollElapsed < LOAD_POLL_INTERVAL then
            return
        end
        pollElapsed = 0
        if not update() then
            holder:SetScript("OnUpdate", nil)
        end
    end

    function layer:Draw(placed)
        local yaw, pitch, scale
        if viewer.GetCameraOrientation then
            yaw, pitch, scale = viewer:GetCameraOrientation()
        end
        if self.unsupported or not npcsEnabled() or not viewer:IsVisible() or not finite(yaw) or not finite(pitch)
            or not finite(scale) or scale < MIN_PIXELS_PER_YARD then
            self:Clear()
            return
        end
        local requests, byKey = selectNPCs(viewer, placed, scale)
        if #requests == 0 then
            self:Clear()
            return
        end
        if not self.holder then
            local parent = viewer:GetAnnotationLayer()
            self.holder = CreateFrame("Frame", nil, parent)
            self.holder:SetAllPoints()
            -- The transparent actor should remain visible over the foot pin.
            -- It never takes the pin's mouse hit area.
            self.holder:SetFrameLevel(parent:GetFrameLevel() + 3)
            self.holder:EnableMouse(false)
        end
        self.requests, self.byKey = requests, byKey
        self.camera = { yaw = yaw, pitch = pitch, scale = scale }
        pollElapsed = 0
        self.holder:SetScript("OnUpdate", update() and onUpdate or nil)
    end

    if viewer.HookScript then
        viewer:HookScript("OnHide", function() layer:Clear() end)
    end
    return layer
end
