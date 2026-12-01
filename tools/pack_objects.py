"""Pack mesh prototypes and placements into the addon's binary Lua format.

Prototype arrays are stored once per file ID. Placements are sorted by kind
within each tile, so a wide camera can skip past the building layer cheaply.
"""

import argparse
import hashlib
import json
import math
import os
import struct
import tempfile
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path

import numpy as np

if __package__:
    from .build_terrain import REGIONS, TILE_YARDS, lua_bytes
    from .mesh_lod import material_palette
else:
    from build_terrain import REGIONS, TILE_YARDS, lua_bytes
    from mesh_lod import material_palette


ADDON = Path(__file__).resolve().parents[1] / "WorldTerrain"
PLACEMENT = struct.Struct("<IHHhhhhH")
MAX_UINT32 = (1 << 32) - 1
NEAR_MODEL_OFFSET = 1 << 32
MAX_PALETTE = 255
MAX_SCRIPT = 512_000
BYTES_PER_LITERAL = 48_000
KINDS = ("wmo", "m2")


@dataclass(frozen=True)
class Prototype:
    kind: str
    radius: float
    vertex_count: int
    face_count: int
    material_count: int
    vertex_step: float
    uv_step: float
    packed: bytes
    # Props only: True or False when the source tagged vegetation, else None.
    vegetation: object = None


def _numeric_array(values, name, dimensions):
    if values.ndim != len(dimensions) or any(size is not None and values.shape[i] != size
                                             for i, size in enumerate(dimensions)):
        raise ValueError(f"{name} has an invalid shape")
    if values.dtype.kind not in "uif" or not np.isfinite(values).all():
        raise ValueError(f"{name} must contain finite numeric values")
    return values


def _quantize(values, minimum_step):
    magnitude = float(np.max(np.abs(values.astype(np.float64)), initial=0))
    step = max(minimum_step, magnitude / 32767)
    return np.rint(values / step).astype("<i2"), step


def _materials(colors, textures, blends):
    entries = np.column_stack((textures, blends, colors)).astype(np.uint32)
    exact, face_material = np.unique(entries, axis=0, return_inverse=True)
    if len(exact) <= MAX_PALETTE:
        return exact[:, 2:].astype(np.uint8), exact[:, 0].astype("<u4"), exact[:, 1].astype("u1"), face_material + 1

    appearances, appearance_counts = np.unique(exact[:, :2], axis=0, return_counts=True)
    if len(appearances) > MAX_PALETTE:
        raise ValueError("a prototype uses more than 255 distinct texture and blend mode pairs")
    # Preserve texture and blend mode together, then distribute the color
    # slots among groups that still have unmapped color variants.
    counts = np.ones(len(appearances), dtype=np.int32)
    for _ in range(MAX_PALETTE - len(counts)):
        index = np.argmax(appearance_counts - counts)
        counts[index] += 1
    palette_parts = []
    texture_slots, blend_slots = [], []
    face_material = np.zeros(len(colors), dtype=np.uint8)
    offset = 1
    for (texture, blend), budget in zip(appearances, counts, strict=True):
        selected = (textures == texture) & (blends == blend)
        group_palette, remapped = material_palette(colors[selected], max_colors=budget)
        palette_parts.append(group_palette)
        texture_slots.extend([texture] * len(group_palette))
        blend_slots.extend([blend] * len(group_palette))
        face_material[selected] = remapped.astype(np.uint16) + offset
        offset += len(group_palette)
    return (np.concatenate(palette_parts), np.asarray(texture_slots, dtype="<u4"),
            np.asarray(blend_slots, dtype="u1"), face_material)


