"""Resolve exterior child placement references from a local scene archive.

Reads placement headers and group references only. Writes a separate region
index containing asset IDs and transforms. Does not edit or copy model files.
"""
import argparse
from collections import Counter
from dataclasses import dataclass
from functools import lru_cache
import json
import math
from pathlib import Path
import struct
import tempfile

import numpy as np

if __package__:
    from .build_terrain import REGIONS, chunks, tile_ids
else:
    from build_terrain import REGIONS, chunks, tile_ids


EXTERIOR = 0x8
INTERIOR = 0x2000
DIRECT_FILE_ID = 0x8
HAS_SCALE = 0x4
SELECT_MULTIPLE_SETS = 0x80
WMO_PLACEMENT = struct.Struct("<II12f4H")
M2_PLACEMENT = struct.Struct("<II6f2H")
DOODAD = struct.Struct("<I3f4ffI")
DOODAD_SET = struct.Struct("<20sIII")


@dataclass(frozen=True)
class Attachment:
    index: int
    file_id: int
    offset: tuple
    quaternion: tuple
    scale: float


@dataclass(frozen=True)
class Parent:
    file_id: int
    spawn_id: int
    origin: tuple
    angles: tuple
    scale: float
    sets: tuple


def placement_sets(flags, field, ranges, indices):
    """Resolve the default set and each verified instance-specific set."""
    if not flags & SELECT_MULTIPLE_SETS:
        return (0, field) if field else (0,)
    if field >= len(ranges):
        raise ValueError("Missing MWDR range")
    first, last = ranges[field]
    if not 0 <= first <= last < len(indices):
        raise ValueError("Invalid MWDR range")
    return tuple(dict.fromkeys((0, *indices[first:last + 1])))


@lru_cache(maxsize=512)
def rotation_matrix(angles):
    """Convert placement pitch, yaw, roll to a rotation in model axes."""
    pitch, yaw, roll = map(math.radians, angles)
    cp, cy, cr = math.cos(pitch), math.cos(yaw), math.cos(roll)
    sp, sy, sr = math.sin(pitch), math.sin(yaw), math.sin(roll)
    return np.array([
        [cy * cp, cy * sp * sr - sy * cr, cy * sp * cr + sy * sr],
        [sy * cp, sy * sp * sr + cy * cr, sy * sp * cr - cy * sr],
        [-sp, cp * sr, cp * cr],
    ])


def quaternion_matrix(quaternion):
    norm = math.hypot(*quaternion)
    if not math.isfinite(norm) or norm < 1e-8:
        raise ValueError("Invalid child orientation")
    x, y, z, w = (part / norm for part in quaternion)
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
        [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
        [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)],
    ])


def placement_angles(matrix):
    horizontal = math.hypot(matrix[0, 0], matrix[1, 0])
    pitch = math.atan2(-matrix[2, 0], horizontal)
    if horizontal > 1e-8:
        yaw = math.atan2(matrix[1, 0], matrix[0, 0])
        roll = math.atan2(matrix[2, 1], matrix[2, 2])
    else:
        yaw = math.atan2(-matrix[0, 1], matrix[1, 1])
        roll = 0
    return tuple(map(math.degrees, (pitch, yaw, roll)))


def pose(parent, attachment, spawn_id):
    basis = rotation_matrix(parent.angles)
    south, east, up = basis @ (np.array(attachment.offset) * parent.scale)
    angles = placement_angles(basis @ quaternion_matrix(attachment.quaternion))
    raw_scale = round(1024 * parent.scale * attachment.scale)
    if not 0 < raw_scale <= 65535:
        raise ValueError("Unrepresentable child scale")
    px, py, pz = parent.origin
    return attachment.file_id, spawn_id, "m2", px + east, py + up, pz + south, *angles, raw_scale


def normalized_path(name):
    path = name.replace("\\", "/").strip().lower()
    return path[:-4] + ".m2" if path.endswith(".mdx") else path


