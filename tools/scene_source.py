"""Convert local client placement records and static render surfaces to map meshes.

Usage: run with --help. The terrain cache comes from read_client.py. Derived
surfaces omit animation, particle systems and collision-only triangles.
"""
import argparse
from collections import Counter
from functools import lru_cache
from io import BytesIO
import json
import os
from pathlib import Path
import struct

import numpy as np
from PIL import Image

from build_terrain import REGIONS, chunks, tile_ids
from textured_mesh import simplify_textured
from read_client import ClientArchive


def placement_records(tag, payload):
    wmo = tag == "MODF"
    for record in struct.iter_unpack("<II6f6f4H" if wmo else "<II6f2H", payload):
        flags = record[-4] if wmo else record[-1]
        if not flags & (8 if wmo else 64):
            raise ValueError("Legacy named model references need a name table")
        scale = record[-1] if wmo and flags & 4 else 1024 if wmo else record[-2]
        yield (*record[:2], "wmo" if wmo else "m2", *record[2:8], scale)


def index_objects(cache, dest, read):
    dest.mkdir(parents=True, exist_ok=True)
    totals = {"m2": Counter(), "wmo": Counter()}
    for _, _, world, _, directory in REGIONS:
        folder = cache / str(directory)
        root = (folder / "root.wdt").read_bytes()
        maid = dict(chunks(root))["MAID"]
        unique = {}
        for tile in tile_ids(root):
            obj_id = struct.unpack_from("<I", maid, tile * 32 + 4)[0]
            obj = folder / f"{tile}.obj"
            if not obj.is_file():
                obj.write_bytes(read(obj_id))
            for tag, payload in chunks(obj.read_bytes()):
                if tag not in ("MDDF", "MODF"):
                    continue
                for placement in placement_records(tag, payload):
                    file_id, spawn_id, kind = placement[:3]
                    if (kind, spawn_id) not in unique:
                        unique[kind, spawn_id] = placement
                        totals[kind][file_id] += 1
        (dest / f"{world}.json").write_text(json.dumps(list(unique.values()), separators=(",", ":")))
    for kind, counts in totals.items():
        (dest / f"{kind}-ids.txt").write_text("\n".join(str(k) for k, _ in counts.most_common()))


def project_uvs(old, uv, new):
    """Project the reduced triangle onto its representative source material."""
    e = old[:, 1] - old[:, 0]
    f = old[:, 2] - old[:, 0]
    d = new - old[:, :1]
    ee, ff, ef = (e*e).sum(1), (f*f).sum(1), (e*f).sum(1)
    de, df = (d*e[:, None]).sum(2), (d*f[:, None]).sum(2)
    denom = (ee * ff - ef * ef)[:, None]
    a = np.divide(de*ff[:, None] - df*ef[:, None], denom, out=np.zeros_like(de), where=abs(denom)>1e-12)
    b = np.divide(df*ee[:, None] - de*ef[:, None], denom, out=np.zeros_like(df), where=abs(denom)>1e-12)
    coords = uv[:, :1] + a[:, :, None]*(uv[:, 1:2]-uv[:, :1]) + b[:, :, None]*(uv[:, 2:3]-uv[:, :1])
    # Preserve repeat while keeping coordinates precise for thin UV islands.
    coords -= np.floor(coords.mean(axis=1, keepdims=True))
    return np.clip(coords, -120, 120)


