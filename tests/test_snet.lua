-- lua5.1 tests/test_snet.lua [optional installed Interface/AddOns path]
local source
local invalidations = 0
local ns = {
    terrain = { Kalimdor = { worldBounds = {
        left = 51200 / 3, top = 51200 / 3, right = -51200 / 3, bottom = -51200 / 3,
    } } },
    RegisterPinProvider = function(name, callback)
        assert(name == "SNet" and type(callback) == "function" and not source)
        source = callback
    end,
    InvalidatePins = function() invalidations = invalidations + 1 end,
}
local context = { uiMapID = 1438, regionMapID = 1414, continentID = 1, regionKey = "Kalimdor" }
local function collect()
    local pins = {}
    source(context, function(pin) pins[#pins + 1] = pin end)
    return pins
end
local function close(actual, expected)
    assert(math.abs(actual - expected) < 1e-8, tostring(actual) .. " ~= " .. tostring(expected))
end

assert(loadfile("WorldTerrain/SNet.lua"))("WorldTerrain", ns)
assert(#collect() == 0, "absent optional addon")
SnetForever = {}
assert(#collect() == 0, "partial optional addon")

local points = {
    { mapa = 1438, x = 28.5, y = 31.25, q = 456, tipo = "goto", origen = "guia", paso = 3, k = 1 },
    { mapa = 1438, x = 28, y = 31, q = 457, tipo = "turnin", npcs = { 2079 },
        etiqueta = "Return to the guide", origen = "ia", esPin = true },
    { mapa = 1438, wx = 1000, wy = 11000, inst = 1, origen = "jugador", orden = 4, seguir = true },
    { mapa = 1438, x = 11, y = 12, origen = "guia", sinPin = true },
    { mapa = 1438, x = 0 / 0, y = 40, origen = "guia" },
    { mapa = 1438, x = 101, y = 40, origen = "guia" },
    { mapa = 1414, wx = 1000, wy = 11000, inst = 0, origen = "guia" },
}
local listeners = {}
local enabled = true
local inInstance = false
local followed
function IsInInstance() return inInstance end
SnetForever = {
    Capa = { visibles = function() return points end },
    Ajustes = { get = function(key) assert(key == "pines.mundo"); return enabled end },
    Ruta = { estado = function() return { punto = points[2] } end },
    Motor = { paso = function(index)
        assert(index == 3)
        return { elementos = { { datos = { padre = 1 } } }, datos = { elementos = { {},
            { t = "accept", q = 456 },
        } } }
    end },
    Datos = { nombreMision = function(id) return "Quest " .. id end },
    PinesMundo = {
        textoDe = function(point) return point.etiqueta or "Visit the guide" end,
        tooltipPin = function() return "Follow this pin" end,
    },
    Marcador = { seguirPreguntando = function(point) followed = point end },
    Coord = { aMapa = function(point, mapID)
        if point == points[3] then
            assert(mapID == 1438)
            return 0, 84
        end
    end },
    escuchar = function(event, callback)
        assert(not listeners[event], "registered twice")
        listeners[event] = callback
    end,
}
local pins = collect()
assert(#pins == 3)
assert(pins[1].source == "SNet" and pins[1].kind == "start" and pins[1].questID == 456)
assert(pins[1].label == "Visit the guide" and pins[1].description == "Quest 456")
close(pins[1].x, 0.285)
close(pins[1].y, 0.3125)
assert(pins[2].kind == "end" and pins[2].npcID == 2079 and pins[2].priority > pins[1].priority)
assert(followed == nil and pins[1].onClick == nil)
assert(pins[2].actionLabel == "Follow this pin" and type(pins[2].onClick) == "function")
pins[2].onClick()
assert(followed == points[2], "retain the original SNet point and confirmation path")
assert(pins[3].kind == "route" and pins[3].mapID == 1438 and pins[3].x == 0)
close(pins[3].y, 0.84)
assert(#collect() == 3)
listeners.SNF_PUNTOS_CAMBIADOS()
listeners.SNF_IA_RUTA_CAMBIADA()
listeners.SNF_MARCADOR_CAMBIADO()
listeners.SNF_AJUSTE_CAMBIADO("pines.mundo")
listeners.SNF_AJUSTE_CAMBIADO("otro")
assert(invalidations == 4)
enabled = false
assert(#collect() == 0)
enabled = true
inInstance = true
assert(#collect() == 0)
inInstance = false
points[3].mapa = nil
pins = collect()
assert(#pins == 3 and pins[3].grid == true and pins[3].mapID == nil)
close(pins[3].x, 0.5 - 1000 * 3 / 102400)
close(pins[3].y, 0.5 - 11000 * 3 / 102400)
print("SNet optional adapter assertions passed")

local addons = arg[1]
if not addons then
    return
end

-- Read the user's installed sources in place. The test uses the actual
-- Shadowglen guide, mission tables, route conversion and 2D pin placement.
local function installed(path)
    return assert(loadfile(addons .. "/SnetForever/" .. path))("SnetForever", SnetForever)
end

SNF_RUTAS = { guias = {} }
dofile(addons .. "/SnetForever_Rutas/guias_1.lua")
dofile(addons .. "/SnetForever_Misiones/nucleo.lua")
dofile(addons .. "/SnetForever_Misiones/quest_2.lua")
local guide = assert(SNF_RUTAS.guias["RestedXP Forever Guide (A)\\01-06 Shadowglen"])
local step = assert(guide.pasos[7])
local elements = {}
for index, element in ipairs(step.elementos) do
    elements[index] = { datos = element, resultado = "pendiente" }
end
local live = { i = 7, numero = step.n, activo = true, datos = step, elementos = elements }

local observed = {}
local function subscribe(event, callback)
    observed[event] = observed[event] or {}
    table.insert(observed[event], callback)
end
local function broadcast(event, ...)
    for _, callback in ipairs(observed[event] or {}) do
        callback(...)
    end
end
function CreateVector2D(x, y)
    return { x = x, y = y, GetXY = function(self) return self.x, self.y end }
end
function CreateFrame()
    return { SetScript = function() end, Hide = function() end }
end
C_Timer = { NewTicker = function() return {} end }
C_Map = {
    GetWorldPosFromMapPos = function(id, position)
        assert(id == 1438)
        -- Teldrassil from UiMapAssignment, build 1.60.1.71139.
        -- GetXY yields northing followed by westing.
        return 1, CreateVector2D(11831.25 - 3393.75 * position.y,
            3814.5832519531 - 5091.6665039062 * position.x)
    end,
}
SnetForever = {
    API = { esSecreto = function() return false end },
    Ajustes = { get = function() return nil end },
    Eventos = { escuchar = subscribe, emitir = broadcast },
    escuchar = subscribe,
    Motor = {
        estado = function() return { activos = {7}, actual = 7, siguientes = {} } end,
        paso = function(index) return index == 7 and live or nil end,
    },
    Elementos = { registrar = function() end },
    L = { de = function(localized) return localized.en end, t = function(key) return key end },
    Texto = { colorear = function(value) return value end, limpiar = function(value) return value end },
    Datos = { nombreMision = function(id)
        local quest = SNF_MISIONES.quest[id]
        return quest and quest.name or tostring(id)
    end },
}
installed("mapa/coordenadas.lua")
installed("mapa/capa.lua")
installed("mapa/navegacion.lua")
installed("mapa/pines-mundo.lua")
inInstance = false
SnetForever.Eventos.emitir("SNF_PASOS_CAMBIADOS")

local original
for _, point in ipairs(SnetForever.Capa.visibles()) do
    if point.q == 4495 then
        original = point
        break
    end
end
assert(original, "expected mission marker in installed SNet map layer")
local x2D, y2D = SnetForever.PinesMundo.sitioDe(nil, original, 1438)
assert(x2D and y2D)
local projected
for _, pin in ipairs(collect()) do
    if pin.questID == 4495 then
        projected = pin
        break
    end
end
assert(projected and projected.kind == "start" and projected.mapID == 1438)
assert(projected.description == SNF_MISIONES.quest[4495].name or projected.label == SNF_MISIONES.quest[4495].name)
close(projected.x, x2D / 100)
close(projected.y, y2D / 100)
local world, coordinates = C_Map.GetWorldPosFromMapPos(projected.mapID, CreateVector2D(projected.x, projected.y))
assert(world == original.inst)
close(coordinates.x, original.wy)
close(coordinates.y, original.wx)
print(string.format("Installed SNet quest %d: 2D %.4f%%, %.4f%%; 3D provider same position in map %d",
    projected.questID, x2D, y2D, projected.mapID))
local previous = invalidations
live.hecho = true
SnetForever.Eventos.emitir("SNF_PASOS_CAMBIADOS")
assert(#collect() == 0 and invalidations > previous, "guide advanced and marker removed")
