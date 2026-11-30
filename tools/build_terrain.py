"""Build native Lua height tiles from the WDT and root ADTs of WoW Forever.

Caches from read_client.py are organized as <wdt file ID>/root.wdt and
<tileY * 64 + tileX>.adt. Run with Python 3 and NumPy on the build machine.
The addon itself has no external dependencies.
"""
import argparse
import csv
import hashlib
import struct
import tempfile
from pathlib import Path

import numpy as np

# Map.db2 and UiMapAssignment.db2 for the shipped client. These are the
# terrain-backed world spaces assigned to regular player-facing map canvases.
REGIONS = (
    ("Azeroth", "Eastern Kingdoms", 0, 1415, 775971),
    ("Kalimdor", "Kalimdor", 1, 1414, 782779),
    ("Zephras", "Zephras Isle", 2991, 2521, 7198644),
    ("Darkspear", "Darkspear Islands", 2997, 2524, 7251908),
    ("Alterac", "Alterac Valley", 30, 1459, 790112),
    ("Warsong", "Warsong Gulch", 489, 1460, 790291),
    ("Arathi", "Arathi Basin", 529, 1461, 790377),
    ("AzsharaCrater", "Azshara Crater", 37, None, 861092),
    ("ScarletPhase", "Eastern Plaguelands (Scarlet Raid Phase)", 2868, None, 6402491),
    ("Dalaran", "Dalaran City", 2980, None, 7090844),
    ("HyjalCrater", "Hyjal Crater", 2995, None, 7245741),
    ("WinterWarsong", "Warsong Gulch (Winter)", 2996, None, 7251896),
    ("Gilneas", "Battle for Gilneas", 3005, None, 7338374),
    ("Preserved", "Eastern Kingdoms Preserved", 3021, None, 7456538),
    ("Map3104", "nothing to see here", 3104, None, 7898491),
)
# Native language fallback for physical maps without a UiMap row.
SPANISH_TITLES = {37: 'Cráter de Azshara', 2868: 'Tierras de la Peste del Este (fase de la banda escarlata)', 2980: 'Ciudad de Dalaran', 2995: 'Cráter de Hyjal', 2996: 'Garganta Grito de Guerra (Invierno)', 3005: 'La Batalla por Gilneas', 3021: 'Reinos del Este Preservados', 3104: 'Nada Que Ver Aquí'}
SAMPLES = 65
HEIGHT_UNITS_PER_YARD = 8
TILE_YARDS = 1600 / 3
LUA_ESCAPES = tuple(
    "\\" + chr(i) if i in (34, 92) else chr(i) if 32 <= i <= 126 else f"\\{i:03d}"
    for i in range(256)
)


def lua_bytes(raw):
    return '"' + "".join(map(LUA_ESCAPES.__getitem__, raw)) + '"'


def chunks(data):
    view = memoryview(data)
    offset = 0
    while offset < len(view):
        if len(view) - offset < 8:
            raise ValueError("Incomplete chunk header")
        tag, length = struct.unpack_from("<4sI", view, offset)
        start = offset + 8
        end = start + length
        if end > len(view):
            raise ValueError(f"Truncated {tag!r} chunk")
        yield tag[::-1].decode("ascii"), view[start:end]
        offset = end


def tile_ids(wdt):
    sections = dict(chunks(wdt))
    main, maid = sections["MAIN"], sections["MAID"]
    if len(main) != 4096 * 8 or len(maid) != 4096 * 32:
        raise ValueError("Invalid world map directory length")
    result = {}
    for key in range(4096):
        present = struct.unpack_from("<I", main, key * 8)[0] & 1
        file_id = struct.unpack_from("<I", maid, key * 32)[0]
        if bool(file_id) != bool(present):
            raise ValueError(f"Inconsistent world map directory at {key}")
        if present:
            result[key] = file_id
    return result