def read_prototype(path, kind):
    with np.load(path, allow_pickle=False) as mesh:
        vertices = _numeric_array(mesh["vertices"], "vertices", (None, 3))
        triangles = _numeric_array(mesh["triangles"], "triangles", (None, 3))
        colors = _numeric_array(mesh["colors"], "colors", (len(triangles), 3))
        textures = _numeric_array(
            mesh.get("texture_ids", np.zeros(len(triangles), dtype=np.uint32)), "texture_ids", (len(triangles),),
        )
        has_blends = "blend_modes" in mesh
        blends = _numeric_array(
            mesh.get("blend_modes", np.zeros(len(triangles), dtype=np.uint8)), "blend_modes", (len(triangles),),
        )
        uvs = _numeric_array(
            mesh.get("uvs", np.zeros((len(triangles), 3, 2))), "uvs", (len(triangles), 3, 2),
        )
        if "texture_ids" not in mesh and "uvs" in mesh or np.any(textures) and "uvs" not in mesh:
            raise ValueError("textured prototypes require texture IDs and corner UV coordinates")
        vegetation = None
        if "vegetation" in mesh:
            tag = np.asarray(mesh["vegetation"])
            if tag.size != 1 or tag.dtype.kind not in "bui":
                raise ValueError("invalid vegetation tag: expected one boolean")
            vegetation = bool(tag.item()) if kind == "m2" else None
    if len(vertices) == 0 or len(triangles) == 0:
        return None
    if len(vertices) > 65536 or triangles.dtype.kind not in "ui" or np.any(triangles < 0) \
            or np.max(triangles) >= len(vertices):
        raise ValueError("invalid 16-bit triangle indices")
    if np.any((colors < 0) | (colors > 255)) or textures.dtype.kind not in "ui" \
            or np.any((textures < 0) | (textures > MAX_UINT32)):
        raise ValueError("invalid face colors or texture IDs")
    if blends.dtype.kind not in "ui" or np.any((blends < 0) | (blends > 2)):
        raise ValueError("invalid blend mode: expected integers in the range 0–2")
    if np.any(np.abs(vertices.astype(np.float64)) > 16 * TILE_YARDS) or np.any(np.abs(uvs) > 65536):
        raise ValueError("prototype coordinates exceed the supported range")

    compact_vertices, vertex_step = _quantize(vertices, 1 / 32)
    compact_uvs, uv_step = _quantize(uvs, 1 / 4096)
    palette, texture_slots, blend_slots, face_material = _materials(
        np.rint(colors).astype(np.uint8), textures, blends,
    )
    radius = max(
        np.linalg.norm(vertices.astype(np.float64), axis=1).max(),
        np.linalg.norm(compact_vertices.astype(np.float64) * vertex_step, axis=1).max(),
    )
    radius = math.ceil(radius * 100) / 100
    # Append one byte per palette entry (0 opaque, 1 cutout, 2 blend).
    # Prototypes without explicit modes keep the original binary layout.
    packed = b"".join((compact_vertices.tobytes(), triangles.astype("<u2").tobytes(),
                       palette.tobytes(), face_material.astype(np.uint8).tobytes(),
                       texture_slots.tobytes(), compact_uvs.tobytes(),
                       blend_slots.tobytes() if has_blends else b""))
    return Prototype(kind, radius, len(vertices), len(triangles), len(palette), vertex_step, uv_step, packed,
                     vegetation)


def _u32(value, name, *, zero=False):
    if type(value) is not int or not (0 if zero else 1) <= value <= MAX_UINT32:
        raise ValueError(f"invalid {name}")
    return value


def _angle(value):
    return round(((value + 180) % 360 - 180) * 100)


def encode_placement(row):
    """Return (file ID, unique ID, kind, tile key, binary record, scale)."""
    if not isinstance(row, list) or len(row) != 10:
        raise ValueError("placement rows must contain ten values")
    file_id, unique_id, kind, east, height, south, rx, ry, rz, scale = row
    _u32(file_id, "file ID")
    _u32(unique_id, "unique placement ID", zero=True)
    if kind not in KINDS or type(scale) is not int \
            or any(type(value) not in (float, int) or not math.isfinite(value)
                   for value in (east, height, south, rx, ry, rz)):
        raise ValueError("invalid kind, coordinate, angle or scale")
    if not (0 <= east < 64 * TILE_YARDS and 0 <= south < 64 * TILE_YARDS):
        return file_id, unique_id, kind, None, None, scale
    tile_x = min(63, int(east / TILE_YARDS))
    tile_y = min(63, int(south / TILE_YARDS))
    x = max(0, min(int(TILE_YARDS * 32), round((east - tile_x * TILE_YARDS) * 32)))
    y = max(0, min(int(TILE_YARDS * 32), round((south - tile_y * TILE_YARDS) * 32)))
    h = round(height * 8)
    if not (-32768 <= h <= 32767 and 1 <= scale <= 65535):
        return file_id, unique_id, kind, None, None, scale
    packed = PLACEMENT.pack(file_id, x, y, h, _angle(rx), _angle(ry), _angle(rz), scale)
    return file_id, unique_id, kind, tile_y * 64 + tile_x, packed, scale


def _stat_counter():
    return Counter(seen=0, duplicates=0, outOfRange=0, missingPrototype=0, packed=0)