def collect_exterior(data, read, names, issues=None):
    """Return per-set child references; exclude groups not explicitly exterior."""
    if issues is None:
        issues = Counter()
    root = dict(chunks(data))
    definitions = tuple(DOODAD.iter_unpack(root.get("MODD", b"")))
    sets = tuple(DOODAD_SET.iter_unpack(root.get("MODS", b"")))
    if not definitions or not sets:
        return ()
    group_count = struct.unpack_from("<I", root["MOHD"], 4)[0]
    if len(root.get("GFID", b"")) < group_count * 4:
        raise ValueError("Missing authoritative group file IDs")
    groups = root["GFID"][:group_count * 4]
    exterior_refs = set()
    for (file_id,) in struct.iter_unpack("<I", groups):
        if not file_id:
            issues["unresolved groups"] += 1
            continue
        try:
            group = dict(chunks(read(file_id)))["MOGP"]
            flags = struct.unpack_from("<I", group, 8)[0]
            if flags & EXTERIOR and not flags & INTERIOR:
                for tag, payload in chunks(group[68:]):
                    if tag == "MODR":
                        exterior_refs.update(index for (index,) in struct.iter_unpack("<H", payload))
        except (KeyError, ValueError, OSError, struct.error):
            issues["unreadable groups"] += 1

    model_ids = tuple(value for (value,) in struct.iter_unpack("<I", root.get("MODI", b"")))
    legacy = bytes(root.get("MODN", b""))
    attachments = {}
    for index in sorted(exterior_refs):
        if index >= len(definitions):
            issues["invalid child references"] += 1
            continue
        fields = definitions[index]
        name_index = fields[0] & 0x00FFFFFF
        file_id = None
        if model_ids and name_index < len(model_ids):
            file_id = model_ids[name_index]
        elif not model_ids and name_index < len(legacy):
            end = legacy.find(b"\0", name_index)
            if end >= 0:
                path = legacy[name_index:end].decode("utf-8", "replace")
                file_id = names.get(normalized_path(path))
        if file_id:
            position, quaternion, scale = fields[1:4], fields[4:8], fields[8]
            if all(map(math.isfinite, (*position, *quaternion, scale))) and scale > 0:
                attachments[index] = Attachment(index, file_id, position, quaternion, scale)
            else:
                issues["invalid child transforms"] += 1
        else:
            issues["unresolved model references"] += 1

    result = []
    for _, start, count, _ in sets:
        if start + count > len(definitions):
            issues["invalid placement sets"] += 1
            result.append(())
        else:
            result.append(tuple(item for index, item in attachments.items() if start <= index < start + count))
    return tuple(result)


def read_parents(folder, issues):
    parents = {}
    occupied = set()
    tiles = tile_ids((folder / "root.wdt").read_bytes())
    for tile in sorted(tiles):
        path = folder / f"{tile}.obj"
        sections = dict(chunks(path.read_bytes()))
        for row in M2_PLACEMENT.iter_unpack(sections.get("MDDF", b"")):
            occupied.add(row[1])
        ranges = tuple(struct.iter_unpack("<II", sections.get("MWDR", b"")))
        indices = tuple(number for (number,) in struct.iter_unpack("<H", sections.get("MWDS", b"")))
        for row in WMO_PLACEMENT.iter_unpack(sections.get("MODF", b"")):
            file_id, spawn_id, flags, selected, scale = row[0], row[1], row[-4], row[-3], row[-1]
            occupied.add(spawn_id)
            # A server-controlled building can choose doodad sets at runtime.
            if not flags & DIRECT_FILE_ID or flags & 1:
                issues["unresolved or server-controlled parents"] += 1
                continue
            if spawn_id in parents:
                continue
            try:
                sets = placement_sets(flags, selected, ranges, indices)
            except ValueError:
                issues["unresolved instance sets"] += 1
                continue
            parent_scale = scale / 1024 if flags & HAS_SCALE else 1
            if parent_scale > 0 and all(map(math.isfinite, row[2:8])):
                parents[spawn_id] = Parent(file_id, spawn_id, row[2:5], row[5:8], parent_scale, sets)
            else:
                issues["invalid parent transforms"] += 1
    return parents.values(), occupied


def load_names(listfile):
    if listfile is None:
        return {}
    names = {}
    with listfile.open(encoding="utf-8") as source:
        for line in source:
            file_id, sep, name = line.rstrip().partition(";")
            if sep and file_id.isdecimal() and name.lower().endswith((".m2", ".mdx")):
                names[normalized_path(name)] = int(file_id)
    return names