def m2_mesh(data, read):
    # MD21 is a forward FourCC container with an embedded MD20 header.
    outer = {tag[::-1]: value for tag, value in chunks(data)}
    h = outer["MD21"]
    if h[:4] != b"MD20":
        raise ValueError("Missing model header")
    count, offset = struct.unpack_from("<II", h, 60)
    if count == 0 or not len(outer.get("SFID", b"")):
        return
    coords = np.ndarray((count, 3), dtype="<f4", buffer=h, offset=offset, strides=(48, 4))
    uv = np.ndarray((count, 2), dtype="<f4", buffer=h, offset=offset+32, strides=(48, 4))
    skin_id = struct.unpack_from("<I", outer["SFID"])[0]
    s = read(skin_id)
    if s[:4] != b"SKIN":
        raise ValueError("Missing model skin header")
    def u16_array(header, position):
        n, start = struct.unpack_from("<II", header, position)
        return np.frombuffer(header, "<u2", n, start)
    verts, indices = u16_array(s, 4), u16_array(s, 12)
    if not len(indices):
        return
    tris = verts[indices].reshape(-1, 3)
    tex_ids = np.frombuffer(outer.get("TXID", b""), "<u4")
    lookup = u16_array(h, 128)
    subset_count, subset_offset, batch_count, batch_offset = struct.unpack_from("<4I", s, 28)
    surfaces = np.zeros(len(tris), dtype="<u4")
    mode_count, mode_offset = struct.unpack_from("<II", h, 112)
    render_flags = np.frombuffer(h, "<u2", mode_count * 2, mode_offset).reshape(-1, 2)
    modes = np.full(len(tris), 2, dtype=np.uint8)
    for batch in range(batch_count):
        pos = batch_offset + batch*24
        section = struct.unpack_from("<H", s, pos+4)[0]
        layer, _, combo = struct.unpack_from("<3H", s, pos+12)
        if section >= subset_count or layer or combo >= len(lookup) or lookup[combo] >= len(tex_ids):
            continue
        _, level, _, _, first, length = struct.unpack_from("<6H", s, subset_offset+section*48)
        first += level << 16
        selected = slice(first//3, (first+length)//3)
        surfaces[selected] = tex_ids[lookup[combo]]
        material_index = struct.unpack_from("<H", s, pos+10)[0]
        if material_index < len(render_flags):
            modes[selected] = min(int(render_flags[material_index, 1]), 2)
    return coords, tris, uv[tris], surfaces, modes


def wmo_mesh(data, read):
    root = dict(chunks(data))
    groups = struct.unpack_from("<I", root["MOHD"], 4)[0]
    files = np.frombuffer(root["GFID"], "<u4")[:groups]
    textures = np.frombuffer(root["MOMT"], "<u4").reshape(-1, 16)[:, 3]
    blends = np.frombuffer(root["MOMT"], "<u4").reshape(-1, 16)[:, 2]
    vertices, triangles, uv_faces, tex_ids, modes = [], [], [], [], []
    base = 0
    flags = np.frombuffer(root["MOGI"], "<u4").reshape(-1, 8)[:, 0]
    exterior = (flags & 8 != 0) | (flags & 0x2000 == 0)
    if exterior.any():
        files = files[exterior]
    for file_id in files:
        if not file_id:
            continue
        group = dict(chunks(read(int(file_id))))["MOGP"]
        # Use the first UV set. Subsequent MOTV chunks target other materials.
        sections = {}
        for tag, payload in chunks(group[68:]):
            sections.setdefault(tag, payload)
        if not sections.get("MOVT") or not sections.get("MOBA"):
            continue
        xyz = np.frombuffer(sections["MOVT"], "<f4").reshape(-1, 3)
        uv = np.frombuffer(sections["MOTV"], "<f4").reshape(-1, 2)
        idx = np.frombuffer(sections["MOVI"], "<u2")
        batch_faces = []
        for box, first, length, _, _, flags, material in struct.iter_unpack("<12sIHHHBB", sections["MOBA"]):
            if flags & 2:
                material = struct.unpack_from("<H", box, 10)[0]
            if material >= len(textures) or blends[material] > 2 or not length:
                continue
            tri = idx[first:first + length].reshape(-1, 3)
            batch_faces.append(tri)
            tex_ids.append(np.full(len(tri), textures[material], dtype="<u4"))
            modes.append(np.full(len(tri), blends[material], dtype=np.uint8))
        if batch_faces:
            tri = np.concatenate(batch_faces)
            triangles.append(tri.astype(np.int32)+base)
            uv_faces.append(uv[tri])
            vertices.append(xyz)
            base += len(xyz)
    if triangles:
        return tuple(np.concatenate(v) for v in (vertices, triangles, uv_faces, tex_ids, modes))


def reduce_mesh(raw, kind, tint, *, near=False, diagnostics=None):
    """Preserve source texture corners and material semantics at both detail levels."""
    if raw is None:
        return
    vertices, triangles, uv, sources, modes = raw
    if len(triangles) == 0:
        return
    extent = np.ptp(vertices, axis=0).max()
    if kind == "wmo":
        budget = int(np.clip(250 + extent * 2.0, 310, 1780))
        near_budget = min(2100, max(760, budget * 2))
    else:
        budget = int(np.clip(18 + extent * 0.6, 22, 125))
        near_budget = min(300, max(90, budget * 3))
    # Nearly identical copies give no meaningful new geometry at close zoom.
    if near and min(len(triangles), near_budget) < 1.25 * min(len(triangles), budget):
        return
    material_types, labels = np.unique(np.column_stack((sources, modes)), axis=0, return_inverse=True)
    stats = {} if diagnostics is None else diagnostics
    points, faces, coords, retained = simplify_textured(
        vertices, triangles, uv, labels.astype(np.uint32), near_budget if near else budget, diagnostics=stats
    )
    if not len(faces):
        return
    selected = material_types[retained]
    textures = selected[:, 0]
    palette, remap = np.unique(textures, return_inverse=True)
    rgb = np.asarray([tint(int(fid)) for fid in palette], np.uint8)[remap]
    # Repeating texture coordinates may use a large world-space origin.
    # A whole-UV translation preserves the exact mapping while retaining
    # sub-texel precision when the Lua package quantizes the three corners.
    coords = coords - np.floor(coords.mean(axis=1, keepdims=True))
    return dict(vertices=points, triangles=faces, colors=rgb, texture_ids=textures,
                blend_modes=selected[:,1].astype(np.uint8), uvs=coords)


def save_model(path, arrays):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(".partial.npz")
    np.savez(temp, **arrays)
    os.replace(temp, path)


def convert(args, read):
    @lru_cache(maxsize=3072)
    def tint(file_id):
        if file_id:
            try:
                with Image.open(BytesIO(read(file_id))) as image:
                    image.thumbnail((16,16))
                    rgba = np.asarray(image.convert("RGBA"))
                    mask = rgba[:,:,3] > 96
                    if mask.any():
                        return np.median(rgba[mask,:3],axis=0).round().astype(np.uint8)
            except (OSError, ValueError, NotImplementedError):
                pass
        return (146,136,115)
    for kind in ("wmo","m2"):
        dest = args.models / kind
        dest.mkdir(parents=True, exist_ok=True)
        ids = [int(v) for v in (args.index / f"{kind}-ids.txt").read_text().split()]
        for i, file_id in enumerate(ids):
            if i % args.workers != args.shard:
                continue
            path = dest/f"{file_id}.npz"
            near_path = args.near_models / kind / path.name if args.near_models else None
            if path.exists() and (near_path is None or near_path.exists()):
                continue
            try:
                parser = wmo_mesh if kind == "wmo" else m2_mesh
                raw = parser(read(file_id), read)
                result = reduce_mesh(raw, kind, tint)
                if result is None:
                    print(f"empty {kind} {file_id}", flush=True)
                    continue
                save_model(path, result)
                if near_path is not None:
                    detailed = reduce_mesh(raw, kind, tint, near=True)
                    if detailed is not None:
                        save_model(near_path, detailed)
            except (KeyError, OSError, ValueError, IndexError, struct.error) as error:
                print(f"unavailable {kind} {file_id}: {error}",flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("client",type=Path)
    p.add_argument("library",type=Path)
    p.add_argument("cache",type=Path)
    p.add_argument("index",type=Path)
    p.add_argument("models",type=Path)
    p.add_argument("--near-models",type=Path,help="Write higher detail meshes for close inspection")
    p.add_argument("--index-only",action="store_true")
    p.add_argument("--workers",type=int,default=1)
    p.add_argument("--shard",type=int,default=0)
    args = p.parse_args()
    store = ClientArchive(args.library, args.client)
    try:
        if args.index_only:
            index_objects(args.cache,args.index,store.read)
        else:
            convert(args,store.read)
    finally:
        store.close()
