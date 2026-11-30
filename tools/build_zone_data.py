"""Build WorldTerrain/ZoneData.lua from zones.csv and OpenMap Forever MIT data tables.

The generated Lua table is 100% self-contained inside WorldTerrain and supplies:
- Zone level ranges, territory faction classifications, and city flags
- Dungeon and raid entrances, wing level ranges, and ordered boss lists
- Flight master nodes and simplified flight network arcs
- Boat, zeppelin, and airship docks and sailing routes
- Deduplicated cave and mine entrances
- Sea and regional geographic labels

Source zone metadata tables from openmap-world/openmap are licensed under the
MIT License (see WorldTerrain/ZONE_DATA_NOTICE.txt). No third-party textures or
Blizzard artwork are imported by this script.
"""
import argparse
import csv
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ZONES_CSV = ROOT / "tools" / "zones.csv"
DEFAULT_OUTPUT = ROOT / "WorldTerrain" / "ZoneData.lua"

# Classic / Forever territory classifications by uiMapID.
TERRITORIES = {
    # Eastern Kingdoms
    1416: "contested",  # Alterac Mountains
    1417: "contested",  # Arathi Highlands
    1418: "contested",  # Badlands
    1419: "contested",  # Blasted Lands
    1420: "horde",      # Tirisfal Glades
    1421: "horde",      # Silverpine Forest
    1422: "contested",  # Western Plaguelands
    1423: "contested",  # Eastern Plaguelands
    1424: "contested",  # Hillsbrad Foothills
    1425: "contested",  # The Hinterlands
    1426: "alliance",   # Dun Morogh
    1427: "contested",  # Searing Gorge
    1428: "contested",  # Burning Steppes
    1429: "alliance",   # Elwynn Forest
    1430: "contested",  # Deadwind Pass
    1431: "contested",  # Duskwood
    1432: "alliance",   # Loch Modan
    1433: "contested",  # Redridge Mountains
    1434: "contested",  # Stranglethorn Vale
    1435: "contested",  # Swamp of Sorrows
    1436: "alliance",   # Westfall
    1437: "contested",  # Wetlands
    1453: "alliance",   # Stormwind City
    1455: "alliance",   # Ironforge
    1458: "horde",      # Undercity
    2548: "contested",  # Riverglades (Forever)
    # Kalimdor
    1411: "horde",      # Durotar
    1412: "horde",      # Mulgore
    1413: "horde",      # The Barrens
    1438: "alliance",   # Teldrassil
    1439: "alliance",   # Darkshore
    1440: "contested",  # Ashenvale
    1441: "contested",  # Thousand Needles
    1442: "contested",  # Stonetalon Mountains
    1443: "contested",  # Desolace
    1444: "contested",  # Feralas
    1445: "contested",  # Dustwallow Marsh
    1446: "contested",  # Tanaris
    1447: "contested",  # Azshara
    1448: "contested",  # Felwood
    1449: "contested",  # Un'Goro Crater
    1450: "sanctuary",  # Moonglade
    1451: "contested",  # Silithus
    1452: "contested",  # Winterspring
    1454: "horde",      # Orgrimmar
    1456: "horde",      # Thunder Bluff
    1457: "alliance",   # Darnassus
    2482: "contested",  # Mount Hyjal (Forever)
    2652: "contested",  # Shen'dralas (Forever)
    # Isles
    2521: "contested",  # Zephras Isle (Forever)
    2524: "horde",      # Darkspear Islands (Forever)
}

CITIES = {1453, 1454, 1455, 1456, 1457, 1458}

# Major sea labels in continent world yards (continentID, areaID, fallbackName, northYards, westYards).
SEA_LABELS = (
    (0, 214, "The Great Sea", -4200.0, 5600.0),
    (0, 308, "The Forbidding Sea", -3200.0, -7600.0),
    (1, 457, "The Veiled Sea", 3200.0, 6200.0),
    (1, 214, "The Great Sea", -1800.0, -7800.0),
)

_TOKEN_RE = re.compile(
    r"""
    --[^\n]*
    | "(?:\\.|[^"\\])*"
    | '(?:\\.|[^'\\])*'
    | -?(?:\d+\.\d+|\d+)
    | [A-Za-z_][A-Za-z0-9_]*
    | [\[\]{}=,]
    | \s+
    """,
    re.VERBOSE,
)