def sample_tile(data, tile_x, tile_y, units_per_yard=1):
    grid = np.full((SAMPLES, SAMPLES), np.nan)
    seen = set()
    for tag, payload in chunks(data):
        if tag != "MCNK":
            continue
        x, y = struct.unpack_from("<II", payload, 4)
        if x >= 16 or y >= 16 or (x, y) in seen:
            raise ValueError(f"Invalid chunk coordinates {x},{y}")
        seen.add((x, y))
        north, west, height = struct.unpack_from("<3f", payload, 104)
        expected_north = (32 - tile_y - y / 16) * TILE_YARDS
        expected_west = (32 - tile_x - x / 16) * TILE_YARDS
        if not (abs(north - expected_north) < 0.06 and abs(west - expected_west) < 0.06):
            raise ValueError(f"World coordinate mismatch in tile {tile_x},{tile_y}, chunk {x},{y}")
        heights = dict(chunks(payload[128:]))["MCVT"]
        if len(heights) != 145 * 4:
            raise ValueError("Invalid MCVT length")
        # Nine outer vertices, eight inset vertices, repeated per row;
        # only the outer lattice aligns across chunk and tile boundaries.
        outer = np.frombuffer(heights, dtype="<f4")
        for row in range(0, 9, 2):
            start = row * 17
            grid[y * 4 + row // 2, x * 4:x * 4 + 5] = outer[start:start + 9:2] + height
    if len(seen) != 256 or not np.isfinite(grid).all():
        raise ValueError("Incomplete or non-finite height grid")
    rounded = np.rint(grid * units_per_yard)
    if rounded.min() < -32768 or rounded.max() > 32767:
        raise ValueError("Height outside signed 16-bit range")
    return rounded.astype("<i2")


def water_surface(body, x, y, cells=8):
    """Read the visible water of one tile: cell corners as (tile u, tile v, height).

    Corners that belong to no visible cell hold arbitrary heights, so limit
    every height to the range that the client stores for its layer.
    """
    quads = []
    for chunk in range(256):
        row, column = divmod(chunk, 16)
        instances, layers, _ = struct.unpack_from("<3I", body, chunk * 12)
        for layer in range(layers):
            _, _, low, high, left, top, width, height, visible, heights = struct.unpack_from(
                "<2H2f4B2I", body, instances + 24 * layer)
            count = (width + 1) * (height + 1)
            if not width or not height or left + width > cells or top + height > cells:
                continue
            levels = np.full(count, low, dtype=float)
            if heights and heights + 4 * count <= len(body):
                stored = np.frombuffer(body, "<f4", count, heights).astype(float)
                levels = np.clip(np.where(np.isfinite(stored), stored, low), low, high)
            levels = levels.reshape(height + 1, width + 1)
            for j in range(height):
                for i in range(width):
                    bit = j * width + i
                    if visible and not body[visible + bit // 8] >> (bit % 8) & 1:
                        continue
                    quads.append([((column + (left + i + di) / cells) / 16,
                                   (row + (top + j + dj) / cells) / 16, levels[j + dj, i + di])
                                  for dj, di in ((0, 0), (1, 0), (1, 1), (0, 1))])
    return np.array(quads, dtype=np.float32).reshape(-1, 4, 3)


def water_mask(body, heights, cells=64):
    """Return one bit per cell, by rows, where water covers the ground.

    Return None for a tile without visible water.
    """
    water = water_surface(body, 0, 0)
    if not len(water):
        return None
    u, v, level = water.mean(axis=1).T
    side = heights.shape[0] - 1
    ground = heights[np.rint(v * side).astype(int), np.rint(u * side).astype(int)]
    covered = level > ground
    bits = np.zeros((cells, cells), dtype=bool)
    bits[np.floor(v[covered] * cells).astype(int), np.floor(u[covered] * cells).astype(int)] = True
    return np.packbits(bits, bitorder="little").tobytes() if bits.any() else None


def framing_bounds(bounds):
    # Fit the main connected terrain, including its offshore islands. Some
    # clients store a second, isolated developer patch at the grid origin.
    remaining = set(bounds)
    largest = []
    while remaining:
        pending = [remaining.pop()]
        connected = list(pending)
        while pending:
            key = pending.pop()
            for neighbor in (key - 1, key + 1, key - 64, key + 64):
                if neighbor in remaining and abs(neighbor % 64 - key % 64) <= 1:
                    remaining.remove(neighbor)
                    connected.append(neighbor)
                    pending.append(neighbor)
        if len(connected) > len(largest):
            largest = connected
    land = [k for k in largest if bounds[k][1] > 0] or largest
    return (min(k % 64 for k in land), min(k // 64 for k in land),
            max(k % 64 for k in land) + 1, max(k // 64 for k in land) + 1)


def zone_labels(world):
    labels = []
    with Path(__file__).with_name("zones.csv").open(encoding="utf-8", newline="") as table:
        for row in csv.DictReader(table):
            if int(row["world_id"]) == world:
                x = 0.5 - float(row["west_yards"]) / (64 * TILE_YARDS)
                y = 0.5 - float(row["north_yards"]) / (64 * TILE_YARDS)
                if not (0 <= x <= 1 and 0 <= y <= 1):
                    raise ValueError(f"Zone center is outside the grid: {row['name']}")
                labels.append(f"{{{int(row['ui_map_id'])}, {x:.9f}, {y:.9f}}}")
    return ", ".join(labels)


def build(raw_dir, destination):
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination) as staging:
        out = Path(staging)
        files = []
        metadata = []
        for key, title, world, ui_map, wdt_id in REGIONS:
            cache = raw_dir / str(wdt_id)
            directory = (cache / "root.wdt").read_bytes()
            ids = tile_ids(directory)
            maid = dict(chunks(directory))["MAID"]
            if not ids:
                raise ValueError(f"No terrain listed for {title}")
            bounds = {}
            digest = hashlib.sha256()
            prefix = f"{key}_"
            keys = sorted(ids)
            for offset in range(0, len(keys), 20):
                filename = f"{prefix}{offset // 20:03}.lua"
                files.append(filename)
                with (out / filename).open("w", encoding="ascii", newline="\n") as output:
                    output.write(f'local _, ns = ...\nlocal area = ns.terrain["{key}"]\n')
                    for index in keys[offset:offset + 20]:
                        data = (cache / f"{index}.adt").read_bytes()
                        grid = sample_tile(data, index % 64, index // 64, HEIGHT_UNITS_PER_YARD)
                        packed = grid.tobytes()
                        low = int(grid.min()) / HEIGHT_UNITS_PER_YARD
                        high = int(grid.max()) / HEIGHT_UNITS_PER_YARD
                        bounds[index] = low, high
                        digest.update(struct.pack("<HI", index, ids[index]))
                        digest.update(packed)
                        texture_id = struct.unpack_from("<I", maid, index * 32 + 28)[0]
                        ground_texture = struct.unpack_from("<I", maid, index * 32 + 20)[0]
                        if ground_texture:
                            output.write(f"area.groundTextures[{index}] = {ground_texture}\n")
                            body = dict(chunks(data)).get("MH2O")
                            water = None if body is None else water_mask(body, grid / HEIGHT_UNITS_PER_YARD)
                            if water:
                                output.write(f"area.water[{index}] = {lua_bytes(water)}\n")
                        if texture_id:
                            output.write(f"area.textures[{index}] = {texture_id}\n")
                        output.write(f"area.tiles[{index}] = {lua_bytes(packed)}\n")
                        output.write(f"area.bounds[{index}] = {{{low}, {high}}}\n")
            metadata.append((key, title, world, ui_map, len(ids), framing_bounds(bounds), digest.hexdigest()))
        with (out / "Terrain.lua").open("w", encoding="utf-8") as f:
            f.write(f"local _, ns = ...\nns.samples = {SAMPLES}\nns.heightUnit = {1 / HEIGHT_UNITS_PER_YARD}\nns.terrain = {{}}\n")
            for key, title, world, ui_map, count, frame, digest in metadata:
                box = ", ".join(map(str, frame))
                f.write(f'-- {count} WDT tiles; sample SHA-256 {digest}\n')
                f.write(f'ns.terrain["{key}"] = {{title = "{title}", titleES = "{SPANISH_TITLES.get(world, title)}", '
                        f'continentID = {world}, uiMapID = {ui_map or "nil"}, '
                        f'viewBounds = {{{box}}}, tiles = {{}}, bounds = {{}}, textures = {{}}, groundTextures = {{}}, water = {{}}, zones = {{{zone_labels(world)}}}, '
                        'worldBounds = {left = 51200/3, top = 51200/3, right = -51200/3, bottom = -51200/3}}\n')
        all_files = ["Terrain.lua", *files]
        xml = ['<Ui xmlns="http://www.blizzard.com/wow/ui/">']
        xml.extend(f'    <Script file="Data/{name}"/>' for name in all_files)
        xml.append("</Ui>\n")
        (out / "Data.xml").write_text("\n".join(xml), encoding="ascii")
        target = destination / "Data"
        target.mkdir(exist_ok=True)
        for filename in all_files:
            (out / filename).replace(target / filename)
        (out / "Data.xml").replace(destination / "Data.xml")
    for key, title, world, ui, count, bounds, digest in metadata:
        print(f"{title}: {count} tiles, {SAMPLES} samples/side, {digest}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("addon", type=Path)
    args = parser.parse_args()
    build(args.cache, args.addon)
