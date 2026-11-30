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
    from .build_terrain import REGIONS, TILE_YARDS, chunks, sample_tile
    from .read_client import ClientArchive, verify_forever_build
    from .scene_source import _rotate_local_offset, m2_mesh, texture_reader, wmo_mesh
else:
    from build_terrain import REGIONS, TILE_YARDS, chunks, sample_tile
    from read_client import ClientArchive, verify_forever_build
    from scene_source import _rotate_local_offset, m2_mesh, texture_reader, wmo_mesh

ORIGIN = 32 * TILE_YARDS
TEXTURE_SIZE = (2048, 1024)
MASK_SIZE = 512
# World ID, center (north and west, in yards), and the radii where the image
# starts to fade and ends. The width and height are the area that it covers.
CITIES = {
    "theramore": dict(world=1, north=-3800.0, west=-4500.0, inner=325.0, outer=385.0,
                      width=780.0, height=450.0, pitch=35.0, directions=16),
}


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
    output.mkdir(parents=True, exist_ok=True)
    reach = city["outer"] + 160
    archive = ClientArchive(library, client)
    vertices, faces, coords, materials, modes = [], [], [], [], []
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
                    meshes[kind, file_id] = (wmo_mesh if kind == "wmo" else m2_mesh)(archive.read(file_id), archive.read)
                except (KeyError, OSError, ValueError, IndexError, struct.error) as error:
                    print(f"unavailable {kind} {file_id}: {error}", flush=True)
                    meshes[kind, file_id] = None
            mesh = meshes[kind, file_id]
            if mesh is None:
                continue
            points, triangles, uv, surface, mode = mesh
            visible = surface > 0
            if not visible.any():
                continue
            used, remap = np.unique(triangles[visible], return_inverse=True)
            axes = np.array([_rotate_local_offset(axis, rx, ry, rz, scale / 1024) for axis in np.eye(3)])
            placed = points[used].astype(float) @ axes + (east, height, south)
            vertices.append(to_local(placed, city))
            faces.append(remap.reshape(-1, 3) + base)
            base += len(used)
            coords.append(uv[visible])
            materials.append(surface[visible])
            modes.append(mode[visible])
        materials = np.concatenate(materials)
        for file_id in np.unique(materials):
            with Image.open(BytesIO(read_texture(int(file_id)))) as image:
                image.convert("RGBA").save(output / f"{file_id}.png")
        np.savez(output / "objects.npz", vertices=np.concatenate(vertices).astype("f4"),
                 triangles=np.concatenate(faces).astype("i4"), uvs=np.concatenate(coords).astype("f4"),
                 texture_ids=materials, blend_modes=np.concatenate(modes))

        folder = terrain / str(directory)
        entries = dict(chunks((folder / "root.wdt").read_bytes()))["MAID"]
        center_x, center_y = grid_center(city)
        margin = reach / TILE_YARDS
        count, ground = 0, None
        for y in range(int(center_y - margin), int(center_y + margin) + 1):
            for x in range(int(center_x - margin), int(center_x + margin) + 1):
                key = y * 64 + x
                tile = folder / f"{key}.adt"
                if not tile.is_file():
                    continue
                heights = sample_tile(tile.read_bytes(), x, y).astype("f4")
                if (x, y) == (int(center_x), int(center_y)):
                    ground = float(heights[round((center_y - y) * 64), round((center_x - x) * 64)])
                # The clean image has no roofs painted on the ground.
                image_id = struct.unpack_from("<I", entries, key * 32 + 20)[0]
                with Image.open(BytesIO(archive.read(image_id))) as image:
                    image.convert("RGB").save(output / f"ground_{count}.png")
                # The sea uses the overhead map, so it matches the live view at the border.
                overhead_id = struct.unpack_from("<I", entries, key * 32 + 28)[0]
                with Image.open(BytesIO(archive.read(overhead_id))) as image:
                    image.convert("RGB").save(output / f"sea_{count}.png")
                np.savez(output / f"ground_{count}.npz", heights=heights, east=(x - center_x) * TILE_YARDS,
                         north=(center_y - y) * TILE_YARDS, size=TILE_YARDS)
                count += 1
    finally:
        archive.close()
    if ground is None:
        raise ValueError("The city center has no terrain")
    (output / "city.json").write_text(json.dumps(dict(city, name=name, base=ground)))
    print(json.dumps(dict(name=name, triangles=len(materials), textures=len(np.unique(materials)),
                          ground_tiles=count, base=round(ground, 2))))


def lua_catalog(cities):
    lines = ["-- Rendered city views generated by tools/city_views.py.", "local _, ns = ...", "ns.cityViews = {"]
    for city in cities:
        region = next(key for key, _, world, _, _ in REGIONS if world == city["world"])
        x, y = grid_center(city)
        lines.append(f"    {{ name = \"{city['name']}\", region = \"{region}\", x = {x:.6f}, y = {y:.6f}, "
                     f"height = {city['base']:.3f}, width = {city['width']:g}, tall = {city['height']:g}, "
                     f"radius = {city['inner']:g}, pitch = {city['pitch']:g}, "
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
        for index in range(city["directions"]):
            with Image.open(scene / f"view_{index:02d}.png") as image:
                fitted = image.convert("RGB").resize(TEXTURE_SIZE, Image.LANCZOS)
            (output / f"{city['name']}_{index:02d}.blp").write_bytes(encode_blp(fitted))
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
