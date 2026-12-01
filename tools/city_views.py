"""Prepare rendered city views: export a scene for Blender, then pack its images.

The addon's camera has no perspective, so an image rendered with the same
direction lines up with the live terrain at every zoom and map position.
Every view shares one mask, which fades its border into the live map.
"""
import argparse
from io import BytesIO
import json
import math
from pathlib import Path
import struct

import numpy as np
from PIL import Image

if __package__:
    from .build_terrain import REGIONS, TILE_YARDS, chunks, sample_tile, water_surface
    from .read_client import ClientArchive, verify_forever_build
    from .scene_source import _rotate_local_offset, m2_mesh, texture_reader, wmo_mesh
else:
    from build_terrain import REGIONS, TILE_YARDS, chunks, sample_tile, water_surface
    from read_client import ClientArchive, verify_forever_build
    from scene_source import _rotate_local_offset, m2_mesh, texture_reader, wmo_mesh

ORIGIN = 32 * TILE_YARDS
MASK_SIZE = 512
PITCH = 35.0
DIRECTIONS = 16
FADE = 60.0
NEUTRAL = (146, 136, 115)
# Yards of ground to export beyond the visible circle. High mountains in
# front of the city cover part of the view even when they are far away.
GROUND_MARGIN = 600
# Closer limits for places that need a tighter ground export.
NEAR_GROUND = {}
# Farther limits for places whose high cliffs or tall surrounding ridges
# project past the default ground margin (Teldrassil ocean, Dun Morogh wall).
FAR_GROUND = {"darnassus": 1500, "menethil": 800}
# Yards of objects to export beyond the visible circle.
OBJECT_MARGIN = 160
# Farther limits for places with high towers in front of them.
FAR_OBJECTS = {"zephras": 600}
# Cities with roofless buildings, whose ceilings also show from above. Do not
# use this everywhere: in Orgrimmar it shows loose pieces of rock.
CLOSED_CEILINGS = {"stormwind"}
# The same color as the map background in Viewer.lua.
BACKGROUND = (0, 0, 0)
# Chimney smoke looks solid when it does not move, and 325175 is a gray
# checkerboard on panels that are not part of the scenery. The others are
# clouds below Zephras, which would cover the town.
SKIPPED_TEXTURES = (123755, 325175, 383203, 383204, 7955474, 7955476, 7955478, 7955481, 7955483)
# Trees at least this tall, in yards, can be hidden so they do not cover buildings.
TREE_HEIGHT = 35
TREE_LEAVES = 0.1
TREE_COVER = 0.05
# Tall models with cutout parts that are not trees: masts, nets, windmills and similar.
NOT_TREES = {189079, 196303, 198959, 200619, 204144, 332427, 7726779}
# Trees at least this tall and wide, which also rise this far above the city's
# ground, hide in every direction. Otherwise they cover it or leave it in shadow.
GIANT_TREE = 150
GIANT_RISE = 100
# Models with a wide, flat crown that looks like a solid block from above.
FLAT_CROWNS = {202050}
# Tall exterior buildings completely outside the visible circle that rise this
# far above the city's ground hide in the directions where they cover inner ones.
EXTERIOR_TOWER_RISE = 100
# Name: world ID, center (north and west, in yards), and the radius to show.
PLACES = {
    # Capitals.
    "stormwind": (0, -8600, 830, 660),
    "orgrimmar": (1, 1780, -4440, 590),
    "thunder_bluff": (1, -1180, 20, 380),
    "darnassus": (1, 9900, 2400, 420),
    "lordaeron": (0, 1670, 260, 340),
    "ironforge_gate": (0, -5040, -830, 230),
    # Eastern Kingdoms.
    "goldshire": (0, -9460, 60, 190),
    "sentinel_hill": (0, -10580, 1100, 180),
    "lakeshire": (0, -9260, -2190, 250),
    "darkshire": (0, -10560, -1190, 230),
    "booty_bay": (0, -14370, 440, 270),
    "gromgol": (0, -12380, 170, 180),
    "southshore": (0, -840, -540, 200),
    "tarren_mill": (0, -40, -900, 180),
    "alterac_ruins": (0, 680, -321, 200),
    "menethil": (0, -3720, -810, 260),
    "thelsamar": (0, -5360, -2960, 210),
    "kharanos": (0, -5600, -490, 180),
    "aerie_peak": (0, 260, -2090, 230),
    "revantusk": (0, -600, -4640, 180),
    "hammerfall": (0, -950, -3530, 200),
    "refuge_pointe": (0, -1250, -2520, 130),
    "lights_hope": (0, 2280, -5310, 180),
    "andorhal": (0, 1384, -1486, 250),
    "brill": (0, 2260, 290, 190),
    "sepulcher": (0, 530, 1620, 170),
    "kargath": (0, -6660, -2180, 190),
    "thorium_point": (0, -6460, -1210, 170),
    "morgans_vigil": (0, -8390, -2760, 160),
    "karazhan": (0, -11065, -1970, 250),
    "nethergarde": (0, -11010, -3420, 240),
    "stonard": (0, -10440, -3260, 210),
    "farholde": (0, -9150, -4960, 290),
    "rogmar": (0, -7924, -4781, 300),
    # Kalimdor.
    "theramore": (1, -3800, -4500, 325),
    "razor_hill": (1, 320, -4700, 190),
    "bloodhoof": (1, -2340, -370, 210),
    "crossroads": (1, -450, -2640, 170),
    "ratchet": (1, -970, -3720, 220),
    "camp_taurajo": (1, -2370, -1940, 170),
    "auberdine": (1, 6420, 490, 230),
    "dolanaar": (1, 9830, 950, 190),
    "astranaar": (1, 2730, -370, 210),
    "splintertree": (1, 2300, -2520, 180),
    "sun_rock": (1, 930, 980, 190),
    "stonetalon_peak": (1, 2700, 1460, 170),
    "nijels_point": (1, 200, 1230, 180),
    "shadowprey": (1, -1680, 3160, 200),
    "feathermoon": (1, -4400, 3290, 230),
    "camp_mojache": (1, -4380, 200, 210),
    "freewind": (1, -5430, -2440, 170),
    "gadgetzan": (1, -7150, -3790, 190),
    "cenarion_hold": (1, -6830, 790, 210),
    "everlook": (1, 6730, -4670, 170),
    "nighthaven": (1, 7880, -2530, 260),
    "hyjal_summit": (1, 5475, -2836, 290),
    "shendralas": (1, -1807, 1036, 230),
    # Regions with their own map.
    "zephras": (2991, 2035, 907, 230),
    "darkspear": (2997, -88, 2087, 230),
}


