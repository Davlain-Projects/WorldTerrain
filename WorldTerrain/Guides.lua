local _, addon = ...

local hookedLibraries = setmetatable({}, { __mode = "k" })
local hookedRestedXP = setmetatable({}, { __mode = "k" })

local function library(name)
    local stub = LibStub
    if type(stub) == "table" and type(stub.GetLibrary) == "function" then
        return stub:GetLibrary(name, true)
    end
end

local function ownerName(owner)
    if TomTom and owner == TomTom then
        return "TomTom"
    end
    if RXPGuides and type(owner) == "table" and owner.RXPGuides == RXPGuides then
        return "RestedXP"
    end
end

local function refreshOwner(_, owner)
    if ownerName(owner) then
        addon.InvalidatePins()
    end
end

local function listenToPins(pins)
    if not hooksecurefunc or hookedLibraries[pins] then
        return
    end
    hookedLibraries[pins] = true
    for _, method in ipairs({ "AddWorldMapIconMap", "RemoveWorldMapIcon", "RemoveAllWorldMapIcons" }) do
        if type(pins[method]) == "function" then
            hooksecurefunc(pins, method, refreshOwner)
        end
    end
end

local function restedXPEnabled(owner)
    -- RestedXP exposes guide registration, and separately registers its
    -- active world-map pins under this owner in HereBeDragons-Pins.
    if hooksecurefunc and not hookedRestedXP[owner] and type(owner.UpdateMap) == "function" then
        hookedRestedXP[owner] = true
        hooksecurefunc(owner, "UpdateMap", function(reset)
            if reset then
                addon.InvalidatePins()
            end
        end)
    end
    local profile = owner.settings and owner.settings.profile
    return not (profile and (profile.disableMapPins or profile.numMapPins == 0))
end

local function text(value)
    return (not issecretvalue or not issecretvalue(value)) and type(value) == "string" and value ~= "" and value or nil
end

local function tomTomRecord(icon)
    local uid = icon.uid
    if type(uid) ~= "table" then
        return
    end
    return {
        mapID = uid[1], x = uid[2], y = uid[3], kind = "route", source = "TomTom",
        label = text(uid.title) or "TomTom", description = text(uid.from), texture = uid.worldmap_icon,
    }
end

local function restedXPRecord(icon, position, zones)
    local active = icon.activeObject
    local element = active and active.elements and active.elements[1]
    if not element or not zones or not position.uiMapID then
        return
    end

    -- Convert the same anchor RestedXP registered, including map overrides
    -- and subzones. A raw guide coordinate can belong to a different map.
    local x, y
    if type(zones.GetZoneCoordinatesFromWorldInstance) == "function" and position.instanceID ~= nil then
        x, y = zones:GetZoneCoordinatesFromWorldInstance(position.x, position.y, position.instanceID, position.uiMapID)
    elseif type(zones.GetZoneCoordinatesFromWorld) == "function" then
        x, y = zones:GetZoneCoordinatesFromWorld(position.x, position.y, position.uiMapID)
    end
    local step, parent = element.step or {}, element.parent or {}
    local label = text(parent.mapTooltip) or text(parent.tooltipText)
        or text(element.mapTooltip) or text(element.tooltipText) or text(step.mapTooltip) or text(step.title)
    local fallback = step.index and ("RestedXP #" .. tostring(step.index)) or "RestedXP"
    return {
        mapID = position.uiMapID, x = x, y = y, kind = "route", source = "RestedXP",
        label = label or fallback, questID = parent.questId or element.questId,
        priority = step.active and 80 or 68,
    }
end

local function collect(_, emit)
    if not TomTom and not RXPGuides then
        return
    end
    local pins = library("HereBeDragons-Pins-2.0")
    if not pins or type(pins.worldmapPinRegistry) ~= "table" or type(pins.worldmapPins) ~= "table" then
        return
    end
    listenToPins(pins)
    local zones = RXPGuides and library("HereBeDragons-2.0")
    for owner, icons in pairs(pins.worldmapPinRegistry) do
        local name = ownerName(owner)
        if name == "TomTom" or (name == "RestedXP" and restedXPEnabled(owner)) then
            for icon in pairs(icons) do
                local position = pins.worldmapPins[icon]
                if position then
                    local record
                    if name == "TomTom" then
                        record = tomTomRecord(icon)
                    else
                        record = restedXPRecord(icon, position, zones)
                    end
                    if record and record.x ~= nil and record.y ~= nil then
                        emit(record)
                    end
                end
            end
        end
    end
end

addon.RegisterPinProvider("Guide waypoints", collect)