def export(cache, output, read, names):
    output.mkdir(parents=True, exist_ok=True)
    issues, models = Counter(), Counter()

    @lru_cache(maxsize=None)
    def attachments(file_id):
        try:
            return collect_exterior(read(file_id), read, names, issues)
        except (KeyError, ValueError, OSError, struct.error):
            issues["unreadable or unsupported roots"] += 1
            return ()

    with tempfile.TemporaryDirectory(dir=output) as staging:
        staging = Path(staging)
        for _, title, world, _, wdt_id in REGIONS:
            parents, occupied = read_parents(cache / str(wdt_id), issues)
            children, next_id = [], 0xFFFFFFFF
            for parent in parents:
                by_set = attachments(parent.file_id)
                if not by_set:
                    continue
                seen = set()
                for selected in parent.sets:
                    if selected >= len(by_set):
                        issues["invalid selected sets"] += 1
                        continue
                    for child in by_set[selected]:
                        if child.index in seen:
                            continue
                        seen.add(child.index)
                        while next_id in occupied:
                            next_id -= 1
                        try:
                            record = pose(parent, child, next_id)
                        except ValueError:
                            issues["unrepresentable child transforms"] += 1
                            continue
                        children.append(record)
                        models[child.file_id] += 1
                        next_id -= 1
            (staging / f"{world}.json").write_text(json.dumps(children, separators=(",", ":"), allow_nan=False))
            print(f"{title}: {len(children)} exterior attachments", flush=True)
        ids = [str(file_id) for file_id, _ in models.most_common()]
        (staging / "m2-ids.txt").write_text("\n".join(ids))
        stats = dict(issues, models=len(models), placements=sum(models.values()))
        (staging / "summary.json").write_text(json.dumps(stats, indent=2) + "\n")
        for file in staging.iterdir():
            file.replace(output / file.name)
    print(json.dumps(stats, sort_keys=True), flush=True)


def merge_indices(direct, children, output):
    """Combine per-region placement files and rebuild frequency-ranked manifests."""
    if output.resolve() in {direct.resolve(), children.resolve()}:
        raise ValueError("The merged index needs its own destination")
    sources = {path.name for path in direct.glob("*.json") if path.stem.isdecimal()}
    attachments = {path.name for path in children.glob("*.json") if path.stem.isdecimal()}
    if not sources or sources != attachments:
        raise ValueError("Direct and child indexes must describe the same map IDs")
    existing = {path.name for path in output.glob("*.json") if path.stem.isdecimal()}
    if existing - sources:
        raise ValueError("The merged destination contains unrelated maps")

    output.mkdir(parents=True, exist_ok=True)
    models = {"m2": Counter(), "wmo": Counter()}
    with tempfile.TemporaryDirectory(dir=output) as staging:
        staging = Path(staging)
        for name in sorted(sources, key=lambda filename: int(Path(filename).stem)):
            placements, seen = [], set()
            for folder in (direct, children):
                source = folder / name
                records = json.loads(source.read_text())
                if not isinstance(records, list):
                    raise ValueError(f"Expected placement array in {source}")
                for row in records:
                    if not isinstance(row, list) or len(row) != 10:
                        raise ValueError(f"Invalid placement record in {source}")
                    file_id, spawn_id, kind = row[:3]
                    if (type(file_id) is not int or not 0 < file_id <= 0xFFFFFFFF
                        or type(spawn_id) is not int or not 0 <= spawn_id <= 0xFFFFFFFF
                        or kind not in ("m2", "wmo")):
                        raise ValueError(f"Invalid asset ID, spawn ID or model type in {source}")
                    if spawn_id in seen:
                        raise ValueError(f"Duplicate spawn ID {spawn_id} in map {name}")
                    seen.add(spawn_id)
                    models[kind][file_id] += 1
                    placements.append(row)
            (staging / name).write_text(json.dumps(placements, separators=(",", ":"), allow_nan=False))
        if models["m2"].keys() & models["wmo"].keys():
            raise ValueError("An asset ID was used as both model types")
        for kind, counts in models.items():
            ids = sorted(counts, key=lambda file_id: (-counts[file_id], file_id))
            (staging / f"{kind}-ids.txt").write_text("\n".join(map(str, ids)))
        for file in staging.iterdir():
            file.replace(output / file.name)
    return {kind: {"models": len(counts), "placements": sum(counts.values())}
            for kind, counts in models.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client", type=Path, nargs="?")
    parser.add_argument("library", type=Path, nargs="?")
    parser.add_argument("cache", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("--listfile", type=Path, help="Optional name-to-ID index for legacy paths")
    parser.add_argument("--merge-indexes", type=Path, nargs=3, metavar=("DIRECT", "CHILDREN", "OUTPUT"),
                        help="Merge existing placement indexes without rereading the game archive")
    args = parser.parse_args()
    extraction = (args.client, args.library, args.cache, args.output)
    if args.merge_indexes:
        if any(extraction) or args.listfile is not None:
            parser.error("--merge-indexes takes the place of extraction arguments")
        print(json.dumps(merge_indices(*args.merge_indexes), sort_keys=True))
    else:
        if not all(extraction):
            parser.error("extraction needs client, library, cache and output")
        from read_client import ClientArchive
        archive = ClientArchive(args.library, args.client)
        try:
            export(args.cache, args.output, archive.read, load_names(args.listfile))
        finally:
            archive.close()
