local _, addon = ...
local sourceName = "SNet"
local questKinds = {
    accept = "start",
    turnin = "end",
    complete = "quest",
    objective = "quest",
    objetivo = "quest",
    npc = "npc",
    pnj = "npc",
}

local connected

local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function validID(value)
    return finite(value) and value > 0 and value % 1 == 0
end

local function inRange(value, maximum)
    return finite(value) and value >= 0 and value <= maximum
end

local function nonempty(value)
    return type(value) == "string" and value ~= "" and value or nil
end

local function coordinates(snet, context, point)
    local mapID = point.mapa
    if validID(mapID) then
        local x, y = point.x, point.y
        if x == nil and y == nil and snet.Coord and type(snet.Coord.aMapa) == "function" then
            x, y = snet.Coord.aMapa(point, mapID)
        end
        if inRange(x, 100) and inRange(y, 100) then
            return mapID, x / 100, y / 100
        end
    end

    -- Some route stops have only world coordinates. SNet uses westing for
    -- wx and northing for wy, so both axes decrease across the terrain grid.
    local region = addon.terrain and addon.terrain[context.regionKey]
    local bounds = region and region.worldBounds
    if bounds and finite(point.inst) and point.inst == context.continentID
        and finite(point.wx) and finite(point.wy) then
        local x = (point.wx - bounds.left) / (bounds.right - bounds.left)
        local y = (point.wy - bounds.top) / (bounds.bottom - bounds.top)
        if inRange(x, 1) and inRange(y, 1) then
            return nil, x, y
        end
    end
end

local function kindOf(snet, point, questID)
    local explicit = questKinds[point.tipo]
    if explicit then
        return explicit
    end
    if not questID then
        return "route"
    end
    -- A guide pin is often a `goto` for the accept/complete/turn-in
    -- step that owns it. Guide data stores the parent index zero-based.
    if snet.Motor and type(snet.Motor.paso) == "function" and validID(point.paso) and validID(point.k) then
        local step = snet.Motor.paso(point.paso)
        local live = step and step.elementos and step.elementos[point.k]
        local index = live and live.datos and live.datos.padre
        local entries = step and step.datos and step.datos.elementos
        local parent = entries and finite(index) and entries[index + 1]
        if parent and parent.q == questID then
            return questKinds[parent.t] or "quest"
        end
    end
    return "quest"
end

local function invalidate()
    addon.InvalidatePins()
end

local function listen(snet)
    if connected == snet or type(snet.escuchar) ~= "function" then
        return
    end
    connected = snet
    snet.escuchar("SNF_PUNTOS_CAMBIADOS", invalidate)
    snet.escuchar("SNF_IA_RUTA_CAMBIADA", invalidate)
    snet.escuchar("SNF_MARCADOR_CAMBIADO", invalidate)
    snet.escuchar("SNF_AJUSTE_CAMBIADO", function(key)
        if key == nil or key == "idioma" or (type(key) == "string" and key:sub(1, 6) == "pines.") then
            invalidate()
        end
    end)
end

local function collect(context, emit)
    local snet = SnetForever
    if type(snet) ~= "table" or not snet.Capa or type(snet.Capa.visibles) ~= "function" then
        return
    end
    listen(snet)
    if (snet.Ajustes and type(snet.Ajustes.get) == "function" and snet.Ajustes.get("pines.mundo") == false)
        or (IsInInstance and IsInInstance()) then
        return
    end
    local route = snet.Ruta and type(snet.Ruta.estado) == "function" and snet.Ruta.estado()
    local current = route and route.punto
    local native = snet.PinesMundo
    local marker = snet.Marcador
    for _, point in ipairs(snet.Capa.visibles() or {}) do
        if type(point) == "table" and not point.sinPin then
            local mapID, x, y = coordinates(snet, context, point)
            if x ~= nil then
                local questID = validID(point.q) and point.q or nil
                local npcID = type(point.npcs) == "table" and #point.npcs == 1
                    and validID(point.npcs[1]) and point.npcs[1] or nil
                local title = questID and snet.Datos and type(snet.Datos.nombreMision) == "function"
                    and nonempty(snet.Datos.nombreMision(questID)) or nil
                local label = native and type(native.textoDe) == "function" and nonempty(native.textoDe(point))
                local pin = {
                    mapID = mapID, grid = mapID == nil, x = x, y = y,
                    kind = kindOf(snet, point, questID), source = sourceName,
                    label = label or nonempty(point.etiqueta) or title or sourceName,
                    questID = questID, npcID = npcID,
                    priority = point == current and 90 or 60,
                }
                if title ~= pin.label then
                    pin.description = title
                end
                if point.esPin and marker and type(marker.seguirPreguntando) == "function" then
                    pin.onClick = function() marker.seguirPreguntando(point) end
                    if native and type(native.tooltipPin) == "function" then
                        pin.actionLabel = nonempty(native.tooltipPin(point))
                    end
                end
                emit(pin)
            end
        end
    end
end

addon.RegisterPinProvider(sourceName, collect)
