"""Select commonly placed scenery materials for the private local texture cache.

Score a material by its share of a model's surface area and its number of
world placements. Keep separate budgets for architecture and props so neither
a handful of large cities nor thousands of small plants dominate selection.
"""
import argparse
from collections import Counter
import csv
import json
import os
import struct
import tempfile
from pathlib import Path

import numpy as np


class UnsupportedMaterial(ValueError):
    """The source artwork is not a block-compressed BLP2 texture."""


def complete_catalog(base, model_roots):
    """Add every texture used by the meshes to the selected high-detail materials.

    The client may not keep scenery art on disk, and a face without any texture
    is drawn in one flat color. Buildings keep more texels than small props.
    """
    used = {"wmo": set(), "m2": set()}
    for root in model_roots:
        for kind, ids in used.items():
            for path in sorted((root / kind).glob("*.npz")):
                with np.load(path, allow_pickle=False) as mesh:
                    ids.update(int(value) for value in np.unique(mesh["texture_ids"]))
    catalog = {file_id: 256 for file_id in used["m2"]}
    catalog.update((file_id, 512) for file_id in used["wmo"])
    catalog.update(base)
    catalog.pop(0, None)
    return catalog


def read_catalog(path):
    with path.open(newline="") as catalog:
        return {int(row["file_id"]): int(row["maximum_edge"]) for row in csv.DictReader(catalog)}


def blend_usage(model_roots):
    """Map every texture to the blend modes of the faces that use it."""
    usage = {}
    for root in model_roots:
        for path in sorted(root.glob("*/*.npz")):
            with np.load(path, allow_pickle=False) as mesh:
                pairs = np.unique(np.column_stack((mesh["texture_ids"], mesh["blend_modes"])), axis=0)
            for file_id, mode in pairs:
                usage.setdefault(int(file_id), set()).add(int(mode))
    return usage