def make_city(world, north, west, inner):
    """Derive the covered area and the image layout from the radius to show."""
    outer = inner + FADE
    width = 2 * outer + 10
    tall = math.ceil((2 * outer * math.sin(math.radians(PITCH)) + 2) / 10) * 10
    if width <= 520:
        tile, columns, rows = (1024, 512), 1, 1
    else:
        tile, columns = (2048, 1024), 1 if width <= 820 else 2
        rows = columns
    return dict(world=world, north=float(north), west=float(west), inner=float(inner), outer=float(outer),
                width=float(width), height=float(tall), pitch=PITCH, directions=DIRECTIONS,
                tile=tile, columns=columns, rows=rows)


CITIES = {name: make_city(*place) for name, place in PLACES.items()}


def grid_center(city):
    """Return the city center in the addon's map grid."""
    return 32 - city["west"] / TILE_YARDS, 32 - city["north"] / TILE_YARDS


def to_local(points, city):
    """Convert placement axes (east, height, south) to yards east, north and up of the center."""
    return np.column_stack((points[:, 0] - (ORIGIN - city["west"]),
                            (ORIGIN - city["north"]) - points[:, 2], points[:, 1]))


def project(points, yaw, pitch, base):
    """Project local points like the addon: yards to the right of and above the center."""
    east, north, height = np.asarray(points, dtype=float).T
    right = east * math.cos(yaw) - north * math.sin(yaw)
    forward = east * math.sin(yaw) + north * math.cos(yaw)
    return np.column_stack((right, forward * math.sin(pitch) + (height - base) * math.cos(pitch)))


def ground_margin(name):
    """Return how far beyond the visible circle to export the ground."""
    if name in NEAR_GROUND:
        return NEAR_GROUND[name]
    return FAR_GROUND.get(name, GROUND_MARGIN)


def object_margin(name):
    """Return how far beyond the visible circle to export objects."""
    return FAR_OBJECTS.get(name, OBJECT_MARGIN)


def visible_faces(textures):
    """Select the faces that belong in a still image."""
    return (textures > 0) & ~np.isin(textures, SKIPPED_TEXTURES)


