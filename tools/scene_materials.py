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
        raise ValueError("Expected a block-compressed BLP2 scenery texture")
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


def pack_cache(addon, originals, selected):
    output = addon / "SceneryMaterials"
    output.mkdir(parents=True, exist_ok=True)
    lines = ["local _, ns = ...", "ns.sceneryMaterials = {"]
    with tempfile.TemporaryDirectory(dir=output) as temp:
        stage = Path(temp)
        for file_id, edge in sorted(selected.items()):
            source = (originals / f"{file_id}.blp").read_bytes()
            payload, full = mip_chain(source, edge)
            (stage / f"{file_id}.blp").write_bytes(payload)
            # Full resolution can be used straight from disk; when trimmed,
            # prefer the client's larger original before the local backup.
            lines.append(f"    [{file_id}] = {1 if full else 2},")
        lines.append("}\n")
        (stage / "SceneryMaterialFiles.lua").write_text("\n".join(lines), encoding="ascii")
        for file_id in selected:
            os.replace(stage / f"{file_id}.blp", output / f"{file_id}.blp")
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
    args = parser.parse_args()
    if args.command == "rank":
        scores = rank_materials(args.placements, args.models)
        args.output.write_text(json.dumps(scores, sort_keys=True))
        if args.ids:
            args.ids.write_text("\n".join(map(str, sorted(selected_materials(scores)))))
    else:
        if args.scores.suffix.casefold() == ".csv":
            with args.scores.open(newline="") as catalog:
                selected = {int(row["file_id"]): int(row["maximum_edge"]) for row in csv.DictReader(catalog)}
        else:
            selected = selected_materials(json.loads(args.scores.read_text()))
        pack_cache(args.addon, args.originals, selected)
