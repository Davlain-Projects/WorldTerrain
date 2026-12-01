local _, addon = ...

local SPAN_YARDS = 64 * 1600 / 3
local ORIGIN_YARDS = SPAN_YARDS / 2
local PLAYER_REFRESH_SECONDS = 0.25
local TELEMETRY_REFRESH_SECONDS = 0.12
local TELEMETRY_RECHECK_SECONDS = 2
local LABEL_LIMIT = 9

local locale = GetLocale()
local spanish = locale == "esES" or locale == "esMX"
local text = spanish and {
    title = "Relieve 3D",
    show = "Ver el mapa 2D / 3D de WorldTerrain",
    hide = "Volver al mapa nativo",
    mode2D = "2D",
    mode3D = "3D",
    mode2DTip = "Vista 2D cenital continua. Arrastra con clic izquierdo para desplazarte.",
    mode3DTip = "Vista 3D con relieve y edificios. Arrastra para orbitar e inclinar.",
    region = "Elegir región",
    extraRegions = "Otros terrenos del cliente",
    locate = "Mi ubicación",
    locateTip = "Centrar la vista en tu personaje",
    reset = "Restablecer",
    resetTip = "Volver al ángulo y al zoom iniciales",
    zoomIn = "Acercar",
    zoomOut = "Alejar",
    layers = "Capas",
    layersTip = "Filtra misiones, mazmorras, vuelos, barcos, cuevas y etiquetas.",
    layerSections = { adventure = "Aventura", world = "Enciclopedia del mundo", map = "Cartografía" },
    objectsOn = "Objetos: sí",
    objectsOff = "Objetos: no",
    objectsTipOn = "Oculta las construcciones y los objetos 3D. El relieve sigue visible. Acércate para ver los objetos cuando están activados.",
    objectsTipOff = "Muestra las construcciones y los objetos 3D. Acércate para verlos sobre el terreno.",
    optionsShort = "Opc.",
    optionsTip = "Opciones gráficas: cantidad de objetos, prioridad de edificios y vegetación.",
    graphics = {
        amount = "Cantidad de objetos",
        amounts = { low = "Bajo (más rápido)", medium = "Medio", high = "Alto (predeterminado)", ultra = "Ultra (más lento)" },
        priority = "Prioridad de edificios",
        priorities = { value = "Por valor (predeterminado)", distance = "Por distancia" },
        vegetation = "Vegetación",
        stumps = "Vegetación: cortar (solo troncos)",
    },
    filters = {
        quests = "Misiones",
        services = "Servicios de ciudad (Questie)",
        npcs = "NPC observados",
        npcModels = "PNJ en 3D",
        cityViews = "Vistas detalladas de ciudades",
        guides = "Guías",
        dungeons = "Mazmorras y bandas",
        flights = "Maestros de vuelo",
        transports = "Barcos y zepelines",
        routes = "Rutas de vuelo y mar",
        caves = "Cuevas y minas",
        zoneLevels = "Niveles de zona",
        labels = "Nombres al acercar",
        zoneCard = "Tarjeta de zona",
        allFactions = "Mostrar ambas facciones",
        highDetail = "Detalle alto (terreno y casas)",
        paintedMap = "Mapa detallado de Blizzard en 2D",
    },
    pinKinds = {
        quest = "Misión activa",
        start = "Inicio de misión",
        ["end"] = "Entrega de misión",
        npc = "Ubicación de PNJ",
        service = "Servicio de ciudad",
        route = "Paso de guía",
        dungeon = "Mazmorra",
        raid = "Banda",
        flight = "Maestro de vuelo",
        transport = "Transporte",
        cave = "Cueva / Mina",
    },
    pinWatched = "En seguimiento",
    pinInspect = "Acercarse al PNJ",
    pinInspectShift = "Mayús + clic para acercarse al PNJ",
    pinFocusQuest = "Clic para centrar el mapa en la misión",
    pinFocusQuestShift = "Mayús + clic para centrar el mapa en la misión",
    pinFocusLocation = "Clic para centrar el mapa aquí",
    pinNearby = "Cerca de aquí",
    pinMore = "+ %d más",
    pinUnavailable = "Misiones activas sin ubicación en esta vista",
    pinEmpty = "No hay marcas visibles aquí.",
    help = "Arrastra para girar e inclinar  ·  Clic der. desplaza  ·  Rueda acerca",
    compactHelp = "Gira al arrastrar · Clic der. mueve · Rueda acerca",
    help2D = "Arrastra para desplazar el mapa  ·  Rueda acerca  ·  Clic der. en brújula: 3D",
    compactHelp2D = "Arrastra mueve · Rueda acerca",
    compassTip = "Brújula (%s · %d°)\nClic izquierdo: alinear al Norte\nClic derecho: alternar 2D / 3D",
    playerCoord = "Jugador: %.1f, %.1f",
    cursorCoord = "Cursor: %.1f, %.1f",
    cursorZoneCoord = "Cursor: %.1f, %.1f · %s",
    empty = "No hay datos de relieve instalados.",
    world = "Elige una región para explorar. Estás viendo %s.",
    missing = "Sin relieve para el mapa abierto. Estás viendo %s.",
    searchPlaceholder = "Buscar ciudad, zona, servicio...",
    searchClearTip = "Limpiar búsqueda",
    searchKinds = {
        city = "Ciudad",
        zone = "Zona",
        dungeon = "Mazmorra",
        raid = "Banda",
        flight = "Vuelo",
        transport = "Transporte",
        cave = "Cueva",
        service = "Servicio",
        quest = "Misión",
        start = "Misión",
        ["end"] = "Entrega",
        npc = "PNJ",
        route = "Guía",
    },
} or {
    title = "3D Terrain",
    show = "Show WorldTerrain 2D / 3D map",
    hide = "Return to the native map",
    mode2D = "2D",
    mode3D = "3D",
    mode2DTip = "Continuous top-down 2D view. Left-drag to pan.",
    mode3DTip = "Interactive 3D terrain and buildings. Left-drag to orbit and tilt.",
    region = "Choose region",
    extraRegions = "Other client terrain",
    locate = "My location",
    locateTip = "Center the view on your character",
    reset = "Reset",
    resetTip = "Restore the starting camera angle and zoom",
    zoomIn = "Zoom in",
    zoomOut = "Zoom out",
    layers = "Layers",
    layersTip = "Filter quests, dungeons, flights, ships, caves and labels.",
    layerSections = { adventure = "Adventure", world = "World Encyclopedia", map = "Cartography" },
    objectsOn = "Objects: On",
    objectsOff = "Objects: Off",
    objectsTipOn = "Hide buildings and 3D objects. Terrain elevation stays visible. Zoom in to see objects when enabled.",
    objectsTipOff = "Show buildings and 3D objects. Zoom in to see them rise above the terrain.",
    optionsShort = "Opt.",
    optionsTip = "Graphics options: object amount, building priority and vegetation.",
    graphics = {
        amount = "Object amount",
        amounts = { low = "Low (fastest)", medium = "Medium", high = "High (default)", ultra = "Ultra (slowest)" },
        priority = "Building priority",
        priorities = { value = "By value (default)", distance = "By distance" },
        vegetation = "Vegetation",
        stumps = "Vegetation: cut (stumps only)",
    },
    filters = {
        quests = "Quests",
        services = "City services (Questie)",
        npcs = "Observed NPCs",
        npcModels = "3D NPCs",
        cityViews = "Detailed city views",
        guides = "Guides",
        dungeons = "Dungeons & Raids",
        flights = "Flight Masters",
        transports = "Boats & Zeppelins",
        routes = "Flight & Sea Routes",
        caves = "Caves & Mines",
        zoneLevels = "Zone Level Ranges",
        labels = "Names when zoomed in",
        zoneCard = "Zone Info Card",
        allFactions = "Show All Factions",
        highDetail = "High detail (terrain & houses)",
        paintedMap = "Blizzard detailed map in 2D",
    },
    pinKinds = {
        quest = "Active quest",
        start = "Quest start",
        ["end"] = "Quest turn-in",
        npc = "NPC location",
        service = "City service",
        route = "Guide step",
        dungeon = "Dungeon",
        raid = "Raid",
        flight = "Flight master",
        transport = "Transport",
        cave = "Cave / Mine",
    },
    pinWatched = "Watched quest",
    pinInspect = "Zoom in on this NPC",
    pinInspectShift = "Shift-click to zoom in on this NPC",
    pinFocusQuest = "Click to center the map on this quest",
    pinFocusQuestShift = "Shift-click to center the map on this quest",
    pinFocusLocation = "Click to center the map here",
    pinNearby = "Near this spot",
    pinMore = "+ %d more",
    pinUnavailable = "Active quests without a location in this view",
    pinEmpty = "No markers are visible here.",
    help = "Drag to orbit and tilt  ·  Right-drag to pan  ·  Scroll to zoom",
    compactHelp = "Drag to orbit · Right-drag to pan · Scroll to zoom",
    help2D = "Drag to pan the map  ·  Scroll to zoom  ·  Right-click compass: 3D",
    compactHelp2D = "Drag to pan · Scroll to zoom",
    compassTip = "Compass (%s · %d°)\nLeft-click: align North\nRight-click: toggle 2D / 3D",
    playerCoord = "Player: %.1f, %.1f",
    cursorCoord = "Cursor: %.1f, %.1f",
    cursorZoneCoord = "Cursor: %.1f, %.1f · %s",
    empty = "No elevation data is installed.",
    world = "Choose a region to explore. Showing %s.",
    missing = "Terrain is unavailable for the open map. Showing %s.",
    searchPlaceholder = "Search city, zone, service...",
    searchClearTip = "Clear search",
    searchKinds = {
        city = "City",
        zone = "Zone",
        dungeon = "Dungeon",
        raid = "Raid",
        flight = "Flight",
        transport = "Transport",
        cave = "Cave",
        service = "Service",
        quest = "Quest",
        start = "Quest",
        ["end"] = "Turn-in",
        npc = "NPC",
        route = "Guide",
    },
}

local ACCENT_FOLD = {
    ["\195\128"] = "a", ["\195\129"] = "a", ["\195\130"] = "a", ["\195\131"] = "a", ["\195\132"] = "a", ["\195\133"] = "a",
    ["\195\135"] = "c",
    ["\195\136"] = "e", ["\195\137"] = "e", ["\195\138"] = "e", ["\195\139"] = "e",
    ["\195\140"] = "i", ["\195\141"] = "i", ["\195\142"] = "i", ["\195\143"] = "i",
    ["\195\145"] = "n",
    ["\195\146"] = "o", ["\195\147"] = "o", ["\195\148"] = "o", ["\195\149"] = "o", ["\195\150"] = "o",
    ["\195\153"] = "u", ["\195\154"] = "u", ["\195\155"] = "u", ["\195\156"] = "u",
    ["\195\160"] = "a", ["\195\161"] = "a", ["\195\162"] = "a", ["\195\163"] = "a", ["\195\164"] = "a", ["\195\165"] = "a",
    ["\195\167"] = "c",
    ["\195\168"] = "e", ["\195\169"] = "e", ["\195\170"] = "e", ["\195\171"] = "e",
    ["\195\172"] = "i", ["\195\173"] = "i", ["\195\174"] = "i", ["\195\175"] = "i",
    ["\195\177"] = "n",
    ["\195\178"] = "o", ["\195\179"] = "o", ["\195\180"] = "o", ["\195\181"] = "o", ["\195\182"] = "o",
    ["\195\185"] = "u", ["\195\186"] = "u", ["\195\187"] = "u", ["\195\188"] = "u",
}

local function normalizeSearch(value)
    if type(value) ~= "string" or value == "" then
        return ""
    end
    local folded = value:gsub("\195[\128-\191]", ACCENT_FOLD):lower()
    folded = folded:gsub("['\226\128\153]", "")
    folded = folded:gsub("[_%-,%.:;/%(%)]", " ")
    folded = folded:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return folded
end