def is_tree(file_id, modes, tall):
    """Tell tall leafy models from other scenery."""
    return file_id not in NOT_TREES and tall >= TREE_HEIGHT and np.mean((modes & 3) == 1) >= TREE_LEAVES


def is_exterior_tower(points, city, ground):
    """Tell tall buildings completely outside the visible circle from city buildings."""
    return (len(points) > 0
            and float(np.hypot(points[:, 0], points[:, 1]).min()) > city["outer"]
            and float(points[:, 2].max()) >= ground + EXTERIOR_TOWER_RISE)


def hidden_directions(tree, buildings, city):
    """Return one bit per direction where this tree covers part of a building."""
    bits, pitch = 0, math.radians(city["pitch"])
    inside = []
    for points in buildings:
        near = points[np.hypot(points[:, 0], points[:, 1]) < city["inner"]]
        if len(near):
            inside.append((near, len(points)))
    for index in range(city["directions"]):
        yaw = 2 * math.pi * index / city["directions"]

        def depth(points):
            forward = points[:, 0] * math.sin(yaw) + points[:, 1] * math.cos(yaw)
            return forward * math.cos(pitch) - points[:, 2] * math.sin(pitch)

        outline = project(tree, yaw, pitch, 0)
        low, high = outline.min(axis=0), outline.max(axis=0)
        middle, half = (low + high) / 2, np.maximum((high - low) / 2, 1e-6)
        front = depth(tree).mean()
        for points, total in inside:
            offset = (project(points, yaw, pitch, 0) - middle) / half
            covered = (np.sum(offset * offset, axis=1) < 1) & (depth(points) > front)
            if covered.sum() >= TREE_COVER * total:
                bits |= 1 << index
                break
    return bits


def tree_directions(file_id, tree, buildings, city, ground):
    """Return one bit per direction where this tree stays out of the image."""
    size = np.ptp(tree, axis=0)
    giant = size[2] >= GIANT_TREE and max(size[:2]) >= GIANT_TREE
    if file_id in FLAT_CROWNS or giant and tree[:, 2].max() >= ground + GIANT_RISE:
        return (1 << city["directions"]) - 1
    return hidden_directions(tree, buildings, city)


def ground_height(folder, city):
    """Return the terrain height in the middle of a city."""
    x, y = grid_center(city)
    tile = folder / f"{int(y) * 64 + int(x)}.adt"
    if not tile.is_file():
        raise ValueError("The city center has no terrain")
    heights = sample_tile(tile.read_bytes(), int(x), int(y))
    return float(heights[round((y - int(y)) * 64), round((x - int(x)) * 64)])


def edge_mask(city, size=MASK_SIZE):
    """Opacity over the image: solid over the city, fading along a circle on the ground."""
    across = ((np.arange(size) + 0.5) / size - 0.5)
    x = across[None, :] * city["width"]
    y = across[:, None] * city["height"] / math.sin(math.radians(city["pitch"]))
    fade = np.clip((city["outer"] - np.hypot(x, y)) / (city["outer"] - city["inner"]), 0, 1)
    return np.rint(255 * fade * fade * (3 - 2 * fade)).astype(np.uint8)