def _optional_prototype(directory, kind, file_id):
    if directory is None:
        return None
    path = directory / kind / f"{file_id}.npz"
    try:
        return read_prototype(path, kind) if path.is_file() else None
    except (ValueError, KeyError) as error:
        raise ValueError(f"{path}: {error}") from error


def collect(placement_dir, model_dir, regions=REGIONS, *, near_model_dir=None):
    sources = {key: placement_dir / f"{world}.json" for key, _, world, _, _ in regions}
    missing_inputs = [str(path) for path in sources.values() if not path.is_file()]
    if missing_inputs:
        raise ValueError("incomplete placement input: " + ", ".join(missing_inputs))
    prototypes, packed_prototypes, near_models = {}, {}, {}
    placements, coverage_regions = {}, {}
    requested, missing = defaultdict(set), defaultdict(set)
    by_kind = {kind: _stat_counter() for kind in KINDS}
    max_radius = 0.0
    for region, path in sources.items():
        rows = json.loads(path.read_bytes())
        if not isinstance(rows, list):
            raise ValueError(f"{path}: expected an array of placement rows")
        region_counts = _stat_counter()
        coverage_regions[region] = region_counts
        placed_ids = {}
        tiles = defaultdict(lambda: {kind: [] for kind in KINDS})
        for row_index, row in enumerate(rows, 1):
            try:
                file_id, unique_id, kind, tile, packed, scale = encode_placement(row)
            except (ValueError, OverflowError) as error:
                raise ValueError(f"{path}: row {row_index}: {error}") from error
            for counts in (region_counts, by_kind[kind]):
                counts["seen"] += 1
            if packed is None:
                for counts in (region_counts, by_kind[kind]):
                    counts["outOfRange"] += 1
                continue
            previous = placed_ids.get(unique_id)
            if previous is not None:
                if previous != (tile, packed, kind):
                    raise ValueError(f"{path}: conflicting placement ID {unique_id} at row {row_index}")
                for counts in (region_counts, by_kind[kind]):
                    counts["duplicates"] += 1
                continue
            placed_ids[unique_id] = (tile, packed, kind)
            requested[kind].add(file_id)
            if file_id not in prototypes:
                model = _optional_prototype(model_dir, kind, file_id)
                near = _optional_prototype(near_model_dir, kind, file_id) if model is not None else None
                if near is not None and near.face_count <= model.face_count:
                    near = None
                prototypes[file_id] = (kind, model, near)
            recorded_kind, model, near = prototypes[file_id]
            if recorded_kind != kind:
                raise ValueError(f"file ID {file_id} appears with more than one kind")
            if model is None:
                missing[kind].add(file_id)
                for counts in (region_counts, by_kind[kind]):
                    counts["missingPrototype"] += 1
                continue
            packed_prototypes[file_id] = model
            radius = model.radius
            if near is not None:
                near_models[file_id + NEAR_MODEL_OFFSET] = near
                radius = max(radius, near.radius)
            max_radius = max(max_radius, radius * scale / 1024)
            tiles[tile][kind].append((unique_id, packed))
            for counts in (region_counts, by_kind[kind]):
                counts["packed"] += 1
        placements[region] = {
            tile: b"".join(packed for kind in KINDS for _, packed in sorted(values[kind]))
            for tile, values in sorted(tiles.items())
        }
    coverage = {
        "regions": coverage_regions,
        "byKind": by_kind,
        "modelCount": len(packed_prototypes),
        "nearModels": len(near_models),
        "nearModelsByKind": {kind: sum(model.kind == kind for model in near_models.values()) for kind in KINDS},
        "requestedModels": {kind: len(requested[kind]) for kind in KINDS},
        "missingModelIDs": {kind: sorted(missing[kind]) for kind in KINDS},
        "objectMaxRadiusYards": max_radius,
    }
    packed_prototypes.update(near_models)
    return packed_prototypes, placements, coverage


def _write_fragments(target, blob):
    for offset in range(0, len(blob), BYTES_PER_LITERAL):
        fragment = lua_bytes(blob[offset:offset + BYTES_PER_LITERAL])
        append = f"{target} .. " if offset else ""
        yield f"{target} = {append}{fragment}\n"


def _model_lines(models):
    for file_id, model in sorted(models.items()):
        yield (f'models[{file_id}] = {{kind="{model.kind}",radius={model.radius:.2f},'
               f"vertexCount={model.vertex_count},faceCount={model.face_count},materialCount={model.material_count},"
               f"vertexStep={model.vertex_step:.17g},uvStep={model.uv_step:.17g}"
               f"{',vegetation=true' if model.vegetation else ''}}}\n")
        yield from _write_fragments(f"blobs[{file_id}]", model.packed)