local CITY_NAMES = {
    stormwind = { "Ventormenta", "Stormwind City", "ventormenta stormwind" },
    orgrimmar = { "Orgrimmar", "Orgrimmar", "orgrimmar" },
    thunder_bluff = { "Cima del Trueno", "Thunder Bluff", "cima del trueno thunder bluff" },
    darnassus = { "Darnassus", "Darnassus", "darnassus" },
    lordaeron = { "Entrañas · Lordaeron", "Lordaeron · Undercity", "entranas undercity lordaeron" },
    ironforge_gate = { "Forjaz", "Ironforge Gate", "forjaz ironforge" },
    goldshire = { "Villadorada", "Goldshire", "villadorada goldshire" },
    sentinel_hill = { "Colina del Centinela", "Sentinel Hill", "colina del centinela sentinel hill" },
    lakeshire = { "Villa del Lago", "Lakeshire", "villa del lago lakeshire" },
    darkshire = { "Villa Oscura", "Darkshire", "villa oscura darkshire" },
    booty_bay = { "Bahía del Botín", "Booty Bay", "bahia del botin booty bay" },
    gromgol = { "Campamento Grom'gol", "Grom'gol Base Camp", "gromgol campamento gromgol" },
    southshore = { "Costa Sur", "Southshore", "costa sur southshore" },
    tarren_mill = { "Molino Tarren", "Tarren Mill", "molino tarren tarren mill" },
    alterac_ruins = { "Ruinas de Alterac", "Alterac Ruins", "ruinas de alterac alterac ruins" },
    menethil = { "Puerto de Menethil", "Menethil Harbor", "puerto de menethil menethil harbor" },
    thelsamar = { "Thelsamar", "Thelsamar", "thelsamar" },
    kharanos = { "Kharanos", "Kharanos", "kharanos" },
    aerie_peak = { "Pico Nidal", "Aerie Peak", "pico nidal aerie peak" },
    revantusk = { "Poblado Sañadiente", "Revantusk Village", "poblado sanadiente revantusk" },
    hammerfall = { "Sentencia", "Hammerfall", "sentencia hammerfall" },
    refuge_pointe = { "Refugio de la Zaga", "Refuge Pointe", "refugio de la zaga refuge pointe" },
    lights_hope = { "Capilla de la Esperanza de la Luz", "Light's Hope Chapel", "capilla esperanza luz lights hope" },
    andorhal = { "Andorhal", "Andorhal", "andorhal" },
    brill = { "Rémol", "Brill", "remol brill" },
    sepulcher = { "El Sepulcro", "The Sepulcher", "sepulcro sepulcher" },
    kargath = { "Kargath", "Kargath", "kargath" },
    thorium_point = { "Puesto del Torio", "Thorium Point", "puesto del torio thorium point" },
    morgans_vigil = { "Vigilia de Morgan", "Morgan's Vigil", "vigilia de morgan morgans vigil" },
    karazhan = { "Karazhan", "Karazhan", "karazhan" },
    nethergarde = { "Castillo de Nethergarde", "Nethergarde Keep", "nethergarde" },
    stonard = { "Rocal", "Stonard", "rocal stonard" },
    farholde = { "Bastión Farholde", "Farholde Keep", "farholde" },
    rogmar = { "Rog'mar", "Rog'mar", "rogmar" },
    theramore = { "Isla Theramore", "Theramore Isle", "theramore" },
    razor_hill = { "Cerrotajo", "Razor Hill", "cerrotajo razor hill" },
    bloodhoof = { "Poblado Pezuña de Sangre", "Bloodhoof Village", "pezuna de sangre bloodhoof" },
    crossroads = { "El Cruce", "The Crossroads", "el cruce crossroads" },
    ratchet = { "Trinquete", "Ratchet", "trinquete ratchet" },
    camp_taurajo = { "Campamento Taurajo", "Camp Taurajo", "taurajo" },
    auberdine = { "Auberdine", "Auberdine", "auberdine" },
    dolanaar = { "Dolanaar", "Dolanaar", "dolanaar" },
    astranaar = { "Astranaar", "Astranaar", "astranaar" },
    splintertree = { "Puesto del Hachazo", "Splintertree Post", "puesto del hachazo splintertree" },
    sun_rock = { "Refugio Roca del Sol", "Sun Rock Retreat", "roca del sol sun rock" },
    stonetalon_peak = { "Cima del Espolón", "Stonetalon Peak", "cima del espolon stonetalon peak" },
    nijels_point = { "Punta de Nijel", "Nijel's Point", "punta de nijel nijels point" },
    shadowprey = { "Aldea Cazasombras", "Shadowprey Village", "cazasombras shadowprey" },
    feathermoon = { "Bastión Plumaluna", "Feathermoon Stronghold", "plumaluna feathermoon" },
    camp_mojache = { "Campamento Mojache", "Camp Mojache", "mojache" },
    freewind = { "Poblado Viento Libre", "Freewind Post", "viento libre freewind" },
    gadgetzan = { "Gadgetzan", "Gadgetzan", "gadgetzan" },
    cenarion_hold = { "Fuerte Cenarion", "Cenarion Hold", "fuerte cenarion cenarion hold" },
    everlook = { "Vista Eterna", "Everlook", "vista eterna everlook" },
    nighthaven = { "Amparo de la Noche", "Nighthaven", "amparo de la noche nighthaven" },
    hyjal_summit = { "Cima Hyjal", "Hyjal Summit", "cima hyjal hyjal summit" },
    shendralas = { "Shen'dralas", "Shen'dralas", "shendralas" },
    zephras = { "Isla Zephras", "Zephras Isle", "isla zephras zephras isle" },
    darkspear = { "Lanza Negra", "Darkspear", "lanza negra darkspear" },
}

local SERVICE_ROLE_KEYWORDS = {
    Auctioneer = "subasta subastas casa de subastas auction auctioneer",
    Banker = "banco banquero bank banker",
    Innkeeper = "posada taberna tabernero posadero inn innkeeper",
    Repair = "repar reparar reparacion herrero repair",
    Mailbox = "correo buzon cartas mail mailbox",
    ["Class Trainer"] = "instructor entrenador clase trainer class",
    ["Portal Trainer"] = "instructor portales portal trainer",
    ["Stable Master"] = "establo establos maestro de establos stable master",
    ["Profession Trainer"] = "instructor profesion entrenador profession trainer",
    ["Weapon Master"] = "maestro armas instructor weapon master trainer",
    Transmogrifier = "transfiguracion transmog transmogrifier",
    Barber = "peluqueria barbero barber",
}

local function formatCitySlug(slug)
    local entry = CITY_NAMES[slug]
    if entry then
        return spanish and entry[1] or entry[2], entry[3]
    end
    local pretty = tostring(slug):gsub("_", " "):gsub("(%a)([%w']*)", function(first, rest)
        return first:upper() .. rest
    end)
    return pretty, pretty
end

local localizedRegions = {
    Azeroth = spanish and "Reinos del Este" or "Eastern Kingdoms",
    Kalimdor = "Kalimdor",
}

local function plain(value)
    return not issecretvalue or not issecretvalue(value)
end

local function isNumber(value)
    return plain(value) and type(value) == "number" and value == value
        and value > -math.huge and value < math.huge
end

local function mapInfo(mapID)
    if isNumber(mapID) and C_Map and C_Map.GetMapInfo then
        local info = C_Map.GetMapInfo(mapID)
        if plain(info) then
            return info
        end
    end
end

local function pickTitle(key, dataset)
    local info = mapInfo(dataset.uiMapID)
    if info and plain(info.name) and type(info.name) == "string" and info.name ~= "" then
        return info.name
    end
    return localizedRegions[key] or (spanish and dataset.titleES) or dataset.title or key
end

local function collectRegions()
    local regions = {}
    for key, dataset in pairs(addon.terrain or {}) do
        if type(dataset.tiles) == "table" and next(dataset.tiles) then
            regions[#regions + 1] = {
                key = key,
                title = pickTitle(key, dataset),
                uiMapID = dataset.uiMapID,
                continentID = dataset.continentID,
                worldBounds = dataset.worldBounds,
                zones = dataset.zones,
            }
        end
    end
    table.sort(regions, function(left, right)
        if (left.uiMapID ~= nil) ~= (right.uiMapID ~= nil) then
            return left.uiMapID ~= nil
        end
        return left.title == right.title and left.key < right.key or left.title < right.title
    end)
    return regions
end

local function usesWorldPosition(info)
    local mapType = Enum and Enum.UIMapType
    if not info or not mapType or not plain(info.mapType) then
        return false
    end
    return info.mapType == mapType.Continent or info.mapType == mapType.Zone
        or info.mapType == mapType.Orphan
end

local function worldPosition(mapID, position)
    if not C_Map or not C_Map.GetWorldPosFromMapPos or not plain(position) or not position then
        return
    end
    local continentID, coordinates = C_Map.GetWorldPosFromMapPos(mapID, position)
    if not isNumber(continentID) or not plain(coordinates) or not coordinates then
        return
    end
    -- C_Map vectors describe northing in x and westing in y.
    local northing, westing = coordinates:GetXY()
    if isNumber(northing) and isNumber(westing) then
        return continentID, westing, northing
    end
end

local function worldGridBounds(region)
    local bounds = region.worldBounds
    if bounds then
        return bounds.left or ORIGIN_YARDS, bounds.top or ORIGIN_YARDS,
            bounds.right or -ORIGIN_YARDS, bounds.bottom or -ORIGIN_YARDS
    end
    return ORIGIN_YARDS, ORIGIN_YARDS, -ORIGIN_YARDS, -ORIGIN_YARDS
end

local function gridPosition(region, westing, northing)
    local left, top, right, bottom = worldGridBounds(region)
    local x = (westing - left) / (right - left)
    local y = (northing - top) / (bottom - top)
    if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
        return x, y
    end
end

local function pinGridPosition(region, mapID, x, y)
    local transforms = region.pinTransforms
    if not transforms then
        transforms = {}
        region.pinTransforms = transforms
    end
    local transform = transforms[mapID]
    if transform == nil then
        local mapA, westA, northA = worldPosition(mapID, CreateVector2D(0, 0))
        local mapB, westB, northB = worldPosition(mapID, CreateVector2D(1, 1))
        local middle, westMiddle, northMiddle = worldPosition(mapID, CreateVector2D(0.5, 0.5))
        transform = false
        if mapA and mapA == region.continentID and mapB == mapA and middle == mapA
            and math.abs(westMiddle - (westA + westB) * 0.5) < 0.05
            and math.abs(northMiddle - (northA + northB) * 0.5) < 0.05 then
            transform = { westA, northA, westB - westA, northB - northA }
        end
        transforms[mapID] = transform
    end
    if transform then
        return gridPosition(region, transform[1] + x * transform[3], transform[2] + y * transform[4])
    end
    local continentID, westing, northing = worldPosition(mapID, CreateVector2D(x, y))
    if continentID and continentID == region.continentID then
        return gridPosition(region, westing, northing)
    end
end

local function combatLocked()
    return InCombatLockdown and InCombatLockdown()
end

local function onMap(mapID, continentID, worldPoint)
    if not C_Map.GetMapPosFromWorldPos or not isNumber(mapID) then
        return
    end
    local resolved, position = C_Map.GetMapPosFromWorldPos(continentID, worldPoint, mapID)
    if not isNumber(resolved) or resolved ~= mapID or not plain(position) or not position then
        return
    end
    local x, y = position:GetXY()
    if isNumber(x) and isNumber(y) and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
        return x, y
    end
end

local function canDisplayMap(mapID)
    local layers = C_Map.GetMapArtLayers and C_Map.GetMapArtLayers(mapID)
    return plain(layers) and type(layers) == "table" and #layers > 0
end