def without_alpha(data):
    """Drop the alpha of a BC3 texture by rewriting it as BC1, with identical colors.

    BC3 color always has four shades, but BC1 only does so when its first color
    is larger. Swap the two colors and their indices where needed. BC1 sources
    need no change, so return None.
    """
    if data[10] != 7:
        return None
    out = bytearray(data[:1172])
    out[9] = out[10] = 0
    for level, (offset, size) in enumerate(zip(struct.unpack_from("<16I", data, 20),
                                               struct.unpack_from("<16I", data, 84))):
        struct.pack_into("<I", out, 20 + 4 * level, 0)
        struct.pack_into("<I", out, 84 + 4 * level, 0)
        if not size:
            continue
        blocks = np.frombuffer(data, "<u4", size // 4, offset).reshape(-1, 4)
        first, second = blocks[:, 2] & 0xffff, blocks[:, 2] >> 16
        colors, indices = blocks[:, 2].copy(), blocks[:, 3].copy()
        swap = first < second
        colors[swap] = first[swap] << 16 | second[swap]
        indices[swap] ^= 0x55555555
        indices[first == second] = 0
        encoded = np.column_stack((colors, indices)).astype("<u4").tobytes()
        struct.pack_into("<I", out, 20 + 4 * level, len(out))
        struct.pack_into("<I", out, 84 + 4 * level, len(encoded))
        out.extend(encoded)
    return bytes(out)


def rank_materials(placements, models):
    occurrences = {"wmo": Counter(), "m2": Counter()}
    scores = {"wmo": Counter(), "m2": Counter()}
    for path in sorted(placements.glob("*.json")):
        if not path.stem.isdigit():
            continue
        for row in json.loads(path.read_text()):
            occurrences[row[2]][row[0]] += 1
    for kind, counts in occurrences.items():
        for file_id, instances in counts.items():
            path = models / kind / f"{file_id}.npz"
            if not path.is_file():
                continue
            with np.load(path, allow_pickle=False) as mesh:
                face = mesh["vertices"][mesh["triangles"]]
                materials = mesh["texture_ids"]
            area = np.linalg.norm(np.cross(face[:,1]-face[:,0], face[:,2]-face[:,0]), axis=1)
            ids, inverse = np.unique(materials,return_inverse=True)
            values = np.bincount(inverse,weights=area)
            total = values.sum()
            if total > 0:
                for fid, weight in zip(ids, values/total):
                    if fid and weight > 0:
                        scores[kind][int(fid)] += instances * float(weight)
    return scores


def selected_materials(scores):
    ranks = {}
    for kind, count in (("wmo", 250), ("m2", 270)):
        ordered = sorted(scores[kind].items(), key=lambda item: (-item[1], int(item[0])))
        for rank, (key, _) in enumerate(ordered[:count]):
            file_id = int(key)
            # Frequent building finishes and vegetation retain extra source
            # detail. The rest get a complete 512px offline mip chain.
            edge = 1024 if rank < 64 else 512
            ranks[file_id] = max(edge, ranks.get(file_id, 0))
    return ranks


def mip_chain(data, edge):
    """Trim whole native BC1/BC3 mip levels, preserving RGB, alpha and UVs."""
    if len(data) < 148 or data[:4] != b"BLP2" or data[8] != 2 or data[10] not in (0, 1, 7):
        raise UnsupportedMaterial("Expected a block-compressed BLP2 scenery texture")
    w, h = struct.unpack_from("<II", data, 12)
    if not w or not h:
        raise ValueError("Invalid scenery material dimensions")
    offsets = struct.unpack_from("<16I", data, 20)
    sizes = struct.unpack_from("<16I", data, 84)
    levels = []
    for level, (offset, size) in enumerate(zip(offsets, sizes)):
        if not size:
            break
        width, height = max(1, w >> level), max(1, h >> level)
        block = 8 if data[10] == 0 else 16
        if size != ((width + 3)//4) * ((height + 3)//4) * block or offset < 148 or offset + size > len(data):
            raise ValueError("Invalid BLP2 mip extent")
        if max(width, height) <= edge:
            levels.append((width, height, data[offset:offset+size]))
    if not any(sizes[1:]) and sizes[0]:
        # Some authored sheets have a single level, so there is nothing to trim.
        return data, True
    if not levels or levels[-1][:2] != (1, 1):
        raise ValueError("Missing native scenery mip chain")
    out = bytearray(1172)
    out[:12] = data[:12]
    out[11] = int(len(levels) > 1)
    struct.pack_into("<II", out, 12, *levels[0][:2])
    for i, (_, _, layer) in enumerate(levels):
        struct.pack_into("<I", out, 20+4*i, len(out))
        struct.pack_into("<I", out, 84+4*i, len(layer))
        out.extend(layer)
    return bytes(out), max(w,h) <= edge


def pack_cache(addon, originals, selected, skip_unsupported=False, usage=None):
    output = addon / "SceneryMaterials"
    output.mkdir(parents=True, exist_ok=True)
    lines = ["local _, ns = ...", "ns.sceneryMaterials = {"]
    packed, shared = [], []
    with tempfile.TemporaryDirectory(dir=output) as temp:
        stage = Path(temp)
        for file_id, edge in sorted(selected.items()):
            source = (originals / f"{file_id}.blp").read_bytes()
            try:
                payload, full = mip_chain(source, edge)
            except UnsupportedMaterial as error:
                if not skip_unsupported:
                    raise
                print(f"skipped {file_id}: {error}", flush=True)
                continue
            packed.append(file_id)
            modes = (usage or {}).get(file_id, ())
            opaque = without_alpha(payload) if 0 in modes else None
            if opaque and len(modes) > 1:
                (stage / f"{file_id}o.blp").write_bytes(opaque)
                shared.append(file_id)
            elif opaque:
                # The client's own copy has the alpha, so always use this one.
                payload, full = opaque, True
            (stage / f"{file_id}.blp").write_bytes(payload)
            # Full resolution can be used straight from disk; when trimmed,
            # prefer the client's larger original before the local backup.
            lines.append(f"    [{file_id}] = {1 if full else 2},")
        lines.extend(("}", "ns.sceneryOpaque = {"))
        lines.extend(f'    [{file_id}] = "o",' for file_id in shared)
        lines.append("}\n")
        (stage / "SceneryMaterialFiles.lua").write_text("\n".join(lines), encoding="ascii")
        for name in [*map(str, packed), *(f"{file_id}o" for file_id in shared)]:
            os.replace(stage / f"{name}.blp", output / f"{name}.blp")
        os.replace(stage / "SceneryMaterialFiles.lua", addon / "SceneryMaterialFiles.lua")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="command", required=True)
    rank = modes.add_parser("rank")
    rank.add_argument("placements", type=Path)
    rank.add_argument("models", type=Path)
    rank.add_argument("output", type=Path)
    rank.add_argument("--ids", type=Path)
    pack = modes.add_parser("pack")
    pack.add_argument("scores", type=Path)
    pack.add_argument("originals", type=Path)
    pack.add_argument("--addon", type=Path, default=Path(__file__).resolve().parents[1] / "WorldTerrain")
    pack.add_argument("--skip-unsupported", action="store_true",
                      help="Leave textures that are not block-compressed to the client")
    pack.add_argument("--models", type=Path, nargs="+", default=[],
                      help="Converted meshes, used to remove alpha from opaque surfaces")
    catalog = modes.add_parser("catalog", help="List every texture used by the converted meshes")
    catalog.add_argument("base", type=Path)
    catalog.add_argument("output", type=Path)
    catalog.add_argument("models", type=Path, nargs="+")
    catalog.add_argument("--ids", type=Path)
    args = parser.parse_args()
    if args.command == "catalog":
        selected = complete_catalog(read_catalog(args.base), args.models)
        rows = [f"{file_id},{edge}" for file_id, edge in sorted(selected.items())]
        args.output.write_text("\n".join(["file_id,maximum_edge", *rows]) + "\n")
        if args.ids:
            args.ids.write_text("\n".join(map(str, sorted(selected))) + "\n")
    elif args.command == "rank":
        scores = rank_materials(args.placements, args.models)
        args.output.write_text(json.dumps(scores, sort_keys=True))
        if args.ids:
            args.ids.write_text("\n".join(map(str, sorted(selected_materials(scores)))))
    else:
        if args.scores.suffix.casefold() == ".csv":
            selected = read_catalog(args.scores)
        else:
            selected = selected_materials(json.loads(args.scores.read_text()))
        pack_cache(args.addon, args.originals, selected, args.skip_unsupported, blend_usage(args.models))