def encode_blp(image):
    """Encode an opaque power-of-two image as BC1 BLP2 with a complete mip chain."""
    width, height = image.size
    if any(side < 4 or side & (side - 1) for side in (width, height)):
        raise ValueError("City view textures need power-of-two sides")
    levels, image = [], image.convert("RGB")
    while True:
        # The encoder works on whole 4x4 blocks, so pad the smallest levels.
        padded = image
        if min(image.size) < 4:
            padded = image.resize(tuple(max(4, side) for side in image.size), Image.NEAREST)
        stream = BytesIO()
        padded.save(stream, "DDS", pixel_format="DXT1")
        blocks = ((image.width + 3) // 4) * ((image.height + 3) // 4) * 8
        levels.append(stream.getvalue()[128:128 + blocks])
        if len(levels[-1]) != blocks:
            raise ValueError("Unexpected compressed texture size")
        if image.size == (1, 1):
            break
        image = image.resize(tuple(max(1, side // 2) for side in image.size), Image.BOX)
    out = bytearray(1172)
    struct.pack_into("<4sI4BII", out, 0, b"BLP2", 1, 2, 0, 0, 1, width, height)
    for index, level in enumerate(levels):
        struct.pack_into("<I", out, 20 + 4 * index, len(out))
        struct.pack_into("<I", out, 84 + 4 * index, len(level))
        out.extend(level)
    return bytes(out)


def export(client, library, terrain, placements, textures, name, output):
    """Write the unsimplified scene, its textures and the clean ground around one city."""
    verify_forever_build(client)
    city = CITIES[name]
    directory = next(wdt for _, _, world, _, wdt in REGIONS if world == city["world"])
    folder = terrain / str(directory)
    ground = ground_height(folder, city)
    output.mkdir(parents=True, exist_ok=True)
    reach = city["outer"] + object_margin(name)
    archive = ClientArchive(library, client)
    vertices, faces, coords, materials, modes = [], [], [], [], []
    buildings, trees, exterior_towers = [], [], []
    meshes, base = {}, 0
    try:
        read_texture = texture_reader(archive.read, textures)
        for row in json.loads((placements / f"{city['world']}.json").read_bytes()):
            file_id, _, kind, east, height, south, rx, ry, rz, scale = row
            center = to_local(np.array([[east, height, south]], dtype=float), city)[0]
            if math.hypot(center[0], center[1]) > reach:
                continue
            if (kind, file_id) not in meshes:
                try:
                    data = archive.read(file_id)
                    meshes[kind, file_id] = (wmo_mesh(data, archive.read, finest=True) if kind == "wmo"
                                             else m2_mesh(data, archive.read))
                except (KeyError, OSError, ValueError, IndexError, struct.error) as error:
                    print(f"unavailable {kind} {file_id}: {error}", flush=True)
                    meshes[kind, file_id] = None
            mesh = meshes[kind, file_id]
            if mesh is None:
                continue
            points, triangles, uv, surface, mode = mesh
            visible = visible_faces(surface)
            if not visible.any():
                continue
            used, remap = np.unique(triangles[visible], return_inverse=True)
            axes = np.array([_rotate_local_offset(axis, rx, ry, rz, scale / 1024) for axis in np.eye(3)])
            placed = points[used].astype(float) @ axes + (east, height, south)
            local = to_local(placed, city)
            if kind == "wmo":
                buildings.append(local[::max(1, len(local) // 500)])
                if is_exterior_tower(local, city, ground):
                    exterior_towers.append(len(vertices))
            elif is_tree(file_id, mode[visible], np.ptp(local[:, 2])):
                trees.append((len(vertices), file_id))
            vertices.append(local)
            faces.append(remap.reshape(-1, 3) + base)
            base += len(used)
            coords.append(uv[visible])
            materials.append(surface[visible])
            modes.append(mode[visible])
        hidden = np.zeros(len(vertices), np.uint16)
        for index, file_id in trees:
            hidden[index] = tree_directions(file_id, vertices[index], buildings, city, ground)
        for index in exterior_towers:
            hidden[index] = hidden_directions(vertices[index], buildings, city)
        hidden_from = np.repeat(hidden, [len(part) for part in faces])
        materials = np.concatenate(materials)
        missing = []
        for file_id in np.unique(materials):
            try:
                with Image.open(BytesIO(read_texture(int(file_id)))) as image:
                    image.convert("RGBA").save(output / f"{file_id}.png")
            except (OSError, ValueError, NotImplementedError):
                missing.append(int(file_id))
                Image.new("RGBA", (4, 4), (*NEUTRAL, 255)).save(output / f"{file_id}.png")
        np.savez(output / "objects.npz", vertices=np.concatenate(vertices).astype("f4"),
                 triangles=np.concatenate(faces).astype("i4"), uvs=np.concatenate(coords).astype("f4"),
                 texture_ids=materials, blend_modes=np.concatenate(modes), hidden_from=hidden_from)

        entries = dict(chunks((folder / "root.wdt").read_bytes()))["MAID"]
        center_x, center_y = grid_center(city)
        margin = (city["outer"] + ground_margin(name)) / TILE_YARDS
        count = 0
        for y in range(int(center_y - margin), int(center_y + margin) + 1):
            for x in range(int(center_x - margin), int(center_x + margin) + 1):
                key = y * 64 + x
                tile = folder / f"{key}.adt"
                if not tile.is_file():
                    continue
                data = tile.read_bytes()
                heights = sample_tile(data, x, y).astype("f4")
                # The clean image has no roofs painted on the ground.
                image_id = struct.unpack_from("<I", entries, key * 32 + 20)[0]
                with Image.open(BytesIO(archive.read(image_id))) as image:
                    image.convert("RGB").save(output / f"ground_{count}.png")
                body = dict(chunks(data)).get("MH2O")
                water = water_surface(body, x, y) if body is not None else np.zeros((0, 4, 3), "f4")
                # Water uses the overhead map, so it matches the live view at the border.
                overhead_id = struct.unpack_from("<I", entries, key * 32 + 28)[0]
                with Image.open(BytesIO(archive.read(overhead_id))) as image:
                    image.convert("RGB").save(output / f"water_{count}.png")
                np.savez(output / f"ground_{count}.npz", heights=heights, water=water, east=(x - center_x) * TILE_YARDS,
                         north=(center_y - y) * TILE_YARDS, size=TILE_YARDS)
                count += 1
    finally:
        archive.close()
    (output / "city.json").write_text(json.dumps(dict(city, name=name, base=ground,
                                                      closed_ceilings=name in CLOSED_CEILINGS)))
    print(json.dumps(dict(name=name, triangles=len(materials), textures=len(np.unique(materials)),
                          ground_tiles=count, base=round(ground, 2), trees=len(trees),
                          hidden_trees=int(np.count_nonzero(hidden)), missing_textures=missing)), flush=True)


def view_files(city, index):
    """Name the parts of one view from left to right, then from top to bottom."""
    parts = city["columns"] * city["rows"]
    return [f"{city['name']}_{index:02d}" + (f"_{part + 1}" if parts > 1 else "") for part in range(parts)]


def lua_catalog(cities):
    lines = ["-- Rendered city views generated by tools/city_views.py.", "local _, ns = ...", "ns.cityViews = {"]
    for city in cities:
        region = next(key for key, _, world, _, _ in REGIONS if world == city["world"])
        x, y = grid_center(city)
        lines.append(f"    {{ name = \"{city['name']}\", region = \"{region}\", x = {x:.6f}, y = {y:.6f}, "
                     f"height = {city['base']:.3f}, width = {city['width']:g}, tall = {city['height']:g}, "
                     f"radius = {city['inner']:g}, pitch = {city['pitch']:g}, "
                     f"columns = {city['columns']}, rows = {city['rows']}, "
                     f"directions = {city['directions']} }},")
    lines.append("}")
    return "\n".join(lines) + "\n"


def pack(scenes, addon):
    """Convert the rendered images, the shared masks and their catalog for the addon."""
    output = addon / "CityViews"
    output.mkdir(parents=True, exist_ok=True)
    cities = []
    for scene in scenes:
        city = json.loads((scene / "city.json").read_text())
        tile_width, tile_height = city["tile"]
        for index in range(city["directions"]):
            with Image.open(scene / f"view_{index:02d}.png") as image:
                # Gaps that show no scenery are transparent.
                view = image.convert("RGBA")
                backdrop = Image.new("RGBA", view.size, (*BACKGROUND, 255))
                fitted = Image.alpha_composite(backdrop, view).convert("RGB").resize(
                    (tile_width * city["columns"], tile_height * city["rows"]), Image.LANCZOS)
            for part, name in enumerate(view_files(city, index)):
                row, column = divmod(part, city["columns"])
                left, top = column * tile_width, row * tile_height
                tile = fitted.crop((left, top, left + tile_width, top + tile_height))
                (output / f"{name}.blp").write_bytes(encode_blp(tile))
        mask = Image.new("RGBA", (MASK_SIZE, MASK_SIZE), (255, 255, 255, 0))
        mask.putalpha(Image.fromarray(edge_mask(city)))
        mask.save(output / f"{city['name']}_mask.tga")
        cities.append(city)
    (addon / "CityViewData.lua").write_text(lua_catalog(cities), encoding="ascii", newline="\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare = commands.add_parser("export")
    for argument in ("client", "library", "terrain", "placements", "textures"):
        prepare.add_argument(argument, type=Path)
    prepare.add_argument("city", choices=sorted(CITIES))
    prepare.add_argument("output", type=Path)
    finish = commands.add_parser("pack")
    finish.add_argument("scenes", type=Path, nargs="+")
    finish.add_argument("--addon", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "export":
        export(args.client, args.library, args.terrain, args.placements, args.textures, args.city, args.output)
    else:
        pack(args.scenes, args.addon)
