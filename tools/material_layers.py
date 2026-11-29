"""Pack close-range samples of native terrain material IDs and blend weights.

Inputs are split ADT texture metadata with matching root ADTs and WDTs.
Only texture references, repeat scales and coarse coverage are emitted.
"""

import argparse
import hashlib
import itertools
import json
import os
import struct
import tempfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

if __package__:
    from .build_terrain import REGIONS, chunks, lua_bytes, tile_ids
    from .pack_objects import _atomic_write, _batched_scripts
else:
    from build_terrain import REGIONS, chunks, lua_bytes, tile_ids
    from pack_objects import _atomic_write, _batched_scripts


ADDON = Path(__file__).resolve().parents[1] / "WorldTerrain"
CHUNK_SIDE = 16
CHUNK_COUNT = CHUNK_SIDE ** 2
HEADER_BYTES = CHUNK_COUNT * 2
BIG_ALPHA = 0x04
HEIGHT_TEXTURES = 0x80
USE_ALPHA = 0x100
COMPRESSED_ALPHA = 0x200
DO_NOT_FIX_ALPHA = 0x8000


def decode_alpha(data, width, *, packed, compressed):
    """Decode an MCAL mask to separate byte weights without changing axes."""
    pixel_count = width ** 2
    if compressed:
        decoded = bytearray()
        position = 0
        while len(decoded) < pixel_count:
            if position >= len(data):
                raise ValueError("truncated alpha RLE")
            command = data[position]
            position += 1
            run = command & 127
            if run == 0 or len(decoded) + run > pixel_count:
                raise ValueError("invalid alpha RLE run")
            repeat = command & 128
            count = 1 if repeat else run
            if position + count > len(data):
                raise ValueError("truncated alpha RLE payload")
            if repeat:
                decoded.extend(bytes([data[position]]) * run)
            else:
                decoded.extend(data[position:position + count])
            position += count
        flat = np.frombuffer(decoded, dtype=np.uint8)
    elif packed:
        if len(data) < pixel_count // 2:
            raise ValueError("truncated 4-bit alpha mask")
        source = np.frombuffer(data, dtype=np.uint8, count=pixel_count // 2)
        flat = np.empty(pixel_count, dtype=np.uint8)
        flat[::2] = (source & 15) * 17
        flat[1::2] = (source >> 4) * 17
    else:
        if len(data) < pixel_count:
            raise ValueError("truncated 8-bit alpha mask")
        flat = np.frombuffer(data, dtype=np.uint8, count=pixel_count)
    return flat.reshape(width, width)


def _layer_weights(alpha, modern):
    weights = np.empty((len(alpha) + 1, *alpha.shape[1:]), dtype=np.float32)
    if modern:
        weights[0] = np.maximum(255 - alpha.sum(axis=0, dtype=np.int16), 0)
        weights[1:] = alpha
    else:
        # Older compositors put a succession of alpha-blended layers over
        # the base color. A later layer attenuates all earlier layers.
        remaining = np.full(alpha.shape[1:], 255, dtype=np.float32)
        for index in range(len(alpha) - 1, -1, -1):
            opacity = alpha[index].astype(np.float32) / 255
            weights[index + 1] = remaining * opacity
            remaining *= 1 - opacity
        weights[0] = remaining
    return weights


def _sample_materials(layers, alpha, modern, side):
    weights = _layer_weights(alpha, modern)
    width = weights.shape[1]
    if width < side:
        repeat = side // width
        weights = weights.repeat(repeat, axis=1).repeat(repeat, axis=2)
        width = side
    block = width // side
    averaged = weights.reshape(len(layers), side, block, side, block).mean(axis=(2, 4))
    combined = {}
    for index, layer in enumerate(layers):
        if layer is None:
            continue
        if layer in combined:
            combined[layer] += averaged[index]
        else:
            combined[layer] = averaged[index]
    palette = list(combined)
    if not palette:
        return None
    samples = np.stack(list(combined.values())).reshape(len(palette), side ** 2)
    if not np.any(samples):
        return None
    if len(palette) == 1:
        return _encode_chunk(palette, np.zeros(side ** 2, dtype=np.uint8))
    order = np.argsort(-samples, axis=0, kind="stable")
    first, second = order[0], order[1]
    top, next_ = samples[first, np.arange(side ** 2)], samples[second, np.arange(side ** 2)]
    blend = np.divide(next_, top + next_, out=np.zeros_like(top), where=top > 0)
    # Omit second materials whose contribution rounds to zero even at the
    # finer of the two available quantization scales.
    used = np.unique(np.concatenate((first, second[blend >= 0.5 / 62])))
    compact = [palette[index] for index in used]
    if len(compact) == 1:
        return _encode_chunk(compact, np.zeros(side ** 2, dtype=np.uint8))
    wide = len(compact) > 4
    radix = 8 if wide else 4
    remap = np.full(len(palette), 0, dtype=np.uint16)
    remap[used] = np.arange(len(used))
    opacity = np.rint(blend * (62 if wide else 30)).astype(np.uint16)
    code = remap[first] + np.where(opacity > 0, remap[second], 0) * radix + opacity * radix ** 2
    return _encode_chunk(compact, code.astype("<u2" if wide else "u1"))


def _encode_chunk(palette, codes):
    if len(palette) == 1:
        return palette, 0, b""
    if np.all(codes == codes[0]):
        return palette, 0, codes[:1].tobytes()
    raw = codes.tobytes()
    stride = codes.dtype.itemsize
    packed = bytearray(b"\0")
    position = 0
    for code, group in itertools.groupby(codes):
        position += sum(1 for _ in group)
        packed.append(position)
        packed.extend(int(code).to_bytes(stride, "little"))
        packed[0] += 1
    if len(packed) < len(raw) * 3 / 4:
        return palette, 3, bytes(packed)
    return palette, 1, raw


def _header_fields(data, tag_needed):
    fields, entries = {}, []
    for tag, payload in chunks(data):
        if tag == tag_needed:
            entries.append(payload)
        elif tag in ("MVER", "MDID", "MTEX", "MTXP", "MAMP"):
            fields[tag] = payload
    if len(fields.get("MVER", b"")) != 4 or struct.unpack("<I", fields["MVER"])[0] != 18:
        raise ValueError("only ADT version 18 is supported")
    return fields, entries


def _texture_references(fields, listfile):
    if "MDID" in fields:
        file_ids = [file_id for file_id, in struct.iter_unpack("<I", fields["MDID"])]
    elif "MTEX" in fields:
        names = bytes(fields["MTEX"]).rstrip(b"\0").split(b"\0")
        file_ids = [listfile.get(name.decode("utf-8", "replace").replace("\\", "/").casefold(), 0)
                    for name in names]
    else:
        file_ids = []
    flags = [value[0] for value in struct.iter_unpack("<4I", fields.get("MTXP", b""))]
    # These build-71139 entries are six-face sky reflection cubemaps. They
    # modulate water/sky reflections; projecting them as ground would paint
    # a strip of sky across the map.
    reflection_cubes = {303951, 303952}
    return [(file_id, (flags[index] >> 4) & 15 if index < len(flags) else 0)
            if file_id and file_id not in reflection_cubes else None
            for index, file_id in enumerate(file_ids)]


def _sample_chunk(data, root_flags, textures, modern, width, side):
    subparts = dict(chunks(data))
    layers = list(struct.iter_unpack("<IIIi", subparts.get("MCLY", b"")))
    if not layers:
        return None
    if len(layers) > 8 or any(row[0] >= len(textures) for row in layers):
        raise ValueError("invalid texture layer index or count")
    materials = [textures[index] for index, _, _, _ in layers]
    if len(layers) == 1:
        if materials[0] is not None:
            return materials, 0, b""
        return None
    alpha = subparts.get("MCAL", memoryview(b""))
    masks = np.zeros((len(layers) - 1, width, width), dtype=np.uint8)
    offsets = [offset for _, flags, offset, _ in layers[1:] if flags & (USE_ALPHA | COMPRESSED_ALPHA)]
    if offsets != sorted(set(offsets)) or (offsets and offsets[-1] >= len(alpha)):
        raise ValueError("invalid or overlapping MCAL offsets")
    following = dict(zip(offsets, [*offsets[1:], len(alpha)]))
    for index, (_, flags, offset, _) in enumerate(layers[1:]):
        if flags & (USE_ALPHA | COMPRESSED_ALPHA):
            source = alpha[offset:following[offset]]
            compressed = bool(flags & COMPRESSED_ALPHA)
            masks[index] = decode_alpha(source, width, packed=not modern, compressed=compressed)
            if not modern and not root_flags & DO_NOT_FIX_ALPHA:
                masks[index, :, -1] = masks[index, :, -2]
                masks[index, -1, :] = masks[index, -2, :]
    return _sample_materials(materials, masks, modern, side)


def parse_texture_tile(tex, root, wdt_flags, side=8, listfile=None):
    if side not in (4, 8):
        raise ValueError("sample side must be 4 or 8")
    _, root_chunks = _header_fields(root, "MCNK")
    fields, tex_chunks = _header_fields(tex, "MCNK")
    if len(root_chunks) != CHUNK_COUNT or len(tex_chunks) != CHUNK_COUNT:
        raise ValueError("incomplete MCNK grid")
    textures = _texture_references(fields, listfile or {})
    modern = bool(wdt_flags & (BIG_ALPHA | HEIGHT_TEXTURES))
    mamp = fields.get("MAMP")
    downscale = mamp[0] if mamp else 0
    if downscale > 3:
        raise ValueError("invalid MAMP alpha downscale")
    width = 64 >> downscale
    output, seen = [None] * CHUNK_COUNT, set()
    for root_chunk, tex_chunk in zip(root_chunks, tex_chunks, strict=True):
        flags, x, y = struct.unpack_from("<III", root_chunk)
        if x >= CHUNK_SIDE or y >= CHUNK_SIDE or (x, y) in seen:
            raise ValueError("invalid or duplicated MCNK coordinate")
        seen.add((x, y))
        output[y * CHUNK_SIDE + x] = _sample_chunk(tex_chunk, flags, textures, modern, width, side)
    return output


def pack_tile(chunk_samples, materials):
    blob = bytearray(HEADER_BYTES)
    for index, entry in enumerate(chunk_samples):
        if entry is None:
            continue
        local_palette, mode, codes = entry
        struct.pack_into("<H", blob, index * 2, len(blob))
        blob.append(len(local_palette) | mode << 4)
        for material in local_palette:
            material_id = materials.setdefault(material, len(materials) + 1)
            if material_id > 65535:
                raise ValueError("too many distinct terrain material references")
            blob.extend(struct.pack("<H", material_id))
        blob.extend(codes)
    return bytes(blob) if len(blob) > HEADER_BYTES else None


def _load_listfile(path):
    if not path:
        return {}
    rows = {}
    with path.open(encoding="utf-8") as stream:
        for line in stream:
            file_id, delimiter, name = line.strip().partition(";")
            if delimiter and file_id.isdigit():
                rows[name.replace("\\", "/").casefold()] = int(file_id)
    return rows


_listfile = {}


def _worker_setup(listfile):
    global _listfile
    _listfile = listfile


def _parse_path(task):
    region, tile, path, wdt_flags, side = task
    try:
        return region, tile, parse_texture_tile(path.with_suffix(".tex").read_bytes(),
                                               path.with_suffix(".adt").read_bytes(), wdt_flags, side, _listfile)
    except (ValueError, struct.error) as error:
        raise ValueError(f"{region} terrain tile {tile}: {error}") from error


def read_details(raw, side, jobs, listfile, regions=REGIONS):
    materials, tiles, stats = {}, {}, {}
    tasks = []
    for key, _, _, _, wdt_id in regions:
        directory = raw / str(wdt_id)
        world = (directory / "root.wdt").read_bytes()
        flags = struct.unpack_from("<I", dict(chunks(world))["MPHD"])[0]
        sector_ids = tile_ids(world)
        tiles[key] = {}
        stats[key] = {"terrainTiles": len(sector_ids), "detailedTiles": 0, "missing": [], "empty": []}
        for tile in sorted(sector_ids):
            path = directory / f"{tile}.adt"
            if path.is_file() and path.with_suffix(".tex").is_file():
                tasks.append((key, tile, path, flags, side))
            else:
                stats[key]["missing"].append(tile)
    if jobs == 1:
        _worker_setup(listfile)
        results = map(_parse_path, tasks)
        pool = None
    else:
        pool = ProcessPoolExecutor(max_workers=jobs, initializer=_worker_setup, initargs=(listfile,))
        results = pool.map(_parse_path, tasks, chunksize=2)
    try:
        for region, tile, samples in results:
            packed = pack_tile(samples, materials)
            if packed is None:
                stats[region]["empty"].append(tile)
            else:
                tiles[region][tile] = packed
                stats[region]["detailedTiles"] += 1
    finally:
        if pool:
            pool.shutdown(cancel_futures=True)
    return materials, tiles, stats


def make_scripts(materials, tiles, sample_side):
    header = "-- Generated by tools/material_layers.py. Native texture references only.\nlocal _, ns = ...\n"
    yield "Config.lua", header + f"ns.detailSampleSide = {sample_side}\n"
    layer_header = header + "local ids, repeats = ns.detailFiles, ns.detailRepeats\n"
    lines = (f"ids[{index}], repeats[{index}] = {file_id}, {128 / 2**exponent:.17g}\n"
             for (file_id, exponent), index in materials.items())
    yield from _batched_scripts("Palette", layer_header, lines)
    for region, sources in tiles.items():
        region_header = header + (f'local tiles = ns.detailTiles["{region}"] or {{}}\n'
                                  f'ns.detailTiles["{region}"] = tiles\n')
        lines = (f"tiles[{tile}] = {lua_bytes(blob)}\n" for tile, blob in sources.items())
        yield from _batched_scripts(region, region_header, lines)


def write_detail_files(addon, materials, tiles, side):
    if not materials or not any(tiles.values()):
        raise ValueError("no terrain material metadata was available")
    output = addon / "Details"
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".packing-", dir=output) as temporary:
        stage = Path(temporary) / "generation"
        stage.mkdir()
        digest = hashlib.sha256()
        names = []
        for name, script in make_scripts(materials, tiles, side):
            data = script.encode("ascii")
            digest.update(name.encode("ascii") + b"\0" + data + b"\0")
            names.append(name)
            (stage / name).write_bytes(data)
        generation = digest.hexdigest()[:20]
        target = output / generation
        if not target.exists():
            stage.rename(target)
        elif sorted(path.name for path in target.iterdir()) != sorted(names) or any(
                (stage / name).read_bytes() != (target / name).read_bytes() for name in names):
            raise ValueError(f"existing detail generation is corrupt: {target}")
    lines = ['<Ui xmlns="http://www.blizzard.com/wow/ui/">', '    <Script file="DetailData.lua"/>']
    lines.extend(f'    <Script file="Details/{generation}/{name}"/>' for name in names)
    _atomic_write(addon / "Details.xml", "\n".join(lines + ["</Ui>", ""]).encode("ascii"))
    return generation


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw", required=True, type=Path, help="Directory with one subdirectory per WDT")
    parser.add_argument("--addon", default=ADDON, type=Path)
    parser.add_argument("--sample-side", default=8, choices=(4, 8), type=int)
    parser.add_argument("--jobs", default=min(4, os.cpu_count() or 1), type=int)
    parser.add_argument("--listfile", type=Path, help="Optional FileDataID;path list for unindexed MTEX names")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    materials, tiles, stats = read_details(args.raw, args.sample_side, args.jobs, _load_listfile(args.listfile))
    generation = write_detail_files(args.addon, materials, tiles, args.sample_side)
    report = {
        "sampleSide": args.sample_side,
        "generation": generation,
        "regions": stats,
        "materialReferences": len(materials),
        "terrainTiles": sum(region["terrainTiles"] for region in stats.values()),
        "detailedTiles": sum(region["detailedTiles"] for region in stats.values()),
        "packedBytes": sum(len(blob) for region in tiles.values() for blob in region.values()),
    }
    text = json.dumps(report, indent=2)
    if args.report:
        _atomic_write(args.report, (text + "\n").encode("utf-8"))
    print(text)


if __name__ == "__main__":
    main()