local function returnToNativeMap(map, scroll, region, x, y, span, regionChosen)
    if combatLocked() or not C_Map or not region or not isNumber(region.uiMapID)
        or not isNumber(region.continentID) or not isNumber(x) or not isNumber(y) then
        return
    end
    local left, top, right, bottom = worldGridBounds(region)
    local worldPoint = CreateVector2D(top + y * (bottom - top), left + x * (right - left))
    local currentMapID = map:GetMapID()
    local target = region.uiMapID
    local mapX, mapY
    local currentInfo = mapInfo(currentMapID)
    if currentInfo and usesWorldPosition(currentInfo) and currentInfo.mapType ~= Enum.UIMapType.Continent then
        mapX, mapY = onMap(currentMapID, region.continentID, worldPoint)
        if mapX then
            target = currentMapID
        end
    end
    if not mapX then
        mapX, mapY = onMap(target, region.continentID, worldPoint)
        if mapX and isNumber(span) and span < 12 and C_Map.GetMapInfoAtPosition then
            local child = C_Map.GetMapInfoAtPosition(target, mapX, mapY)
            if plain(child) and child and usesWorldPosition(child) and isNumber(child.mapID)
                and child.mapID ~= target and canDisplayMap(child.mapID) then
                local childX, childY = onMap(child.mapID, region.continentID, worldPoint)
                if childX then
                    target, mapX, mapY = child.mapID, childX, childY
                end
            end
        end
    end
    if not mapX and not regionChosen then
        return
    end
    if not isNumber(currentMapID) or target ~= currentMapID then
        if not map.SetMapID or not canDisplayMap(target) then
            return
        end
        map:SetMapID(target)
        if map:GetMapID() ~= target then
            return
        end
    end
    if not mapX or not map.InstantPanAndZoom or not scroll.HasZoomLevels or not scroll:HasZoomLevels() then
        return
    end
    if type(OpenMapAPI) == "table" and type(OpenMapAPI.IsStitched) == "function" then
        local ok, stitched = pcall(OpenMapAPI.IsStitched)
        if ok and stitched then
            return
        end
    end
    local minScale, maxScale = scroll:GetScaleForMinZoom(), scroll:GetScaleForMaxZoom()
    if not isNumber(minScale) or not isNumber(maxScale) or maxScale <= minScale then
        return
    end
    local width = C_Map.GetMapWorldSize and C_Map.GetMapWorldSize(target)
    local scale = scroll:GetCanvasScale()
    if isNumber(width) and width > 0 and isNumber(span) and span > 0 then
        scale = minScale * width / (span * SPAN_YARDS / 64)
    end
    scale = math.max(minScale, math.min(maxScale, scale))
    local x1, x2, y1, y2 = scroll:CalculateScrollExtentsAtScale(scale)
    if mapX < x1 or mapX > x2 or mapY < y1 or mapY > y2 then
        scale = maxScale
    end
    map:InstantPanAndZoom(scale, mapX, mapY, true)
end

local function regionPosition(regions, mapID, position)
    local continentID, westing, northing = worldPosition(mapID, position)
    if not continentID then
        return
    end
    for _, region in ipairs(regions) do
        if region.continentID == continentID then
            local x, y = gridPosition(region, westing, northing)
            if x then
                return region, x, y
            end
        end
    end
end

local function selectedMapView(regions, mapID)
    if not isNumber(mapID) then
        return
    end
    for _, region in ipairs(regions) do
        if region.uiMapID == mapID then
            return region
        end
    end
    local info = mapInfo(mapID)
    if not usesWorldPosition(info) then
        return
    end
    local region, x, y = regionPosition(regions, mapID, CreateVector2D(0.5, 0.5))
    if not region then
        return
    end
    if info.mapType == Enum.UIMapType.Continent then
        return region
    end
    local span
    if C_Map.GetMapWorldSize then
        local width, height = C_Map.GetMapWorldSize(mapID)
        if isNumber(width) and isNumber(height) and width > 0 and height > 0 then
            span = math.max(width, height) / (SPAN_YARDS / 64)
        end
    end
    return region, x, y, span
end

local function isWorldOverview(mapID)
    local info = mapInfo(mapID)
    local mapType = Enum and Enum.UIMapType
    return info and mapType and plain(info.mapType) and info.mapType == mapType.World
end

local function readPlayerMapPosition()
    if combatLocked() or not C_Map or not C_Map.GetBestMapForUnit or not C_Map.GetPlayerMapPosition then
        return
    end
    local mapID = C_Map.GetBestMapForUnit("player")
    if isNumber(mapID) then
        return mapID, C_Map.GetPlayerMapPosition(mapID, "player")
    end
end

local function playerPosition(regions, mapID, position)
    if not mapID then
        return
    end
    if usesWorldPosition(mapInfo(mapID)) then
        return regionPosition(regions, mapID, position)
    end
    for _, region in ipairs(regions) do
        if region.uiMapID == mapID then
            return regionPosition(regions, mapID, position)
        end
    end
end