def parse_lua_table(source, var_name):
    """Parse a pure Lua table literal assigned to `<var_name> = { ... }`."""
    marker = f"{var_name}"
    start = source.find(marker)
    if start < 0:
        raise ValueError(f"Could not find {var_name} in Lua source")
    eq = source.find("=", start + len(marker))
    if eq < 0:
        raise ValueError(f"Missing '=' after {var_name}")
    tokens = []
    for match in _TOKEN_RE.finditer(source, eq + 1):
        tok = match.group(0)
        if tok[0].isspace() or tok.startswith("--"):
            continue
        tokens.append(tok)

    pos = 0

    def parse_value():
        nonlocal pos
        tok = tokens[pos]
        if tok == "{":
            return parse_table()
        pos += 1
        if tok[0] in "\"'":
            return bytes(tok[1:-1], "utf-8").decode("unicode_escape")
        if tok == "true":
            return True
        if tok == "false":
            return False
        if tok == "nil":
            return None
        if "." in tok:
            return float(tok)
        return int(tok)

    def parse_table():
        nonlocal pos
        assert tokens[pos] == "{"
        pos += 1
        array_items = []
        dict_items = {}
        while tokens[pos] != "}":
            if tokens[pos] == "[":
                pos += 1
                key = parse_value()
                assert tokens[pos] == "]"
                pos += 1
                assert tokens[pos] == "="
                pos += 1
                dict_items[key] = parse_value()
            elif pos + 1 < len(tokens) and tokens[pos + 1] == "=" and tokens[pos][0].isalpha():
                key = tokens[pos]
                pos += 2
                dict_items[key] = parse_value()
            else:
                array_items.append(parse_value())
            if tokens[pos] == ",":
                pos += 1
        pos += 1
        if dict_items and array_items:
            return {"_array": array_items, **dict_items}
        if dict_items:
            return dict_items
        return array_items

    return parse_value()


def simplify_polyline(points, max_points=6):
    """Reduce a flat [n1, w1, n2, w2, ...] list using Douglas-Peucker."""
    coords = [(points[i], points[i + 1]) for i in range(0, len(points) - 1, 2)]
    if len(coords) <= max_points:
        return [round(v) for p in coords for v in p]

    # Iteratively pick vertices with maximum perpendicular deviation until max_points.
    keep = {0, len(coords) - 1}
    while len(keep) < max_points:
        ordered = sorted(keep)
        best_idx, best_dist = None, -1.0
        for a, b in zip(ordered, ordered[1:]):
            if b - a <= 1:
                continue
            x1, y1 = coords[a]
            x2, y2 = coords[b]
            dx, dy = x2 - x1, y2 - y1
            denom = math.hypot(dx, dy)
            for idx in range(a + 1, b):
                px, py = coords[idx]
                if denom == 0:
                    dist = math.hypot(px - x1, py - y1)
                else:
                    dist = abs(dy * px - dx * py + x2 * y1 - y2 * x1) / denom
                if dist > best_dist:
                    best_dist = dist
                    best_idx = idx
        if best_idx is None:
            break
        keep.add(best_idx)
    return [round(v) for idx in sorted(keep) for v in coords[idx]]


def lua_str(value):
    escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def lua_num(value):
    if isinstance(value, int) or value == int(value):
        return str(int(value))
    return f"{value:.3f}".rstrip("0").rstrip(".")


