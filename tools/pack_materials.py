"""Build mipmapped surface-detail textures from a private Forever installation.

Input is a directory of authenticated, decoded build-native BLP files named
<FileDataID>.blp. The master palette in Details.xml selects the exact subset.
Derive a signed detail field from the original RGB. Its alpha represents
local contrast, allowing highlights and shadows to blend into the map colors.
"""
import argparse
from concurrent.futures import ProcessPoolExecutor
import hashlib
import io
from pathlib import Path
import re
import struct
import tempfile
import xml.etree.ElementTree as ET
import zlib

import numpy as np
from PIL import Image, ImageFilter


def decode_blte(data):
    if data[:4] != b"BLTE" or len(data) < 9:
        raise ValueError("Not a BLTE container")
    header = int.from_bytes(data[4:8], "big")

    def unpack(chunk):
        if chunk[:1] == b"N":
            return chunk[1:]
        if chunk[:1] == b"Z":
            return zlib.decompress(chunk[1:])
        raise ValueError("Unsupported BLTE chunk encoding")

    if not header:
        return unpack(data[8:])
    count = int.from_bytes(data[9:12], "big")
    if header != 12 + 24 * count or header > len(data) or data[8] != 15:
        raise ValueError("Invalid BLTE block directory")
    pos = header
    decoded = []
    for index in range(count):
        length, expected, checksum = struct.unpack_from(">II16s", data, 12 + 24*index)
        chunk = data[pos:pos+length]
        if len(chunk) != length or hashlib.md5(chunk).digest() != checksum:
            raise ValueError("BLTE chunk checksum mismatch")
        raw = unpack(chunk)
        if len(raw) != expected:
            raise ValueError("BLTE chunk size mismatch")
        decoded.append(raw)
        pos += length
    if pos != len(data):
        raise ValueError("Unexpected BLTE trailing bytes")
    return b"".join(decoded)


def _bc3_detail(signal):
    """Pack contrast into standard BC3 alpha; black/white endpoints carry sign."""
    h, w = signal.shape
    tiled = np.pad(signal, ((0, (-h) % 4), (0, (-w) % 4)), mode="wrap")
    cells = tiled.reshape(tiled.shape[0] // 4, 4, tiled.shape[1] // 4, 4)
    cells = cells.transpose(0, 2, 1, 3).reshape(-1, 16)
    # At midtone a dark sample needs more alpha than a light one to make an
    # equal and opposite change. Limit extreme contrasts in the source art.
    opacity = np.where(cells < 0, -cells * 1.18, cells * 0.70)
    alpha = np.rint(np.clip(opacity, 0, 0.85) * 255).astype(np.uint32)
    hi, lo = alpha.max(axis=1), alpha.min(axis=1)
    width = np.maximum(hi - lo, 1)[:, None]
    rank = ((7 * (hi[:, None] - alpha) + width // 2) // width)
    codes = np.where(rank == 0, 0, np.where(rank == 7, 1, rank + 1)).astype(np.uint64)
    bits = (codes << (3 * np.arange(16, dtype=np.uint64))).sum(axis=1, dtype=np.uint64)
    dark = (cells < 0).astype(np.uint32)
    signs = (dark << (2 * np.arange(16, dtype=np.uint32))).sum(axis=1, dtype=np.uint32)
    blocks = np.zeros((len(cells), 16), dtype=np.uint8)
    blocks[:, 0], blocks[:, 1] = hi, lo
    blocks[:, 2:8] = bits.astype("<u8").view(np.uint8).reshape(-1,8)[:,:6]
    blocks[:, 8:10] = 255  # 0xffff white followed by 0x0000 black.
    blocks[:, 12:16] = signs.astype("<u4").view(np.uint8).reshape(-1,4)
    return blocks.tobytes()


def grain_blp(data):
    if data[:4] != b"BLP2":
        raise ValueError("Expected a native BLP2 terrain texture")
    with Image.open(io.BytesIO(data)) as source:
        # Convert RGB before computing luminance. Source alpha often stores
        # specularity, and is unrelated to opacity on the map.
        image = source.convert("RGB").convert("L")
    w, h = image.size
    if max(w, h) > 1024 or min(w, h) < 1:
        raise ValueError("Unsupported planar ground material dimensions")
    pixels = np.asarray(image)
    radius = max(1, min(w, h) // 14)
    pad = 3 * radius
    wrapped = Image.fromarray(np.pad(pixels, pad, mode="wrap"))
    blurred = np.asarray(wrapped.filter(ImageFilter.GaussianBlur(radius)), dtype=np.float32)
    filtered = blurred[pad:pad+h, pad:pad+w] / 255
    luminance = pixels.astype(np.float32) / 255
    baseline = 0.55 * luminance.mean() + 0.45 * filtered
    signal = (luminance - baseline) / (baseline + 0.10)
    signal -= signal.mean()
    header = bytearray(1172)
    struct.pack_into("<4sI4BII", header, 0, b"BLP2", 1, 2, 8, 7, int(max(w,h)>1), w, h)
    level = 0
    while True:
        payload = _bc3_detail(signal)
        struct.pack_into("<I", header, 20+4*level, len(header))
        struct.pack_into("<I", header, 84+4*level, len(payload))
        header.extend(payload)
        if max(w, h) == 1:
            break
        # Average the signed signal before encoding its sign and opacity:
        # the distant mips converge toward transparent over the native map.
        w, h = max(1, w//2), max(1, h//2)
        signal = np.asarray(Image.fromarray(signal).resize((w,h), Image.Resampling.BOX))
        level += 1
    return bytes(header)


def _write_material(arguments):
    source, dest = arguments
    dest.write_bytes(grain_blp(source.read_bytes()))


def required_ids(addon):
    refs=set()
    for elem in ET.parse(addon/"Details.xml").getroot():
        file=Path(elem.attrib["file"])
        if file.name.startswith("Palette_"):
            refs.update(map(int,re.findall(r"= (\d+), \d+\s*$",(addon/file).read_text(),flags=re.M)))
    if not refs:
        raise ValueError("Empty material palette")
    return sorted(refs)


def pack(addon, sources):
    ids=required_ids(addon)
    missing=[fid for fid in ids if not (sources/f"{fid}.blp").is_file()]
    if missing:
        raise ValueError(f"Missing {len(missing)} original textures (first ID {missing[0]})")
    dest=addon/"Materials"
    dest.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest) as stage:
        folder=Path(stage)
        jobs = [(sources/f"{fid}.blp", folder/f"{fid}.blp") for fid in ids]
        with ProcessPoolExecutor(max_workers=4) as pool:
            list(pool.map(_write_material, jobs, chunksize=4))
        for fid in ids:
            (folder/f"{fid}.blp").replace(dest/f"{fid}.blp")
    manifest="local _, ns = ...\nns.bundledTerrainDetailGrain = true\nns.bundledTerrainMaterials = {\n"
    manifest+="".join(f"    [{fid}] = true,\n" for fid in ids)
    (addon/"MaterialFiles.lua").write_text(manifest+"}\n",encoding="ascii")
    print(f"{len(ids)} native-resolution terrain detail textures packaged",flush=True)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sources",type=Path)
    parser.add_argument("--addon",type=Path,default=Path(__file__).resolve().parents[1]/"WorldTerrain")
    args=parser.parse_args()
    pack(args.addon,args.sources)