local function setTooltip(button, label)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(type(label) == "function" and label() or label, 1, 0.94, 0.82, 1, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
end

local NAV_ART = [[Interface\HelpFrame\CS_HelpTextures_Tile]]
local SQUARE_ART = [[Interface\Buttons\SquareButtonTextures]]

local function navTexture(texture, top, bottom)
    if texture then
        texture:SetTexture(NAV_ART)
        texture:SetTexCoord(0, 1, top, bottom)
    end
end

local function makeButton(name, parent, label, width, tooltip)
    local button = CreateFrame("Button", name, parent)
    button:SetSize(width, 23)
    local caption = button:CreateFontString(name .. "Text", "OVERLAY", "GameFontNormal")
    caption:SetAllPoints()
    button:SetFontString(caption)
    button:SetNormalFontObject(GameFontNormal)
    button:SetHighlightFontObject(GameFontHighlight)
    button:SetDisabledFontObject(GameFontDisable)
    button:SetText(label)
    -- Use the map's navigation materials, with their native pressed state.
    -- The compact addon controls retain their own text, layout and actions.
    button:SetNormalTexture(NAV_ART)
    button:SetPushedTexture(NAV_ART)
    button:SetDisabledTexture(NAV_ART)
    navTexture(button:GetNormalTexture(), 0.0625, 0.12109375)
    navTexture(button:GetPushedTexture(), 0.125, 0.18359375)
    local disabled = button:GetDisabledTexture()
    if disabled then
        navTexture(disabled, 0.0625, 0.12109375)
        disabled:SetVertexColor(0.52, 0.52, 0.52)
    end
    button:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
    button:SetMotionScriptsWhileDisabled(true)
    if tooltip then
        setTooltip(button, tooltip)
    end
    return button
end

local function makeZoomButton(name, parent, zoomIn, tooltip)
    local label = zoomIn and "+" or "-"
    local button = makeButton(name, parent, label, 28, tooltip)
    local icon = button:CreateTexture(nil, "ARTWORK")
    local texture = zoomIn and [[Interface\Buttons\UI-PlusButton-Up]]
        or [[Interface\Buttons\UI-MinusButton-Up]]
    if icon:SetTexture(texture) ~= false then
        icon:SetSize(16, 16)
        icon:SetPoint("CENTER")
        button:GetFontString():SetAlpha(0)
    end
    return button
end

local PANEL_PARCHMENT = "Interface\\AddOns\\WorldTerrain\\Media\\panel_parchment.tga"

local function background(frame, r, g, b)
    local fill = frame:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(r, g, b, 1)
end

local function parchmentBackground(frame, r, g, b)
    local fill = frame:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    if fill:SetTexture(PANEL_PARCHMENT) == false then
        fill:SetColorTexture(r, g, b, 1)
    else
        fill:SetVertexColor(0.86, 0.80, 0.70, 0.96)
    end
end

local function navigationTrim(frame, onTop)
    local strip = frame:CreateTexture(nil, "ARTWORK")
    if onTop then
        strip:SetPoint("TOPLEFT")
        strip:SetPoint("TOPRIGHT")
    else
        strip:SetPoint("BOTTOMLEFT")
        strip:SetPoint("BOTTOMRIGHT")
    end
    strip:SetHeight(4)
    navTexture(strip, 0.2578125, 0.265625)
end

local function objectsEnabled()
    return type(WorldTerrainSettings) ~= "table" or WorldTerrainSettings.objects ~= false
end

local function highDetailEnabled()
    return type(WorldTerrainSettings) ~= "table" or WorldTerrainSettings.highDetail ~= false
end

-- Graphics options. Missing or unknown saved values mean the defaults,
-- which reproduce the renderer's tuned behavior.
local SCENERY_AMOUNTS = { "low", "medium", "high", "ultra" }
local BUILDING_PRIORITIES = { "value", "distance" }

local function savedObjectAmount()
    local value = type(WorldTerrainSettings) == "table" and WorldTerrainSettings.objectAmount
    for _, key in ipairs(SCENERY_AMOUNTS) do
        if value == key then return key end
    end
    return "high"
end

local function savedBuildingPriority()
    local value = type(WorldTerrainSettings) == "table" and WorldTerrainSettings.buildingPriority
    return value == "distance" and "distance" or "value"
end

local function vegetationStumpsEnabled()
    return type(WorldTerrainSettings) == "table" and WorldTerrainSettings.vegetationStumps == true
end

local function paintedMapEnabled()
    return type(WorldTerrainSettings) ~= "table" or WorldTerrainSettings.paintedMap ~= false
end

local function savedViewMode()
    if type(WorldTerrainSettings) == "table" and WorldTerrainSettings.viewMode == "2d" then
        return "2d"
    end
    return "3d"
end

local function setButtonActive(button, active)
    local normal = button:GetNormalTexture()
    if normal then
        if active then
            normal:SetVertexColor(1.0, 0.84, 0.48)
        else
            normal:SetVertexColor(0.82, 0.78, 0.72)
        end
    end
    local label = button:GetFontString()
    if label then
        if active then
            label:SetTextColor(1.0, 0.96, 0.82)
        else
            label:SetTextColor(0.86, 0.78, 0.60)
        end
    end
end

local function resolveZoneNames(region)
    if region.zoneNames then
        return region.zoneNames
    end
    local names = {}
    for _, position in ipairs(region.zones or {}) do
        local info = mapInfo(position[1])
        if info and plain(info.name) and type(info.name) == "string" and info.name ~= "" then
            names[#names + 1] = { mapID = position[1], name = info.name, x = position[2], y = position[3] }
        end
    end
    region.zoneNames = names
    return names
end

local function resolveSeaLabels(region)
    if region.seaLabels then
        return region.seaLabels
    end
    local seas = {}
    local ZoneInfo = addon.ZoneInfo
    local data = addon.zoneData
    if ZoneInfo and data and data.seas and isNumber(region.continentID) then
        for _, sea in ipairs(data.seas) do
            if sea.continent == region.continentID then
                local gx, gy = ZoneInfo.WorldToGrid(region, sea.north, sea.west)
                if gx then
                    local name = sea.name
                    if C_Map and C_Map.GetAreaInfo and isNumber(sea.areaID) then
                        local areaName = C_Map.GetAreaInfo(sea.areaID)
                        if plain(areaName) and type(areaName) == "string" and areaName ~= "" then
                            name = areaName
                        end
                    end
                    seas[#seas + 1] = { name = name, x = gx, y = gy }
                end
            end
        end
    end
    region.seaLabels = seas
    return seas
end

local function attachZoneLabels(viewer, getActiveRegion, hasPinInRect)
    local layer = viewer:GetAnnotationLayer()
    local labels = {}
    local subLabels = {}
    local seaLabels = {}
    local visibleCount = 0
    local visibleSeaCount = 0
    local widths = {}

    local function getLabel(index)
        local label = labels[index]
        if not label then
            label = layer:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            label:SetTextColor(0.98, 0.93, 0.80)
            label:SetShadowColor(0.02, 0.03, 0.04, 1)
            label:SetShadowOffset(1, -1)
            labels[index] = label
        end
        return label
    end

    local function getSubLabel(index)
        local sub = subLabels[index]
        if not sub then
            sub = layer:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            sub:SetShadowColor(0.02, 0.03, 0.04, 1)
            sub:SetShadowOffset(1, -1)
            subLabels[index] = sub
        end
        return sub
    end

    local function getSeaLabel(index)
        local sea = seaLabels[index]
        if not sea then
            sea = layer:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
            sea:SetTextColor(0.62, 0.74, 0.80, 0.75)
            sea:SetShadowColor(0.02, 0.04, 0.06, 0.9)
            sea:SetShadowOffset(1, -1)
            seaLabels[index] = sea
        end
        return sea
    end

    local function showVisibleLabels()
        local region = getActiveRegion()
        local span = viewer:GetViewSpan()
        if not region or not span or span < 1.2
            or (viewer.IsPaintedMapActive and viewer:IsPaintedMapActive() and span < 5) then
            return 0, 0
        end
        local width, height = viewer:GetSize()
        local ZoneInfo = addon.ZoneInfo
        local showLevels = not addon.IsPinLayerEnabled or addon.IsPinLayerEnabled("zoneLevels")
        local playerLevel = ZoneInfo and ZoneInfo.GetPlayerLevel()
        local candidates = {}
        for _, zone in ipairs(resolveZoneNames(region)) do
            local x, y = viewer:ProjectMapPoint(zone.x, zone.y)
            if x and y > 18 and y < height - 18 then
                local dx, dy = x - width / 2, y - height / 2
                local meta = ZoneInfo and zone.mapID and ZoneInfo.GetZoneMeta(zone.mapID)
                candidates[#candidates + 1] = {
                    x = x, y = y, score = dx * dx + dy * dy,
                    name = zone.name, meta = meta,
                }
            end
        end
        table.sort(candidates, function(left, right)
            return left.score == right.score and left.name < right.name or left.score < right.score
        end)
        local placed = {}
        local limit = 24
        for _, candidate in ipairs(candidates) do
            local label = getLabel(#placed + 1)
            local name, x, y = candidate.name, candidate.x, candidate.y
            local halfWidth = widths[name]
            if not halfWidth then
                label:SetText(name)
                halfWidth = label:GetStringWidth() / 2 + 6
                widths[name] = halfWidth
            end
            local meta = candidate.meta
            local lvlText, lr, lg, lb
            if showLevels and ZoneInfo and meta and not meta.city and meta.min and meta.max then
                lvlText, lr, lg, lb = ZoneInfo.FormatLevelRange(meta.min, meta.max, playerLevel)
            end
            local rowHeight = lvlText and 29 or 21
            if x - halfWidth > 8 and x + halfWidth < width - 8
                and not hasPinInRect(x - halfWidth, y - 12, x + halfWidth, y + 12)
                and (y < height - 57 or x + halfWidth < width - 56) then
                local overlaps
                for _, previous in ipairs(placed) do
                    if math.abs(y - previous.y) < math.max(rowHeight, previous.rowHeight)
                        and math.abs(x - previous.x) < halfWidth + previous.halfWidth then
                        overlaps = true
                        break
                    end
                end
                if not overlaps then
                    local slotIndex = #placed + 1
                    placed[slotIndex] = { x = x, y = y, halfWidth = halfWidth, rowHeight = rowHeight }
                    label:SetText(name)
                    if meta and meta.city then
                        label:SetTextColor(1.00, 0.89, 0.56)
                    else
                        label:SetTextColor(0.98, 0.93, 0.80)
                    end
                    label:ClearAllPoints()
                    label:SetPoint("CENTER", layer, "BOTTOMLEFT", x, lvlText and (y + 5) or y)
                    label:Show()
                    local sub = getSubLabel(slotIndex)
                    if lvlText then
                        sub:SetText("(" .. lvlText .. ")")
                        sub:SetTextColor(lr, lg, lb)
                        sub:ClearAllPoints()
                        sub:SetPoint("CENTER", layer, "BOTTOMLEFT", x, y - 7)
                        sub:Show()
                    else
                        sub:Hide()
                    end
                    if #placed == limit then
                        break
                    end
                end
            end
        end

        local seaCount = 0
        if span >= 8 and viewer.ProjectWorldPoint then
            for _, sea in ipairs(resolveSeaLabels(region)) do
                local sx, sy = viewer:ProjectWorldPoint(sea.x, sea.y, 0)
                if sx and sx > 44 and sx < width - 44 and sy > 24 and sy < height - 24
                    and (sy < height - 60 or sx < width - 64) then
                    seaCount = seaCount + 1
                    local seaLabel = getSeaLabel(seaCount)
                    seaLabel:SetText(sea.name)
                    seaLabel:ClearAllPoints()
                    seaLabel:SetPoint("CENTER", layer, "BOTTOMLEFT", sx, sy)
                    seaLabel:Show()
                end
            end
        end
        return #placed, seaCount
    end

    function viewer:OnViewChanged()
        local count, seaCount = showVisibleLabels()
        for index = count + 1, #labels do
            labels[index]:Hide()
            if subLabels[index] then
                subLabels[index]:Hide()
            end
        end
        for index = seaCount + 1, #seaLabels do
            seaLabels[index]:Hide()
        end
        visibleCount, visibleSeaCount = count, seaCount
    end

    return function()
        for index = 1, visibleCount do
            labels[index]:Hide()
            if subLabels[index] then
                subLabels[index]:Hide()
            end
        end
        for index = 1, visibleSeaCount do
            seaLabels[index]:Hide()
        end
        visibleCount, visibleSeaCount = 0, 0
    end
end

local function addThinBorder(frame, r, g, b, a)
    local top = frame:CreateTexture(nil, "BORDER")
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    top:SetHeight(1)
    top:SetColorTexture(r, g, b, a)
    local bottom = frame:CreateTexture(nil, "BORDER")
    bottom:SetPoint("BOTTOMLEFT")
    bottom:SetPoint("BOTTOMRIGHT")
    bottom:SetHeight(1)
    bottom:SetColorTexture(r, g, b, a)
    local left = frame:CreateTexture(nil, "BORDER")
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    left:SetWidth(1)
    left:SetColorTexture(r, g, b, a)
    local right = frame:CreateTexture(nil, "BORDER")
    right:SetPoint("TOPRIGHT")
    right:SetPoint("BOTTOMRIGHT")
    right:SetWidth(1)
    right:SetColorTexture(r, g, b, a)
end

local SEARCH_KIND_BONUS = {
    city = 8,
    service = 7,
    zone = 5,
    dungeon = 4,
    raid = 4,
    flight = 3,
    transport = 3,
    quest = 2,
    start = 2,
    ["end"] = 2,
    cave = 1,
}

local function makeSearchEntry(name, kind, region, x, y, span, extra)
    if type(name) ~= "string" or name == "" or not region or not isNumber(x) or not isNumber(y) then
        return nil
    end
    if x < 0 or x > 1 or y < 0 or y > 1 then
        return nil
    end
    local aliasText = extra and extra.aliases or ""
    local keywordText = extra and extra.keywords or ""
    local kindLabel = (extra and extra.kindLabel) or (text.searchKinds and text.searchKinds[kind]) or kind
    return {
        name = name,
        kind = kind,
        kindLabel = kindLabel,
        region = region,
        x = x,
        y = y,
        span = span,
        mapID = extra and extra.mapID or nil,
        subtitle = extra and extra.subtitle or nil,
        normName = normalizeSearch(name),
        normAlias = normalizeSearch(aliasText),
        normExtra = normalizeSearch(keywordText .. " " .. kindLabel),
    }
end

local function buildSearchCatalog(regions)
    local catalog = {}
    local regionByKey, regionByContinent = {}, {}
    for _, region in ipairs(regions) do
        regionByKey[region.key] = region
        if isNumber(region.continentID) and not regionByContinent[region.continentID] then
            regionByContinent[region.continentID] = region
        end
    end
    local ZoneInfo = addon.ZoneInfo
    local data = addon.zoneData

    local function toWorldGrid(region, north, west)
        if not region or not isNumber(north) or not isNumber(west) then
            return nil
        end
        if ZoneInfo and ZoneInfo.WorldToGrid then
            return ZoneInfo.WorldToGrid(region, north, west)
        end
        return gridPosition(region, west, north)
    end

    local function add(entry)
        if entry then
            catalog[#catalog + 1] = entry
        end
    end

    -- 1. All 59 detailed city views (addon.cityViews)
    local cityNormSeen = {}
    if type(addon.cityViews) == "table" then
        for _, city in ipairs(addon.cityViews) do
            local region = regionByKey[city.region]
            if region and isNumber(city.x) and isNumber(city.y) then
                local gx, gy = city.x / 64, city.y / 64
                local displayName, aliases = formatCitySlug(city.name)
                local citySpan = 1.4
                if isNumber(city.width) and city.width > 0 then
                    citySpan = math.max(0.75, math.min(2.0, (city.width / (SPAN_YARDS / 64)) * 1.15))
                end
                local entry = makeSearchEntry(displayName, "city", region, gx, gy, citySpan, {
                    aliases = (aliases or "") .. " " .. tostring(city.name or ""),
                    keywords = "ciudad pueblo capital city town",
                })
                if entry then
                    add(entry)
                    cityNormSeen[region.key .. ":" .. entry.normName] = true
                end
            end
        end
    end

    -- 2. Zones from region.zones and addon.zoneData.zones
    local seenMapIDs = {}
    for _, region in ipairs(regions) do
        for _, pos in ipairs(region.zones or {}) do
            local mapID, gx, gy = pos[1], pos[2], pos[3]
            if isNumber(mapID) and isNumber(gx) and isNumber(gy) then
                seenMapIDs[mapID] = true
                local info = not combatLocked() and mapInfo(mapID) or nil
                local meta = data and data.zones and data.zones[mapID] or nil
                local localName = info and plain(info.name) and type(info.name) == "string" and info.name ~= "" and info.name or nil
                local enName = meta and meta.name or nil
                local displayName = localName or enName
                if displayName then
                    local isCity = meta and meta.city == true
                    local key = region.key .. ":" .. normalizeSearch(displayName)
                    if not (isCity and cityNormSeen[key]) then
                        local aliases = (localName and enName and localName ~= enName) and enName or ""
                        add(makeSearchEntry(displayName, isCity and "city" or "zone", region, gx, gy,
                            isCity and 1.2 or 6.0, {
                                mapID = mapID,
                                aliases = aliases,
                                keywords = isCity and "ciudad capital city" or "zona zone",
                            }))
                    end
                end
            end
        end
    end
    if data and type(data.zones) == "table" then
        for mapID, meta in pairs(data.zones) do
            if not seenMapIDs[mapID] and isNumber(meta.continent) then
                local region = regionByContinent[meta.continent]
                if region then
                    local gx, gy = toWorldGrid(region, meta.north, meta.west)
                    if gx and gy then
                        local info = not combatLocked() and mapInfo(mapID) or nil
                        local localName = info and plain(info.name) and type(info.name) == "string" and info.name ~= "" and info.name or nil
                        local displayName = localName or meta.name
                        local isCity = meta.city == true
                        local key = region.key .. ":" .. normalizeSearch(displayName)
                        if displayName and not (isCity and cityNormSeen[key]) then
                            add(makeSearchEntry(displayName, isCity and "city" or "zone", region, gx, gy,
                                isCity and 1.2 or 6.0, {
                                    mapID = mapID,
                                    aliases = (localName and meta.name and localName ~= meta.name) and meta.name or "",
                                    keywords = isCity and "ciudad capital city" or "zona zone",
                                }))
                        end
                    end
                end
            end
        end
    end

    -- 3. Dungeons & Raids, Flight Masters, Boats/Zeppelins, Caves from addon.zoneData
    if type(data) == "table" then
        for _, inst in ipairs(data.instances or {}) do
            local region, gx, gy
            if isNumber(inst.continent) then
                region = regionByContinent[inst.continent]
                if region then
                    gx, gy = toWorldGrid(region, inst.north, inst.west)
                end
            elseif isNumber(inst.map) and isNumber(inst.mx) and isNumber(inst.my) then
                for _, candidateRegion in ipairs(regions) do
                    local px, py = pinGridPosition(candidateRegion, inst.map, inst.mx, inst.my)
                    if px then
                        region, gx, gy = candidateRegion, px, py
                        break
                    end
                end
            end
            if region and gx and gy then
                for _, wing in ipairs(inst.wings or {}) do
                    if type(wing.name) == "string" and wing.name ~= "" then
                        local kind = wing.raid and "raid" or "dungeon"
                        add(makeSearchEntry(wing.name, kind, region, gx, gy, 1.4, {
                            keywords = wing.raid and "banda raid instancia instance" or "mazmorra dungeon instancia instance",
                        }))
                    end
                end
            end
        end

        local seenFlights = {}
        for _, node in pairs(data.flights and data.flights.nodes or {}) do
            local region = isNumber(node.continent) and regionByContinent[node.continent] or nil
            if region and type(node.name) == "string" and node.name ~= "" then
                local gx, gy = toWorldGrid(region, node.north, node.west)
                local fkey = region.key .. ":" .. normalizeSearch(node.name)
                if gx and gy and not seenFlights[fkey] then
                    seenFlights[fkey] = true
                    add(makeSearchEntry(node.name, "flight", region, gx, gy, 1.4, {
                        keywords = "vuelo maestro de vuelo grifo wyvern flight master taxi",
                    }))
                end
            end
        end

        local seenTransports = {}
        for _, tr in ipairs(data.transports or {}) do
            local region = isNumber(tr.continent) and regionByContinent[tr.continent] or nil
            if region and type(tr.route) == "string" and tr.route ~= "" then
                local gx, gy = toWorldGrid(region, tr.north, tr.west)
                if gx and gy then
                    local tkey = region.key .. ":" .. normalizeSearch(tr.route)
                    if not seenTransports[tkey] then
                        seenTransports[tkey] = true
                        local kw = tr.kind == "boat" and "barco puerto transporte boat ship dock"
                            or (tr.kind == "zeppelin" and "zepelin torre transporte zeppelin" or "dirigible barco transporte airship")
                        add(makeSearchEntry(tr.route, "transport", region, gx, gy, 1.6, {
                            keywords = kw,
                        }))
                    end
                end
            end
        end

        for _, cave in ipairs(data.caves or {}) do
            local region = isNumber(cave.continent) and regionByContinent[cave.continent] or nil
            if region and type(cave.name) == "string" and cave.name ~= "" then
                local gx, gy = toWorldGrid(region, cave.north, cave.west)
                if gx and gy then
                    add(makeSearchEntry(cave.name, "cave", region, gx, gy, 0.9, {
                        keywords = "cueva mina cave mine",
                    }))
                end
            end
        end
    end

    return catalog
end

-- Word-aware hints for service pins that arrive without a serviceType.
-- "prefix" entries match the start of any word ("subast" -> "subastas");
-- "word" entries must be the whole word ("inn", never "dinner").
local SERVICE_HINTS = {
    { role = "Auctioneer", prefix = { "subast", "auction" } },
    { role = "Banker", prefix = { "banco", "banquer", "bank" } },
    { role = "Innkeeper", prefix = { "posad", "tabern", "innkeep" }, word = { "inn" } },
    { role = "Repair", prefix = { "repar", "repair" } },
    { role = "Mailbox", prefix = { "buzon", "correo", "mail" } },
    { role = "Trainer", prefix = { "instructor", "trainer", "maestro" } },
}

local function hintHasRole(padded, hint)
    for _, stem in ipairs(hint.prefix or {}) do
        if padded:find(" " .. stem, 1, true) then return true end
    end
    for _, word in ipairs(hint.word or {}) do
        if padded:find(" " .. word .. " ", 1, true) then return true end
    end
    return false
end

local function inferServiceKeywords(pin)
    if pin.serviceType and SERVICE_ROLE_KEYWORDS[pin.serviceType] then
        return SERVICE_ROLE_KEYWORDS[pin.serviceType]
    end
    local hint = normalizeSearch((pin.description or "") .. " " .. (pin.label or ""))
    -- Any ASCII punctuation ("<Innkeeper>", "·" neighbours) separates words.
    local padded = " " .. hint:gsub("[%p%c]", " ") .. " "
    local extra = {}
    for _, entry in ipairs(SERVICE_HINTS) do
        if hintHasRole(padded, entry) then
            if entry.role == "Trainer" then
                extra[#extra + 1] = SERVICE_ROLE_KEYWORDS["Class Trainer"] .. " " .. SERVICE_ROLE_KEYWORDS["Profession Trainer"]
            else
                extra[#extra + 1] = SERVICE_ROLE_KEYWORDS[entry.role]
            end
        end
    end
    return table.concat(extra, " ")
end
addon.InferServiceKeywords = inferServiceKeywords

local function scoreSearchEntry(entry, query, activeRegion)
    local base = 0
    if entry.normName == query then
        base = 100
    elseif entry.normName:sub(1, #query) == query then
        base = 82
    elseif (" " .. entry.normName):find(" " .. query, 1, true) then
        base = 68
    elseif entry.normName:find(query, 1, true) then
        base = 52
    elseif entry.normAlias ~= "" and (entry.normAlias:sub(1, #query) == query or (" " .. entry.normAlias):find(" " .. query, 1, true)) then
        base = 64
    elseif entry.normAlias ~= "" and entry.normAlias:find(query, 1, true) then
        base = 46
    elseif entry.normExtra ~= "" and (entry.normExtra:sub(1, #query) == query or (" " .. entry.normExtra):find(" " .. query, 1, true)) then
        base = entry.kind == "service" and 58 or 38
    elseif entry.normExtra ~= "" and entry.normExtra:find(query, 1, true) then
        base = entry.kind == "service" and 42 or 26
    end
    if base == 0 then
        return 0
    end
    local regionBonus = (activeRegion and entry.region == activeRegion) and 14 or 0
    return base + regionBonus + (SEARCH_KIND_BONUS[entry.kind] or 0)
end

local function isOpenMapLoaded()
    if type(OpenMapAPI) == "table" then
        return true
    end
    if C_AddOns and C_AddOns.IsAddOnLoaded then
        local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, "OpenMap")
        if ok and loaded then
            return true
        end
    end
    return false
end

local function installOnMap(map, buttonAnchor, canvas)
    local regions = collectRegions()
    local defaultRegion = regions[1]
    for _, region in ipairs(regions) do
        if region.key == "Azeroth" then
            defaultRegion = region
            break
        end
    end
    local activeRegion
    local lastMapID
    local markedRegion, markedX, markedY, markedFacing
    local playerMapX, playerMapY
    local firstX, firstY, firstSpan, chosenRegion
    local refreshElapsed = 0
    local hoverElapsed = 0
    local toggle = makeButton("WorldTerrainToggle", buttonAnchor, "3D", 44)
    local maximize = buttonAnchor.MaximizeMinimizeFrame
    -- The stock map title and border are separate overlay frames.
    toggle:SetFrameStrata("DIALOG")
    toggle:SetFrameLevel(math.max(buttonAnchor:GetFrameLevel(),
        maximize and maximize:GetFrameLevel() or 0) + 2)
    local openMapOffset = isOpenMapLoaded() and -38 or -5
    if maximize then
        toggle:SetPoint("RIGHT", maximize, "LEFT", openMapOffset, 0)
    else
        toggle:SetPoint("TOPRIGHT", buttonAnchor, "TOPRIGHT", openMapOffset - 39, -3)
    end
    setTooltip(toggle, function()
        return toggle:GetText() == "3D" and text.show or text.hide
    end)

    local overlay = CreateFrame("Frame", "WorldTerrainOverlay", map)
    overlay:SetAllPoints(canvas)
    overlay:SetFrameStrata("DIALOG")
    overlay:EnableMouse(true)
    overlay:Hide()
    background(overlay, 0.04, 0.06, 0.075)

    local toolbar = CreateFrame("Frame", nil, overlay)
    toolbar:SetPoint("TOPLEFT")
    toolbar:SetPoint("TOPRIGHT")
    toolbar:SetHeight(37)
    parchmentBackground(toolbar, 0.092, 0.070, 0.048)
    navigationTrim(toolbar, false)

    local selector = makeButton("WorldTerrainRegion", toolbar, text.region, 152, text.region)
    selector:SetPoint("TOPLEFT", toolbar, "TOPLEFT", 10, -7)
    local regionText = selector:GetFontString()
    regionText:ClearAllPoints()
    regionText:SetPoint("LEFT", selector, "LEFT", 8, 0)
    regionText:SetPoint("RIGHT", selector, "RIGHT", -21, 0)
    regionText:SetJustifyH("LEFT")
    regionText:SetWordWrap(false)
    local arrow = selector:CreateTexture(nil, "ARTWORK")
    arrow:SetPoint("RIGHT", selector, "RIGHT", -5, -1)
    arrow:SetSize(12, 12)
    arrow:SetTexture(SQUARE_ART)
    arrow:SetTexCoord(0.453125, 0.640625, 0.203125, 0.015625)
    setTooltip(selector, function()
        return activeRegion and (text.region .. " · " .. activeRegion.title) or text.region
    end)

    -- Segmented 2D / 3D autonomous view switcher inside WorldTerrain.
    local mode2D = makeButton("WorldTerrainMode2D", toolbar, text.mode2D, 36, text.mode2DTip)
    local mode3D = makeButton("WorldTerrainMode3D", toolbar, text.mode3D, 36, text.mode3DTip)

    local layers = makeButton("WorldTerrainLayers", toolbar, text.layers, 86, text.layersTip)
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("Map-Filter-Button") then
        local icon = layers:CreateTexture(nil, "ARTWORK")
        icon:SetAtlas("Map-Filter-Button")
        icon:SetSize(14, 14)
        icon:SetPoint("LEFT", layers, "LEFT", 6, 0)
        local label = layers:GetFontString()
        label:ClearAllPoints()
        label:SetPoint("LEFT", layers, "LEFT", 24, 0)
        label:SetPoint("RIGHT", layers, "RIGHT", -5, 0)
    end
    local objects = makeButton("WorldTerrainObjects", toolbar, text.objectsOn, 82)
    local graphicsOptions = makeButton("WorldTerrainOptions", toolbar, text.optionsShort, 28, text.optionsTip)
    do
        local icon = graphicsOptions:CreateTexture(nil, "ARTWORK")
        if icon:SetTexture([[Interface\Icons\INV_Misc_Gear_01]]) ~= false then
            icon:SetSize(16, 16)
            icon:SetPoint("CENTER")
            icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            graphicsOptions:GetFontString():SetAlpha(0)
        end
    end
    local zoomOut = makeZoomButton("WorldTerrainZoomOut", toolbar, false, text.zoomOut)
    local zoomIn = makeZoomButton("WorldTerrainZoomIn", toolbar, true, text.zoomIn)
    zoomIn:SetPoint("RIGHT", zoomOut, "LEFT", -4, 0)
    local reset = makeButton("WorldTerrainReset", toolbar, text.reset, 88, text.resetTip)
    reset:SetPoint("RIGHT", zoomIn, "LEFT", -6, 0)
    local locate = makeButton("WorldTerrainLocate", toolbar, text.locate, 98, text.locateTip)

    -- Compact integrated quick-search bar (cities, zones, dungeons, flights, caves, active services).
    local searchBox = CreateFrame("EditBox", "WorldTerrainSearch", toolbar)
    searchBox:SetSize(160, 23)
    if searchBox.EnableMouse then
        searchBox:EnableMouse(true)
    end
    if searchBox.SetAutoFocus then
        searchBox:SetAutoFocus(false)
    end
    if searchBox.SetFontObject then
        searchBox:SetFontObject(GameFontHighlightSmall)
    end
    if searchBox.SetTextInsets then
        searchBox:SetTextInsets(6, 20, 0, 0)
    end
    if searchBox.SetMaxLetters then
        searchBox:SetMaxLetters(64)
    end
    local searchBg = searchBox:CreateTexture(nil, "BACKGROUND")
    searchBg:SetAllPoints()
    searchBg:SetColorTexture(0.05, 0.04, 0.03, 0.88)
    addThinBorder(searchBox, 0.62, 0.50, 0.28, 0.85)
    local searchPlaceholder = searchBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    searchPlaceholder:SetPoint("LEFT", searchBox, "LEFT", 6, 0)
    searchPlaceholder:SetPoint("RIGHT", searchBox, "RIGHT", -20, 0)
    searchPlaceholder:SetJustifyH("LEFT")
    if searchPlaceholder.SetWordWrap then
        searchPlaceholder:SetWordWrap(false)
    end
    searchPlaceholder:SetTextColor(0.68, 0.63, 0.52)
    searchPlaceholder:SetText(text.searchPlaceholder)

    local searchClear = CreateFrame("Button", "WorldTerrainSearchClear", searchBox)
    searchClear:SetSize(18, 18)
    searchClear:SetPoint("RIGHT", searchBox, "RIGHT", -2, 0)
    local clearLabel = searchClear:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    clearLabel:SetPoint("CENTER", 0, 0)
    clearLabel:SetText("×")
    clearLabel:SetTextColor(0.95, 0.82, 0.52)
    searchClear:SetHighlightTexture([[Interface\Buttons\UI-Common-MouseHilight]], "ADD")
    setTooltip(searchClear, text.searchClearTip)
    searchClear:Hide()

    local MAX_SEARCH_RESULTS = 8
    local searchResults = CreateFrame("Frame", "WorldTerrainSearchResults", overlay)
    searchResults:SetSize(260, 24)
    searchResults:SetPoint("TOPLEFT", searchBox, "BOTTOMLEFT", 0, -2)
    searchResults:EnableMouse(true)
    if searchResults.SetFrameLevel and toolbar.GetFrameLevel then
        searchResults:SetFrameLevel(math.max(toolbar:GetFrameLevel() + 20, overlay:GetFrameLevel() + 25))
    end
    local resultsBg = searchResults:CreateTexture(nil, "BACKGROUND")
    resultsBg:SetAllPoints()
    resultsBg:SetColorTexture(0.06, 0.05, 0.04, 0.96)
    addThinBorder(searchResults, 0.72, 0.56, 0.30, 0.92)
    searchResults:Hide()

    local searchRows = {}
    local currentMatches = {}
    local onSelectSearchResult
    for index = 1, MAX_SEARCH_RESULTS do
        local row = CreateFrame("Button", "WorldTerrainSearchRow" .. index, searchResults)
        row:SetHeight(22)
        row:SetPoint("TOPLEFT", searchResults, "TOPLEFT", 3, -(3 + (index - 1) * 22))
        row:SetPoint("TOPRIGHT", searchResults, "TOPRIGHT", -3, -(3 + (index - 1) * 22))
        local hi = row:CreateTexture(nil, "HIGHLIGHT")
        hi:SetAllPoints()
        hi:SetColorTexture(0.85, 0.68, 0.35, 0.24)
        local tag = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        tag:SetPoint("RIGHT", row, "RIGHT", -5, 0)
        tag:SetJustifyH("RIGHT")
        tag:SetTextColor(0.74, 0.68, 0.56)
        local title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        title:SetPoint("LEFT", row, "LEFT", 5, 0)
        title:SetPoint("RIGHT", tag, "LEFT", -6, 0)
        title:SetJustifyH("LEFT")
        if title.SetWordWrap then
            title:SetWordWrap(false)
        end
        title:SetTextColor(0.98, 0.92, 0.78)
        row.titleText, row.tagText = title, tag
        row:SetScript("OnClick", function(self)
            if self.entry and onSelectSearchResult then
                onSelectSearchResult(self.entry)
            end
        end)
        row:Hide()
        searchRows[index] = row
    end

    local compact
    local hint
    local coordsText
    local viewer
    local function updateHintText()
        if not hint then
            return
        end
        local is2D = viewer and viewer.GetViewMode and viewer:GetViewMode() == "2d"
        if is2D then
            hint:SetText(compact and text.compactHelp2D or text.help2D)
        else
            hint:SetText(compact and text.compactHelp or text.help)
        end
    end

    local function layoutToolbar(width)
        local narrow = width < 860
        selector:SetWidth(narrow and width > 0 and math.max(90, math.min(152, width - 303)) or 152)
        local searchWidth
        if narrow then
            searchWidth = width > 0 and math.max(96, math.min(260, width - 284)) or 150
        else
            searchWidth = math.max(120, math.min(220, width - 739))
        end
        searchBox:SetWidth(searchWidth)
        searchResults:SetWidth(math.max(250, searchWidth))
        if compact == narrow then
            return
        end
        compact = narrow
        updateHintText()
        toolbar:SetHeight(narrow and 64 or 37)
        zoomOut:ClearAllPoints()
        zoomOut:SetPoint("TOPRIGHT", toolbar, "TOPRIGHT", -10, narrow and -34 or -7)
        locate:ClearAllPoints()
        mode2D:ClearAllPoints()
        mode3D:ClearAllPoints()
        layers:ClearAllPoints()
        objects:ClearAllPoints()
        graphicsOptions:ClearAllPoints()
        searchBox:ClearAllPoints()
        if narrow then
            mode2D:SetPoint("LEFT", selector, "RIGHT", 6, 0)
            mode3D:SetPoint("LEFT", mode2D, "RIGHT", 2, 0)
            locate:SetPoint("TOPLEFT", toolbar, "TOPLEFT", 10, -34)
            searchBox:SetPoint("LEFT", locate, "RIGHT", 6, 0)
            layers:SetPoint("TOPRIGHT", toolbar, "TOPRIGHT", -10, -7)
            objects:SetPoint("RIGHT", layers, "LEFT", -5, 0)
            graphicsOptions:SetPoint("RIGHT", objects, "LEFT", -5, 0)
        else
            mode2D:SetPoint("LEFT", selector, "RIGHT", 6, 0)
            mode3D:SetPoint("LEFT", mode2D, "RIGHT", 2, 0)
            layers:SetPoint("LEFT", mode3D, "RIGHT", 6, 0)
            objects:SetPoint("LEFT", layers, "RIGHT", 5, 0)
            graphicsOptions:SetPoint("LEFT", objects, "RIGHT", 5, 0)
            searchBox:SetPoint("LEFT", graphicsOptions, "RIGHT", 8, 0)
            locate:SetPoint("RIGHT", reset, "LEFT", -6, 0)
        end
        if coordsText and hint then
            coordsText:ClearAllPoints()
            hint:ClearAllPoints()
            if narrow then
                coordsText:SetPoint("BOTTOMLEFT", coordsText:GetParent(), "BOTTOMLEFT", 10, 6)
                coordsText:SetPoint("BOTTOMRIGHT", coordsText:GetParent(), "BOTTOMRIGHT", -10, 6)
                coordsText:SetJustifyH("CENTER")
                hint:Hide()
            else
                coordsText:SetPoint("BOTTOMLEFT", coordsText:GetParent(), "BOTTOMLEFT", 10, 6)
                coordsText:SetJustifyH("LEFT")
                hint:SetPoint("BOTTOMRIGHT", hint:GetParent(), "BOTTOMRIGHT", -10, 6)
                hint:SetJustifyH("RIGHT")
                hint:Show()
            end
        end
    end

    local footer = CreateFrame("Frame", nil, overlay)
    footer:SetPoint("BOTTOMLEFT")
    footer:SetPoint("BOTTOMRIGHT")
    footer:SetHeight(28)
    parchmentBackground(footer, 0.092, 0.070, 0.048)
    navigationTrim(footer, true)
    coordsText = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    coordsText:SetPoint("BOTTOMLEFT", footer, "BOTTOMLEFT", 10, 6)
    coordsText:SetJustifyH("LEFT")
    coordsText:SetTextColor(0.95, 0.84, 0.56)
    coordsText:SetText("")
    hint = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("BOTTOMRIGHT", footer, "BOTTOMRIGHT", -10, 6)
    hint:SetJustifyH("RIGHT")
    hint:SetTextColor(0.80, 0.74, 0.62)
    local status = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("TOPLEFT", footer, "TOPLEFT", 10, -6)
    status:SetPoint("TOPRIGHT", footer, "TOPRIGHT", -10, -6)
    status:SetTextColor(0.97, 0.77, 0.41)
    status:SetJustifyH("CENTER")
    status:Hide()

    viewer = addon.CreateViewer(overlay)
    viewer:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT")
    viewer:SetPoint("BOTTOMRIGHT", footer, "TOPRIGHT")
    if searchResults.SetFrameLevel then
        local baseLevel = viewer.overlayLevel
            or math.max(toolbar:GetFrameLevel() + 20, overlay:GetFrameLevel() + 25)
        searchResults:SetFrameLevel(baseLevel + 20)
    end
    layoutToolbar(overlay:GetWidth())

    local function syncViewModeButtons()
        local mode = viewer.GetViewMode and viewer:GetViewMode() or "3d"
        setButtonActive(mode2D, mode == "2d")
        setButtonActive(mode3D, mode == "3d")
        updateHintText()
    end

    local function applyViewMode(mode, persist)
        if viewer.SetViewMode then
            viewer:SetViewMode(mode)
        end
        if persist then
            if type(WorldTerrainSettings) ~= "table" then
                WorldTerrainSettings = {}
            end
            WorldTerrainSettings.viewMode = mode == "2d" and "2d" or "3d"
        end
        syncViewModeButtons()
    end

    viewer.OnViewModeChanged = function(_, mode)
        if type(WorldTerrainSettings) ~= "table" then
            WorldTerrainSettings = {}
        end
        WorldTerrainSettings.viewMode = mode
        syncViewModeButtons()
    end

    viewer.GetCompassTooltip = function()
        local yaw, pitch = viewer:GetCameraOrientation()
        local deg = yaw and math.floor(((-math.deg(yaw)) % 360 + 360) % 360 + 0.5) or 0
        local modeLabel = viewer.GetViewMode and viewer:GetViewMode() == "2d" and "2D" or "3D"
        return text.compassTip:format(modeLabel, deg)
    end

    mode2D:SetScript("OnClick", function()
        applyViewMode("2d", true)
    end)
    mode3D:SetScript("OnClick", function()
        applyViewMode("3d", true)
    end)
    applyViewMode(savedViewMode(), false)

    local function updateHighDetail()
        if viewer.SetHighDetail then
            viewer:SetHighDetail(highDetailEnabled())
        end
    end
    updateHighDetail()

    local function updateSceneryOptions()
        if viewer.SetSceneryOptions then
            -- The viewer marks itself dirty, so the 3D view rebuilds at once.
            viewer:SetSceneryOptions({
                amount = savedObjectAmount(),
                priority = savedBuildingPriority(),
                stumps = vegetationStumpsEnabled(),
            })
        end
    end
    updateSceneryOptions()

    local function saveSceneryOption(key, value)
        if type(WorldTerrainSettings) ~= "table" then
            WorldTerrainSettings = {}
        end
        WorldTerrainSettings[key] = value
        updateSceneryOptions()
    end

    -- The menu only changes addon state and the addon's own frames, so it
    -- calls no protected API and stays usable in combat, like Layers.
    if viewer.SetSceneryOptions then
        graphicsOptions:SetScript("OnClick", function(self)
            MenuUtil.CreateContextMenu(self, function(_, menu)
                local labels = text.graphics
                if menu.CreateTitle then menu:CreateTitle(labels.amount) end
                for _, key in ipairs(SCENERY_AMOUNTS) do
                    menu:CreateRadio(labels.amounts[key], function(candidate)
                        return savedObjectAmount() == candidate
                    end, function(candidate)
                        saveSceneryOption("objectAmount", candidate)
                    end, key)
                end
                if menu.CreateDivider then menu:CreateDivider() end
                if menu.CreateTitle then menu:CreateTitle(labels.priority) end
                for _, key in ipairs(BUILDING_PRIORITIES) do
                    menu:CreateRadio(labels.priorities[key], function(candidate)
                        return savedBuildingPriority() == candidate
                    end, function(candidate)
                        saveSceneryOption("buildingPriority", candidate)
                    end, key)
                end
                if menu.CreateDivider then menu:CreateDivider() end
                if menu.CreateTitle then menu:CreateTitle(labels.vegetation) end
                menu:CreateCheckbox(labels.stumps, vegetationStumpsEnabled, function()
                    saveSceneryOption("vegetationStumps", not vegetationStumpsEnabled())
                end, "vegetationStumps")
            end)
        end)
    else
        graphicsOptions:Hide()
    end

    local function updateMapStyle()
        if viewer.SetMapStyle then
            viewer:SetMapStyle(paintedMapEnabled() and "auto" or "satellite")
        end
    end
    updateMapStyle()

    -- OpenMap-style floating top-center active zone & level banner.
    local zoneBanner = CreateFrame("Frame", "WorldTerrainZoneBanner", viewer)
    zoneBanner:SetPoint("TOP", viewer, "TOP", 0, -8)
    zoneBanner:SetSize(220, 22)
    if zoneBanner.SetFrameLevel and viewer.GetFrameLevel then
        zoneBanner:SetFrameLevel(viewer.overlayLevel or viewer:GetFrameLevel() + 14)
    end
    local zoneBannerBg = zoneBanner:CreateTexture(nil, "BACKGROUND")
    zoneBannerBg:SetAllPoints()
    zoneBannerBg:SetColorTexture(0.05, 0.04, 0.03, 0.68)
    local zoneBannerText = zoneBanner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    zoneBannerText:SetPoint("CENTER", zoneBanner, "CENTER", 0, 0)
    zoneBannerText:SetShadowColor(0, 0, 0, 1)
    zoneBannerText:SetShadowOffset(1, -1)
    zoneBannerText:SetTextColor(1.00, 0.90, 0.62)
    zoneBanner:Hide()

    local function updateObjects()
        if viewer.SetObjectsEnabled then
            local enabled = objectsEnabled()
            viewer:SetObjectsEnabled(enabled)
            objects:SetText(enabled and text.objectsOn or text.objectsOff)
            setButtonActive(objects, enabled)
        end
    end
    if viewer.SetObjectsEnabled then
        local function objectsTooltip()
            return objectsEnabled() and text.objectsTipOn or text.objectsTipOff
        end
        setTooltip(objects, objectsTooltip)
        objects:SetScript("OnClick", function(self)
            if type(WorldTerrainSettings) ~= "table" then
                WorldTerrainSettings = {}
            end
            WorldTerrainSettings.objects = not objectsEnabled()
            updateObjects()
            if GameTooltip:IsOwned(self) then
                GameTooltip:SetText(objectsTooltip(), 1, 0.94, 0.82, 1, true)
            end
        end)
    else
        objects:Hide()
    end

    local routeOverlay = addon.CreateRouteOverlay and addon.CreateRouteOverlay(viewer)
    local zoneCard = addon.CreateZoneCard and addon.CreateZoneCard(viewer:GetAnnotationLayer(), viewer)

    local hideZoneLabels
    local pinLayer
    for _, region in ipairs(regions) do
        if region.zones and #region.zones > 0 then
            hideZoneLabels = attachZoneLabels(viewer, function() return activeRegion end, function(...)
                return pinLayer and pinLayer:Intersects(...)
            end)
            break
        end
    end
    if addon.CreatePinLayer then
        -- Avoid flooding capital cities with generic observed NPC speech bubbles by default;
        -- users can still enable "Observed NPCs" in Layers while Questie City Services stay clean.
        if type(WorldTerrainSettings) ~= "table" then
            WorldTerrainSettings = {}
        end
        if type(WorldTerrainSettings.layers) ~= "table" then
            WorldTerrainSettings.layers = {}
        end
        if WorldTerrainSettings.layers.npcs == nil then
            WorldTerrainSettings.layers.npcs = false
        end
        pinLayer = addon.CreatePinLayer(viewer, pinGridPosition, text)
        local drawLabels = viewer.OnViewChanged
        function viewer:OnViewChanged()
            if routeOverlay then
                routeOverlay:Draw()
            end
            pinLayer:Draw()
            if drawLabels then
                drawLabels(self)
            end
        end
        local function isAllFactions()
            return type(WorldTerrainSettings) == "table" and WorldTerrainSettings.showAllFactions == true
        end
        local function toggleAllFactions()
            if type(WorldTerrainSettings) ~= "table" then
                WorldTerrainSettings = {}
            end
            WorldTerrainSettings.showAllFactions = not isAllFactions()
            addon.InvalidatePins()
            if viewer.OnViewChanged then
                viewer:OnViewChanged()
            end
        end
        local function toggleHighDetail()
            if type(WorldTerrainSettings) ~= "table" then
                WorldTerrainSettings = {}
            end
            WorldTerrainSettings.highDetail = not highDetailEnabled()
            updateHighDetail()
        end
        local function togglePaintedMap()
            if type(WorldTerrainSettings) ~= "table" then
                WorldTerrainSettings = {}
            end
            WorldTerrainSettings.paintedMap = not paintedMapEnabled()
            updateMapStyle()
        end
        local function toggleWithRedraw(key)
            addon.TogglePinLayer(key)
            if key == "zoneCard" and zoneCard and not addon.IsPinLayerEnabled("zoneCard") then
                zoneCard:Clear()
            end
            if viewer.OnViewChanged then
                viewer:OnViewChanged()
            end
        end
        layers:SetScript("OnClick", function(self)
            MenuUtil.CreateContextMenu(self, function(_, menu)
                if menu.CreateTitle then
                    menu:CreateTitle(text.layerSections.adventure)
                end
                for _, key in ipairs({ "quests", "services", "npcs", "npcModels", "guides" }) do
                    if key ~= "npcModels" or pinLayer.hasNPCModels then
                        menu:CreateCheckbox(text.filters[key], addon.IsPinLayerEnabled, toggleWithRedraw, key)
                    end
                end
                if addon.zoneData then
                    if menu.CreateDivider then menu:CreateDivider() end
                    if menu.CreateTitle then menu:CreateTitle(text.layerSections.world) end
                    for _, key in ipairs({ "dungeons", "flights", "transports", "routes", "caves" }) do
                        menu:CreateCheckbox(text.filters[key], addon.IsPinLayerEnabled, toggleWithRedraw, key)
                    end
                end
                if menu.CreateDivider then menu:CreateDivider() end
                if menu.CreateTitle then menu:CreateTitle(text.layerSections.map) end
                if viewer.SetMapStyle then
                    menu:CreateCheckbox(text.filters.paintedMap, paintedMapEnabled, togglePaintedMap)
                end
                if viewer.SetHighDetail then
                    menu:CreateCheckbox(text.filters.highDetail, highDetailEnabled, toggleHighDetail)
                end
                if addon.cityViews and viewer.Redraw then
                    menu:CreateCheckbox(text.filters.cityViews, addon.IsPinLayerEnabled, function(key)
                        addon.TogglePinLayer(key)
                        viewer:Redraw()
                    end, "cityViews")
                end
                for _, key in ipairs({ "zoneLevels", "labels", "zoneCard" }) do
                    if key ~= "zoneCard" or zoneCard then
                        menu:CreateCheckbox(text.filters[key], addon.IsPinLayerEnabled, toggleWithRedraw, key)
                    end
                end
                if addon.zoneData then
                    menu:CreateCheckbox(text.filters.allFactions, isAllFactions, toggleAllFactions)
                end
                if #pinLayer.unknown > 0 then
                    menu:CreateDivider()
                    menu:CreateTitle(text.pinUnavailable)
                    for index = 1, math.min(#pinLayer.unknown, 6) do
                        menu:CreateTitle(pinLayer.unknown[index])
                    end
                    if #pinLayer.unknown > 6 then
                        menu:CreateTitle(text.pinMore:format(#pinLayer.unknown - 6))
                    end
                elseif (pinLayer.visibleCount or 0) == 0 then
                    menu:CreateDivider()
                    menu:CreateTitle(text.pinEmpty)
                end
            end)
        end)
    else
        layers:Hide()
    end
    local emptyTitle = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    emptyTitle:SetPoint("CENTER", viewer, "CENTER", 0, 10)
    emptyTitle:SetText(text.title)
    local emptyMessage = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    emptyMessage:SetPoint("TOP", emptyTitle, "BOTTOM", 0, -10)
    emptyMessage:SetText(text.empty)

    local function formatPointCoords(region, gridX, gridY, zoneMapID)
        local ZoneInfo = addon.ZoneInfo
        if ZoneInfo and zoneMapID and isNumber(region.continentID) and CreateVector2D then
            local north, west = ZoneInfo.GridToWorld(region, gridX, gridY)
            if north then
                local zx, zy = onMap(zoneMapID, region.continentID, CreateVector2D(north, west))
                if zx then
                    return zx * 100, zy * 100
                end
            end
        end
        return gridX * 100, gridY * 100
    end

    local hover = { age = 0 }
    local lastCoordsText = ""
    local lastBannerText
    local function updateTelemetry(elapsed)
        if not activeRegion or not overlay:IsShown() then
            return
        end
        local ZoneInfo = addon.ZoneInfo
        local playerText
        if markedRegion and markedRegion == activeRegion and markedX and markedY then
            local px, py = playerMapX, playerMapY
            if not px then
                px, py = markedX * 100, markedY * 100
            end
            playerText = text.playerCoord:format(px, py)
        end

        local gx, gy
        if viewer.GetCursorMapPoint then
            gx, gy = viewer:GetCursorMapPoint()
        end
        local hasCursor = gx ~= nil and gy ~= nil
        if not hasCursor and ZoneInfo and viewer.GetViewCenter then
            gx, gy = viewer:GetViewCenter()
        end
        hover.age = hover.age + (elapsed or 0)
        local recheck = hover.age >= TELEMETRY_RECHECK_SECONDS or hover.zoneInfo ~= ZoneInfo
        -- Native map metadata can arrive after the initial lookup.
        if recheck or hover.region ~= activeRegion or hover.x ~= gx or hover.y ~= gy
            or hover.hasCursor ~= hasCursor then
            hover.region, hover.zoneInfo = activeRegion, ZoneInfo
            hover.x, hover.y, hover.hasCursor, hover.age = gx, gy, hasCursor, 0
            hover.zoneID, hover.zoneName, hover.cursorText = nil, nil, nil
            if ZoneInfo and gx and gy then
                hover.zoneID, hover.zoneName = ZoneInfo.FindZoneAtPoint(activeRegion, gx, gy, pinGridPosition)
            end
            if hasCursor then
                local cx, cy = formatPointCoords(activeRegion, gx, gy, hover.zoneID)
                if hover.zoneName and hover.zoneName ~= "" then
                    hover.cursorText = text.cursorZoneCoord:format(cx, cy, hover.zoneName)
                else
                    hover.cursorText = text.cursorCoord:format(cx, cy)
                end
            end
        end

        local coords = playerText and hover.cursorText and (playerText .. "   |   " .. hover.cursorText)
            or playerText or hover.cursorText or ""
        if coords ~= lastCoordsText then
            coordsText:SetText(coords)
            lastCoordsText = coords
        end

        local level = hover.zoneID and ZoneInfo.GetPlayerLevel()
        if recheck or hover.zoneID ~= hover.bannerZoneID or hover.zoneName ~= hover.bannerZoneName
            or level ~= hover.bannerLevel then
            hover.bannerZoneID, hover.bannerZoneName, hover.bannerLevel = hover.zoneID, hover.zoneName, level
            hover.banner = nil
            local info = mapInfo(hover.zoneID)
            local label = (info and plain(info.name) and type(info.name) == "string" and info.name ~= "" and info.name)
                or hover.zoneName
            if hover.zoneID and label and label ~= "" then
                local meta = ZoneInfo.GetZoneMeta(hover.zoneID)
                hover.banner = label
                if meta and not meta.city and meta.min and meta.max then
                    local lstr, lr, lg, lb = ZoneInfo.FormatLevelRange(meta.min, meta.max, level)
                    if lstr then
                        local hex = ("|cff%02x%02x%02x"):format(math.floor(lr * 255 + 0.5), math.floor(lg * 255 + 0.5), math.floor(lb * 255 + 0.5))
                        hover.banner = label .. " " .. hex .. "(" .. lstr .. ")|r"
                    end
                end
            end
        end
        if hover.banner ~= lastBannerText then
            if hover.banner then
                zoneBannerText:SetText(hover.banner)
                zoneBanner:SetWidth(math.max(120, (zoneBannerText:GetStringWidth() or 120) + 24))
                zoneBanner:Show()
            else
                zoneBanner:Hide()
            end
            lastBannerText = hover.banner
        end

        if zoneCard then
            local cardEnabled = not addon.IsPinLayerEnabled or addon.IsPinLayerEnabled("zoneCard")
            if cardEnabled and hover.zoneID then
                zoneCard:SetZone(activeRegion, hover.zoneID, pinGridPosition)
            elseif not cardEnabled then
                zoneCard:Clear()
            end
        end
    end

    local locateEnabled
    local function updateMarker()
        local mapID, position = readPlayerMapPosition()
        local region, x, y = playerPosition(regions, mapID, position)
        local facing = GetPlayerFacing and GetPlayerFacing()
        if not isNumber(facing) then
            facing = nil
        end
        playerMapX, playerMapY = nil, nil
        if plain(position) and position and position.GetXY then
            local px, py = position:GetXY()
            if isNumber(px) and isNumber(py) then
                playerMapX, playerMapY = px * 100, py * 100
            end
        end
        if region ~= markedRegion or x ~= markedX or y ~= markedY or facing ~= markedFacing then
            markedRegion, markedX, markedY, markedFacing = region, x, y, facing
            if region and region == activeRegion then
                viewer:SetMarker(x, y, facing)
            else
                viewer:SetMarker()
            end
        end
        local enabled = region ~= nil
        if enabled ~= locateEnabled then
            locate:SetEnabled(enabled)
            locateEnabled = enabled
        end
    end

    local function showRegion(region, x, y, span)
        if region ~= activeRegion and hideZoneLabels then
            hideZoneLabels()
        end
        activeRegion = region
        selector:SetText(region.title)
        status:Hide()
        footer:SetHeight(28)
        viewer:SetTerrain(region.key, x, y, span)
        if routeOverlay then
            routeOverlay:SetRegion(region)
        end
        if zoneCard then
            zoneCard:SetRegion(region)
        end
        if pinLayer then
            pinLayer:SetRegion(region, lastMapID)
        end
        if markedRegion == region then
            viewer:SetMarker(markedX, markedY, markedFacing)
        else
            viewer:SetMarker()
        end
        updateTelemetry()
    end

    local staticSearchCatalog
    local function closeSearchDropdown(clearFocus)
        searchResults:Hide()
        if clearFocus and searchBox.ClearFocus then
            searchBox:ClearFocus()
        end
    end

    onSelectSearchResult = function(entry)
        if not entry or not entry.region then
            return
        end
        closeSearchDropdown(true)
        if entry.region ~= activeRegion then
            showRegion(entry.region, entry.x, entry.y, entry.span)
            chosenRegion = true
        else
            local focused = viewer.FocusMapPoint and viewer:FocusMapPoint(entry.x, entry.y, entry.span)
            if not focused then
                showRegion(entry.region, entry.x, entry.y, entry.span)
            elseif viewer.OnViewChanged then
                viewer:OnViewChanged()
            end
        end
        if entry.mapID and zoneCard and (not addon.IsPinLayerEnabled or addon.IsPinLayerEnabled("zoneCard")) then
            zoneCard:SetZone(activeRegion, entry.mapID, pinGridPosition)
        end
        updateTelemetry()
    end

    local function refreshSearchResults()
        local raw = searchBox:GetText() or ""
        local hasText = raw ~= ""
        searchPlaceholder:SetShown(not hasText)
        searchClear:SetShown(hasText)
        local query = normalizeSearch(raw)
        if query == "" then
            currentMatches = {}
            searchResults:Hide()
            return
        end
        if not staticSearchCatalog then
            staticSearchCatalog = buildSearchCatalog(regions)
        end
        local scored = {}
        local seenActive = {}
        for _, entry in ipairs(staticSearchCatalog) do
            local score = scoreSearchEntry(entry, query, activeRegion)
            if score > 0 then
                scored[#scored + 1] = { entry = entry, score = score }
                if activeRegion and entry.region == activeRegion then
                    seenActive[entry.kind .. ":" .. entry.normName] = true
                end
            end
        end
        if pinLayer and activeRegion and type(pinLayer.pins) == "table" then
            for _, pin in ipairs(pinLayer.pins) do
                if type(pin.label) == "string" and pin.label ~= "" and isNumber(pin.x) and isNumber(pin.y) then
                    local normLabel = normalizeSearch(pin.label)
                    if not seenActive[pin.kind .. ":" .. normLabel] then
                        local pinSpan = pin.focusSpan
                            or (pin.kind == "service" and 0.32)
                            or (pin.kind == "npc" and 0.24)
                            or ((pin.kind == "quest" or pin.kind == "start" or pin.kind == "end") and 0.48)
                            or (pin.kind == "cave" and 0.85)
                            or 1.4
                        local extraKw = (pin.description or "") .. " " .. (pin.serviceType or "")
                        if pin.kind == "service" then
                            extraKw = extraKw .. " " .. inferServiceKeywords(pin)
                        elseif text.pinKinds and text.pinKinds[pin.kind] then
                            extraKw = extraKw .. " " .. text.pinKinds[pin.kind]
                        end
                        local kindLabel = (pin.kind == "service" and pin.description and pin.description ~= "" and pin.description)
                            or (text.searchKinds and text.searchKinds[pin.kind]) or pin.kind
                        local entry = makeSearchEntry(pin.label, pin.kind, activeRegion, pin.x, pin.y, pinSpan, {
                            kindLabel = kindLabel,
                            keywords = extraKw,
                        })
                        if entry then
                            local score = scoreSearchEntry(entry, query, activeRegion)
                            if score > 0 then
                                scored[#scored + 1] = { entry = entry, score = score }
                                seenActive[pin.kind .. ":" .. normLabel] = true
                            end
                        end
                    end
                end
            end
        end
        table.sort(scored, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return a.entry.name < b.entry.name
        end)
        currentMatches = {}
        local count = math.min(#scored, MAX_SEARCH_RESULTS)
        for index = 1, MAX_SEARCH_RESULTS do
            local row = searchRows[index]
            if index <= count then
                local entry = scored[index].entry
                currentMatches[index] = entry
                row.entry = entry
                row.titleText:SetText(entry.name)
                local tagText = entry.kindLabel
                if entry.region and entry.region ~= activeRegion and entry.region.title then
                    tagText = tagText .. " · " .. entry.region.title
                end
                row.tagText:SetText(tagText)
                row:Show()
            else
                row.entry = nil
                row:Hide()
            end
        end
        if count > 0 then
            searchResults:SetHeight(6 + count * 22)
            searchResults:Show()
        else
            searchResults:Hide()
        end
    end

    searchBox:SetScript("OnTextChanged", function()
        refreshSearchResults()
    end)
    searchBox:SetScript("OnEditFocusGained", function()
        if (searchBox:GetText() or "") ~= "" then
            refreshSearchResults()
        end
    end)
    searchBox:SetScript("OnEscapePressed", function()
        closeSearchDropdown(true)
    end)
    searchBox:SetScript("OnEnterPressed", function()
        if currentMatches[1] then
            onSelectSearchResult(currentMatches[1])
        else
            closeSearchDropdown(true)
        end
    end)
    searchClear:SetScript("OnClick", function()
        searchBox:SetText("")
        -- OnTextChanged arrives after this handler returns; refresh now so the
        -- clear button and placeholder update in the same frame.
        refreshSearchResults()
        closeSearchDropdown(true)
    end)

    local function openSelectedMap(mapID, opening)
        lastMapID = isNumber(mapID) and mapID or nil
        local region, x, y, span = selectedMapView(regions, lastMapID)
        if region then
            showRegion(region, x, y, span)
        elseif defaultRegion then
            if opening or not activeRegion then
                showRegion(playerPosition(regions, readPlayerMapPosition()) or activeRegion or defaultRegion)
            end
            local message = isWorldOverview(lastMapID) and text.world or text.missing
            status:SetText(message:format(activeRegion.title))
            status:Show()
            footer:SetHeight(44)
            if pinLayer then
                pinLayer:SetRegion(activeRegion, lastMapID)
            end
        end
        if viewer.GetViewCenter then
            firstX, firstY = viewer:GetViewCenter()
            firstSpan = viewer:GetViewSpan()
        end
        chosenRegion = false
    end

    local function show2D(transfer)
        closeSearchDropdown(true)
        overlay:Hide()
        toggle:SetText("3D")
        markedRegion, markedX, markedY, markedFacing = nil, nil, nil, nil
        viewer:SetMarker()
        if routeOverlay then
            routeOverlay:Clear()
        end
        if zoneCard then
            zoneCard:Clear()
        end
        zoneBanner:Hide()
        hover.region, lastBannerText = nil, nil
        if pinLayer then
            pinLayer:Clear()
        end
        if transfer and viewer.GetViewCenter then
            local x, y = viewer:GetViewCenter()
            local span = viewer:GetViewSpan()
            if chosenRegion or (firstX and x and (math.abs(x - firstX) > 0.0001
                or math.abs(y - firstY) > 0.0001 or math.abs(span - firstSpan) > 0.01)) then
                returnToNativeMap(map, canvas, activeRegion, x, y, span, chosenRegion)
            end
        end
    end

    local function ensureDefaultLayers()
        if type(WorldTerrainSettings) ~= "table" then
            WorldTerrainSettings = {}
        end
        if type(WorldTerrainSettings.layers) ~= "table" then
            WorldTerrainSettings.layers = {}
        end
        if WorldTerrainSettings.layers.npcs == nil then
            WorldTerrainSettings.layers.npcs = false
        end
    end

    toggle:SetScript("OnClick", function()
        if overlay:IsShown() then
            show2D(true)
        else
            ensureDefaultLayers()
            applyViewMode(savedViewMode(), false)
            updateHighDetail()
            updateMapStyle()
            updateObjects()
            openSelectedMap(map:GetMapID(), true)
            overlay:Show()
            toggle:SetText("2D")
            updateMarker()
            updateTelemetry()
        end
        if GameTooltip:IsOwned(toggle) then
            GameTooltip:SetText(overlay:IsShown() and text.hide or text.show)
        end
    end)
    selector:SetScript("OnClick", function(self)
        MenuUtil.CreateContextMenu(self, function(_, rootDescription)
            local extras
            for _, region in ipairs(regions) do
                local menu = rootDescription
                if not region.uiMapID then
                    if not extras then
                        extras = rootDescription:CreateButton(text.extraRegions)
                    end
                    menu = extras
                end
                menu:CreateRadio(region.title, function(candidate)
                    return activeRegion == candidate
                end, function(candidate)
                    showRegion(candidate)
                    chosenRegion = true
                end, region)
            end
        end)
    end)
    zoomIn:SetScript("OnClick", function()
        viewer:Zoom(1.3)
    end)
    zoomOut:SetScript("OnClick", function()
        viewer:Zoom(1 / 1.3)
    end)
    reset:SetScript("OnClick", function()
        viewer:ResetView()
    end)
    locate:SetScript("OnClick", function()
        local region, x, y = playerPosition(regions, readPlayerMapPosition())
        if region then
            markedRegion, markedX, markedY = region, x, y
            showRegion(region, x, y, 4)
            chosenRegion = true
        end
    end)
    overlay:SetScript("OnUpdate", function(_, elapsed)
        if pinLayer then
            pinLayer:Update(elapsed)
        end
        refreshElapsed = refreshElapsed + elapsed
        if refreshElapsed >= PLAYER_REFRESH_SECONDS then
            refreshElapsed = 0
            updateMarker()
        end
        hoverElapsed = hoverElapsed + elapsed
        if hoverElapsed >= TELEMETRY_REFRESH_SECONDS then
            updateTelemetry(hoverElapsed)
            hoverElapsed = 0
        end
    end)
    overlay:SetScript("OnSizeChanged", function(_, width)
        layoutToolbar(width)
    end)
    if #regions == 0 then
        viewer:Hide()
        toolbar:Hide()
        footer:Hide()
        overlay:SetScript("OnUpdate", nil)
    else
        local hasAlternatives = #regions > 1
        selector:SetEnabled(hasAlternatives)
        emptyTitle:Hide()
        emptyMessage:Hide()
    end

    map:HookScript("OnHide", function()
        show2D()
    end)
    hooksecurefunc(map, "OnMapChanged", function()
        if overlay:IsShown() then
            local mapID = map:GetMapID()
            if not isNumber(mapID) or mapID ~= lastMapID then
                openSelectedMap(mapID)
            end
        end
    end)
end

local events = CreateFrame("Frame")
local function attach()
    if combatLocked() then
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    events:UnregisterEvent("PLAYER_REGEN_ENABLED")
    local map = WorldMapFrame
    if not map or not map.ScrollContainer then
        return
    end
    installOnMap(map, map.BorderFrame or map, map.ScrollContainer)
    events:UnregisterAllEvents()
end
events:SetScript("OnEvent", function(_, event, loadedAddon)
    if event ~= "ADDON_LOADED" or loadedAddon == "Blizzard_WorldMap" then
        attach()
    end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
attach()