def build_zone_data(openmap_dir, zones_csv=DEFAULT_ZONES_CSV, output=DEFAULT_OUTPUT, revision="unknown"):
    openmap_dir = Path(openmap_dir)
    levels = parse_lua_table((openmap_dir / "Levels.lua").read_text(encoding="utf-8"), "ns.MapLevels")
    places = parse_lua_table((openmap_dir / "Places.lua").read_text(encoding="utf-8"), "ns.MapPlaces")
    flights = parse_lua_table((openmap_dir / "FlightData.lua").read_text(encoding="utf-8"), "ns.MapFlights")
    caves_raw = parse_lua_table((openmap_dir / "Caves.lua").read_text(encoding="utf-8"), "ns.MapCaves")

    zones = {}
    with Path(zones_csv).open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            map_id = int(row["ui_map_id"])
            lvl = levels.get(map_id)
            zones[map_id] = {
                "continent": int(row["world_id"]),
                "name": row["name"],
                "north": float(row["north_yards"]),
                "west": float(row["west_yards"]),
                "min": lvl[0] if lvl else None,
                "max": lvl[1] if lvl else None,
                "territory": TERRITORIES.get(map_id, "contested"),
                "city": map_id in CITIES,
            }

    # Include Forever zones present in Levels.lua even if absent from zones.csv (e.g. Zephras Isle 2521).
    for map_id, lvl in levels.items():
        if map_id not in zones:
            zones[map_id] = {
                "continent": 2991 if map_id == 2521 else None,
                "name": "Zephras Isle" if map_id == 2521 else f"Map {map_id}",
                "north": None,
                "west": None,
                "min": lvl[0],
                "max": lvl[1],
                "territory": TERRITORIES.get(map_id, "contested"),
                "city": map_id in CITIES,
            }

    # Deduplicate multi-floor cave micro-maps into single entrance markers.
    caves = []
    seen_caves = []
    for cave_id in sorted(caves_raw.keys()):
        entry = caves_raw[cave_id]
        name, continent, min_n, min_w, max_n, max_w = entry[0], entry[1], entry[2], entry[3], entry[4], entry[5]
        north = (min_n + max_n) / 2.0
        west = (min_w + max_w) / 2.0
        duplicate = False
        for existing in seen_caves:
            if existing[0] == name and existing[1] == continent:
                if math.hypot(existing[2] - north, existing[3] - west) < 600.0:
                    duplicate = True
                    break
        if not duplicate:
            seen_caves.append((name, continent, north, west))
            caves.append({"name": name, "continent": continent, "north": round(north, 1), "west": round(west, 1)})

    # Deduplicate flight links as undirected edges with simplified intermediate points.
    flight_nodes = flights["nodes"]
    flight_links = []
    seen_links = set()
    for path in flights["paths"]:
        src, dst, _length, _cost, raw_pts = path[0], path[1], path[2], path[3], path[4]
        if src not in flight_nodes or dst not in flight_nodes:
            continue
        key = (min(src, dst), max(src, dst))
        if key in seen_links:
            continue
        seen_links.add(key)
        node_a, node_b = flight_nodes[src], flight_nodes[dst]
        if node_a[1] != node_b[1]:
            continue
        # Intersection of node factions determines who can fly the link (fallback to union).
        fac = (node_a[4] & node_b[4]) or (node_a[4] | node_b[4])
        flight_links.append({
            "from": src,
            "to": dst,
            "continent": node_a[1],
            "faction": fac,
            "points": simplify_polyline(raw_pts, max_points=6),
        })

    lines = [
        "-- Generated by tools/build_zone_data.py. Do not edit by hand.",
        f"-- OpenMap Forever MIT data revision: {revision}",
        "-- Attribution and MIT license: see WorldTerrain/ZONE_DATA_NOTICE.txt.",
        "local _, ns = ...",
        "",
        "ns.zoneData = {",
        "    zones = {",
    ]
    for map_id in sorted(zones.keys()):
        z = zones[map_id]
        parts = [f"territory = {lua_str(z['territory'])}"]
        if z["min"] is not None and z["max"] is not None:
            parts.append(f"min = {z['min']}, max = {z['max']}")
        if z["city"]:
            parts.append("city = true")
        if z["continent"] is not None:
            parts.append(f"continent = {z['continent']}")
        if z["north"] is not None and z["west"] is not None:
            parts.append(f"north = {lua_num(z['north'])}, west = {lua_num(z['west'])}")
        parts.append(f"name = {lua_str(z['name'])}")
        lines.append(f"        [{map_id}] = {{ {', '.join(parts)} }},")
    lines.append("    },")

    lines.append("    instances = {")
    for inst in places["instances"]:
        if isinstance(inst, dict):
            arr = inst["_array"]
            map_id = inst.get("map")
            continent, x, y, wings = arr[0], arr[1], arr[2], arr[3]
        else:
            map_id = None
            continent, x, y, wings = inst[0], inst[1], inst[2], inst[3]
        wing_strs = []
        for w in wings:
            w_id, w_name, w_raid, w_min, w_max = w[0], w[1], w[2], w[3], w[4]
            raid_str = "true" if w_raid else "false"
            wing_strs.append(
                f"{{ id = {w_id}, name = {lua_str(w_name)}, raid = {raid_str}, min = {w_min}, max = {w_max} }}"
            )
        if continent is not None:
            loc = f"continent = {continent}, north = {lua_num(x)}, west = {lua_num(y)}"
        else:
            loc = f"map = {map_id}, mx = {lua_num(x)}, my = {lua_num(y)}"
        lines.append(f"        {{ {loc}, wings = {{ {', '.join(wing_strs)} }} }},")
    lines.append("    },")

    lines.append("    bosses = {")
    for map_id in sorted(places["bosses"].keys()):
        boss_list = ", ".join(lua_str(b) for b in places["bosses"][map_id])
        lines.append(f"        [{map_id}] = {{ {boss_list} }},")
    lines.append("    },")

    lines.append("    flights = {")
    lines.append("        nodes = {")
    for node_id in sorted(flight_nodes.keys()):
        node = flight_nodes[node_id]
        name, continent, north, west, fac = node[0], node[1], node[2], node[3], node[4]
        extra = f", class = {lua_str(node[5])}" if len(node) > 5 and node[5] else ""
        lines.append(
            f"            [{node_id}] = {{ name = {lua_str(name)}, continent = {continent}, "
            f"north = {lua_num(north)}, west = {lua_num(west)}, faction = {fac}{extra} }},"
        )
    lines.append("        },")
    lines.append("        links = {")
    for link in flight_links:
        pts = ", ".join(str(v) for v in link["points"])
        lines.append(
            f"            {{ from = {link['from']}, to = {link['to']}, continent = {link['continent']}, "
            f"faction = {link['faction']}, points = {{ {pts} }} }},"
        )
    lines.append("        },")
    lines.append("    },")

    lines.append("    transports = {")
    for tr in places["transports"]:
        if isinstance(tr, dict):
            arr = tr["_array"]
            fac = tr.get("faction")
        else:
            arr = tr
            fac = None
        kind, route, c1, n1, w1, c2, n2, w2 = arr[0], arr[1], arr[2], arr[3], arr[4], arr[5], arr[6], arr[7]
        fac_str = f", faction = {lua_str(fac)}" if fac else ""
        lines.append(
            f"        {{ kind = {lua_str(kind)}, route = {lua_str(route)}, continent = {c1}, "
            f"north = {lua_num(n1)}, west = {lua_num(w1)}, toContinent = {c2}, "
            f"toNorth = {lua_num(n2)}, toWest = {lua_num(w2)}{fac_str} }},"
        )
    lines.append("    },")

    lines.append("    sailings = {")
    for sail in places["sailings"]:
        kind, route, pieces = sail[0], sail[1], sail[2]
        piece_strs = []
        for piece in pieces:
            cont, pts = piece[0], simplify_polyline(piece[1], max_points=8)
            piece_strs.append(f"{{ continent = {cont}, points = {{ {', '.join(str(v) for v in pts)} }} }}")
        lines.append(
            f"        {{ kind = {lua_str(kind)}, route = {lua_str(route)}, pieces = {{ {', '.join(piece_strs)} }} }},"
        )
    lines.append("    },")

    lines.append("    caves = {")
    for cave in caves:
        lines.append(
            f"        {{ name = {lua_str(cave['name'])}, continent = {cave['continent']}, "
            f"north = {lua_num(cave['north'])}, west = {lua_num(cave['west'])} }},"
        )
    lines.append("    },")

    lines.append("    seas = {")
    for cont, area_id, name, north, west in SEA_LABELS:
        lines.append(
            f"        {{ continent = {cont}, areaID = {area_id}, name = {lua_str(name)}, "
            f"north = {lua_num(north)}, west = {lua_num(west)} }},"
        )
    lines.append("    },")

    lines.append("}")
    lines.append("")

    output = Path(output)
    output.write_text("\n".join(lines), encoding="utf-8")
    return {
        "zones": len(zones),
        "instances": len(places["instances"]),
        "flight_nodes": len(flight_nodes),
        "flight_links": len(flight_links),
        "transports": len(places["transports"]),
        "caves": len(caves),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--openmap-data", type=Path, required=True, help="Directory with OpenMap Forever Lua tables")
    parser.add_argument("--zones", type=Path, default=DEFAULT_ZONES_CSV, help="Path to zones.csv")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="Output ZoneData.lua path")
    parser.add_argument("--revision", default="0c8c81273e454ae2a0079c9cdbe444fcf054d9c0", help="Source revision SHA")
    args = parser.parse_args()
    stats = build_zone_data(args.openmap_data, args.zones, args.output, args.revision)
    print("Built ZoneData.lua:", stats)