def _tile_lines(tiles):
    for tile, packed in tiles.items():
        yield from _write_fragments(f"tiles[{tile}]", packed)


def _batched_scripts(prefix, header, lines):
    parts = []
    length = len(header)
    index = 0
    for line in lines:
        if len(header) + len(line) > MAX_SCRIPT:
            raise ValueError("object data record is too large for a Lua script")
        if length + len(line) > MAX_SCRIPT:
            yield f"{prefix}_{index:03d}.lua", header + "".join(parts)
            parts = []
            length = len(header)
            index += 1
        parts.append(line)
        length += len(line)
    if parts:
        yield f"{prefix}_{index:03d}.lua", header + "".join(parts)


def scripts_for(models, placements, max_radius):
    header = "-- Generated by tools/pack_objects.py.\nlocal _, ns = ...\n"
    model_header = header + "local models, blobs = ns.objectModels, ns.objectModelBytes\n"
    props = [model for model in models.values() if model.kind == "m2"]
    # Trust the tags only when every prop has one; otherwise the addon keeps
    # its packed-material heuristic for the whole dataset.
    tagged = bool(props) and all(model.vegetation is not None for model in props)
    yield "Scene.lua", header + f"ns.objectMaxRadius = {max_radius:.17g}\n" + (
        "ns.objectVegetationTagged = true\n" if tagged else "")
    yield from _batched_scripts("Models", model_header, _model_lines(models))
    for region, tiles in placements.items():
        tile_header = header + (
            f'local tiles = ns.objectTiles["{region}"] or {{}}\nns.objectTiles["{region}"] = tiles\n'
        )
        yield from _batched_scripts(region, tile_header, _tile_lines(tiles))


def _atomic_write(destination, content):
    with tempfile.NamedTemporaryFile(dir=destination.parent, delete=False) as stream:
        stage = Path(stream.name)
    try:
        stage.write_bytes(content)
        os.replace(stage, destination)
    finally:
        stage.unlink(missing_ok=True)


def pack(placement_dir, model_dir, addon, *, regions=REGIONS, near_model_dir=None):
    models, placements, coverage = collect(placement_dir, model_dir, regions, near_model_dir=near_model_dir)
    if not models:
        print(json.dumps(coverage, indent=2, sort_keys=True))
        raise ValueError("no compatible model prototypes were available")
    object_dir = addon / "Objects"
    object_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".packing-", dir=object_dir) as temporary:
        stage = Path(temporary)
        scripts = stage / "generation"
        scripts.mkdir()
        digest = hashlib.sha256()
        names = []
        for name, text in scripts_for(models, placements, coverage["objectMaxRadiusYards"]):
            names.append(name)
            data = text.encode("ascii")
            digest.update(name.encode("ascii") + b"\0" + data + b"\0")
            (scripts / name).write_bytes(data)
        generation = digest.hexdigest()[:20]
        final = object_dir / generation
        if not final.exists():
            scripts.rename(final)
        elif sorted(path.name for path in final.iterdir()) != sorted(names) \
                or any((scripts / name).read_bytes() != (final / name).read_bytes() for name in names):
            raise ValueError(f"existing object generation is corrupt: {final}")
    lines = ['<Ui xmlns="http://www.blizzard.com/wow/ui/">', '    <Script file="SceneData.lua"/>']
    lines.extend(f'    <Script file="Objects/{generation}/{name}"/>' for name in names)
    manifest = "\n".join(lines + ["</Ui>", ""]).encode("ascii")
    _atomic_write(addon / "Objects.xml", manifest)
    coverage["generation"] = generation
    return coverage


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--placements", type=Path, required=True, help="Directory with one JSON file per physical map")
    parser.add_argument("--models", type=Path, required=True, help="Directory containing wmo/ and m2/ prototypes")
    parser.add_argument("--near-models", type=Path, help="Optional directory containing more detailed wmo/ and m2/ meshes")
    parser.add_argument("--addon", type=Path, default=ADDON)
    parser.add_argument("--coverage", type=Path, help="Optional coverage JSON output")
    options = parser.parse_args()
    if options.near_models and not options.near_models.is_dir():
        parser.error("--near-models must be an existing directory")
    coverage = pack(options.placements, options.models, options.addon, near_model_dir=options.near_models)
    report = json.dumps(coverage, indent=2, sort_keys=True)
    if options.coverage:
        _atomic_write(options.coverage, (report + "\n").encode("utf-8"))
    print(report)


if __name__ == "__main__":
    main()
