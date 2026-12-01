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


# City blocks: share of the surface to keep and the budgets to try, in order.
BLOCK_SURFACE = 0.8
BLOCK_BUDGETS = (420, 520, 650, 780)
# Landmarks: minimum size in yards, sparse face count and finer face limit.
LANDMARK_EXTENT = 150.0
LANDMARK_SPARSE = 400
LANDMARK_FACES = 1200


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


def m2_model_name(data):
    """Return the model name stored in the MD20 header, or "" if it is missing."""
    try:
        outer = {tag[::-1]: value for tag, value in chunks(data)}
        header = bytes(outer.get("MD21", b""))
        if header[:4] != b"MD20" or len(header) < 16:
            return ""
        length, offset = struct.unpack_from("<II", header, 8)
        if length == 0 or offset + length > len(header):
            return ""
        return header[offset:offset + length].split(b"\0", 1)[0].decode("ascii", "replace")
    except (KeyError, ValueError, struct.error):
        return ""


# Doodad names that mark trees, bushes and other plants. The addon can draw
# them as cut stumps. Long stems are unambiguous anywhere in a name, which
# also covers lowercase names such as "stranglethorntree07". Short stems must
# be whole words of the CamelCase or separated name ("DuskwoodFern", not
# "InfernalRock"). Any excluded stem marks an object that only looks related.
VEGETATION_STEMS = ("tree", "bush", "shrub", "cactus", "mushroom", "toadstool", "kelp", "seaweed", "sapling",
                    "bramble", "foliage", "bamboo", "tumbleweed", "flower", "frond", "cattail", "willow", "birch",
                    "canopy", "lilypad", "thornbush")
VEGETATION_WORDS = frozenset(("fern", "ferns", "palm", "palms", "pine", "pines", "oak", "oaks", "vine", "vines",
                              "ivy", "grass", "reed", "reeds", "lily", "leaf", "leaves", "plant", "plants", "weed",
                              "weeds", "thorn", "thorns", "hedge", "hedges", "shroom", "shrooms"))
NOT_VEGETATION_STEMS = ("street", "stump", "log", "house", "hut", "fence", "lamp", "sign", "statue", "cart",
                        "crate", "barrel", "bridge", "boulder", "rock", "skull", "bone", "corpse", "banner", "torch",
                        "planter", "basket", "web", "ruin")


def _name_words(name):
    spaced = "".join(" " + c if c.isupper() and i and name[i - 1].islower() else c for i, c in enumerate(name))
    return {word for word in "".join(c if c.isalpha() else " " for c in spaced.lower()).split()}


def is_vegetation_name(name):
    lowered = (name or "").lower()
    if not lowered or any(stem in lowered for stem in NOT_VEGETATION_STEMS):
        return False
    return any(stem in lowered for stem in VEGETATION_STEMS) or not VEGETATION_WORDS.isdisjoint(_name_words(name))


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
    effects = np.zeros(len(tris), dtype=bool)
    for batch in range(batch_count):
        pos = batch_offset + batch*24
        section = struct.unpack_from("<H", s, pos+4)[0]
        layer, _, combo = struct.unpack_from("<3H", s, pos+12)
        if section >= subset_count or layer or combo >= len(lookup) or lookup[combo] >= len(tex_ids):
            continue
        _, level, _, _, first, length = struct.unpack_from("<6H", s, subset_offset+section*48)
        first += level << 16
        selected = slice(first//3, (first+length)//3)
        material_index = struct.unpack_from("<H", s, pos+10)[0]
        mode = int(render_flags[material_index, 1]) if material_index < len(render_flags) else 2
        if mode > 2:
            # Additive and modulated layers are light effects. Their dark
            # background would turn into a solid black surface.
            effects[selected] |= surfaces[selected] == 0
            continue
        surfaces[selected] = tex_ids[lookup[combo]]
        modes[selected] = mode
        effects[selected] = False
    tris, surfaces, modes = tris[~effects], surfaces[~effects], modes[~effects]
    return coords, tris, uv[tris], surfaces, modes


def _group_name(mogn, offset):
    if not mogn or offset >= len(mogn):
        return ""
    end = mogn.find(b"\0", offset)
    return (mogn[offset:end] if end >= 0 else mogn[offset:]).decode("utf-8", "replace")


def _select_wmo_files(root, groups, flags, occluder, read):
    gfid = np.frombuffer(root["GFID"], "<u4")
    nlods = len(gfid) // groups if groups else 1
    if nlods > 1 and "MOGI" in root:
        mogi_f = np.frombuffer(root["MOGI"], "<f4").reshape(-1, 8)
        valid = ~occluder
        if valid.any():
            bmin = mogi_f[valid, 1:4].min(axis=0)
            bmax = mogi_f[valid, 4:7].max(axis=0)
            extent = float((bmax - bmin).max())
            full_area = max(1.0, float((bmax[0] - bmin[0]) * (bmax[1] - bmin[1])))
            if extent >= 240.0:
                # Only use Blizzard's pre-authored exterior city LOD (LOD3/LOD2)
                # when its groups cover at least 75% of the full WMO XY footprint
                # (e.g. Stormwind 96%, Dalaran 91%, Undercity 84%). Partial LODs
                # like Orgrimmar (36%, gate-only) fall back to full LOD0 exterior.
                best_files, best_tris = None, 0
                for lod in range(nlods - 1, 0, -1):
                    cand = gfid[lod * groups:(lod + 1) * groups]
                    present = (cand > 0) & valid
                    if not present.any():
                        continue
                    lmin = mogi_f[present, 1:3].min(axis=0)
                    lmax = mogi_f[present, 4:6].max(axis=0)
                    coverage = float((lmax[0] - lmin[0]) * (lmax[1] - lmin[1])) / full_area
                    if coverage < 0.75:
                        continue
                    tris = 0
                    for gi in range(groups):
                        fid = int(cand[gi])
                        if not fid or occluder[gi]:
                            continue
                        try:
                            gp = dict(chunks(read(fid)))["MOGP"]
                            for tag, payload in chunks(gp[68:]):
                                if tag == "MOVI":
                                    tris += len(payload) // 6
                                    break
                        except (KeyError, OSError, ValueError):
                            pass
                    if tris >= 2000 and (best_files is None or (best_tris < 2000 and tris <= 40000)):
                        return cand, True
                    if tris > best_tris:
                        best_files, best_tris = cand, tris
                if best_files is not None and best_tris >= 800:
                    return best_files, True
    return gfid[:groups], False


def _refine_landmarks(root, groups, files, read):
    """Use a finer authored LOD for large groups that the chosen city LOD barely models.

    Stormwind Keep, for example, spans 300 yards with fewer than 300 triangles.
    """
    gfid = np.frombuffer(root["GFID"], "<u4")
    lods = [gfid[start:start + groups] for start in range(0, len(gfid), groups)]
    chosen = next((i for i, lod in enumerate(lods) if np.array_equal(lod, files)), 0)
    boxes = np.frombuffer(root["MOGI"], "<f4").reshape(-1, 8)
    extents = (boxes[:, 4:7] - boxes[:, 1:4]).max(axis=1)

    def triangles(file_id):
        try:
            group = dict(chunks(read(int(file_id))))["MOGP"]
            return next((len(body) // 6 for tag, body in chunks(group[68:]) if tag == "MOVI"), 0)
        except (KeyError, OSError, ValueError):
            return 0

    refined = files.copy()
    for group in np.flatnonzero((files > 0) & (extents[:groups] >= LANDMARK_EXTENT)):
        current = triangles(files[group])
        if not 0 < current < LANDMARK_SPARSE:
            continue
        for lod in lods[1:chosen]:
            if lod[group] and current < triangles(lod[group]) <= LANDMARK_FACES:
                refined[group] = lod[group]
                break
    return refined


# Extra blend mode bit of an image mesh: WoW hides the back of these faces.
ONE_SIDED = 4


def _outdoor_groups(flags, occluder, open_air=False):
    """Select exterior groups. Open-air districts are flagged as interiors,
    but they are lit like the outdoors (0x40), unlike the inside of a house.
    """
    outside = ((flags & 0x8) != 0) | ((flags & 0x2000) == 0)
    if open_air:
        outside |= (flags & 0x40) != 0
    return ~occluder & outside


def _finest_exterior(root, groups, files, outdoor):
    """Use the most detailed authored city LOD, keeping groups that it lacks.

    Open-air districts may exist only in LOD 0. Do not use all of LOD 0,
    because it also holds every interior of the city.
    """
    lods = np.frombuffer(root["GFID"], "<u4")
    full, detailed = lods[:groups], lods[groups:2 * groups]
    chosen = np.where(detailed > 0, detailed, files)
    return np.where((chosen == 0) & outdoor, full, chosen)


def wmo_mesh(data, read, *, landmarks=False, finest=False):
    root = dict(chunks(data))
    groups = struct.unpack_from("<I", root["MOHD"], 4)[0]
    momt = np.frombuffer(root["MOMT"], "<u4").reshape(-1, 16)
    shaders = momt[:, 1]
    blends = momt[:, 2]
    textures = momt[:, 3]
    mogi = np.frombuffer(root["MOGI"], "<u4").reshape(-1, 8)
    flags = mogi[:, 0]
    mogn = bytes(root.get("MOGN", b""))
    occluder = (flags & (0x04000000 | 0x08000000)) != 0
    if mogn:
        for gi in range(min(groups, len(occluder))):
            if not occluder[gi] and _group_name(mogn, int(mogi[gi, 7])).lower() == "antiportal":
                occluder[gi] = True
    files, is_baked_lod = _select_wmo_files(root, groups, flags, occluder, read)
    if finest and is_baked_lod:
        files = _finest_exterior(root, groups, files, _outdoor_groups(flags, occluder, open_air=True))
    elif landmarks and is_baked_lod:
        files = _refine_landmarks(root, groups, files, read)
    strict_exterior = _outdoor_groups(flags, occluder, open_air=finest)
    has_any_ext = strict_exterior.any()
    vertices, triangles, uv_faces, tex_ids, modes = [], [], [], [], []
    base = 0
    for gi in range(min(groups, len(files))):
        file_id = int(files[gi])
        if not file_id or occluder[gi]:
            continue
        if not is_baked_lod and has_any_ext and not strict_exterior[gi]:
            continue
        group = dict(chunks(read(file_id)))["MOGP"]
        tb, ib, eb = struct.unpack_from("<3H", group, 40)
        max_batches = tb + ib + eb
        # Use the first UV set. Subsequent MOTV chunks target other materials.
        sections = {}
        for tag, payload in chunks(group[68:]):
            sections.setdefault(tag, payload)
        if not sections.get("MOVT") or not sections.get("MOBA") or not sections.get("MOVI"):
            continue
        xyz = np.frombuffer(sections["MOVT"], "<f4").reshape(-1, 3)
        uv = np.frombuffer(sections["MOTV"], "<f4").reshape(-1, 2)
        idx = np.frombuffer(sections["MOVI"], "<u2")
        mopy = np.frombuffer(sections["MOPY"], "u1").reshape(-1, 2) if sections.get("MOPY") else None
        batch_faces = []
        batches = list(struct.iter_unpack("<12sIHHHBB", sections["MOBA"]))
        if max_batches > 0:
            batches = batches[:max_batches]
        for box, first, length, _, _, bflags, material in batches:
            if bflags & 2:
                material = struct.unpack_from("<H", box, 10)[0]
            if material >= len(textures) or blends[material] > 2 or not length or length % 3 != 0:
                continue
            if shaders[material] in (10, 14) or first + length > len(idx):
                continue
            tri = idx[first:first + length].reshape(-1, 3)
            if mopy is not None and first // 3 + len(tri) <= len(mopy):
                sub = mopy[first // 3:first // 3 + len(tri)]
                keep = (sub[:, 1] != 0xFF) & (~((sub[:, 0] & 0x08 != 0) & (sub[:, 0] & 0x20 == 0))) & ((sub[:, 0] & 0x10) == 0)
                tri = tri[keep]
            if not len(tri):
                continue
            batch_faces.append(tri)
            tex_ids.append(np.full(len(tri), textures[material], dtype="<u4"))
            one_sided = ONE_SIDED if finest and not momt[material, 0] & 4 else 0
            modes.append(np.full(len(tri), blends[material] | one_sided, dtype=np.uint8))
        if batch_faces:
            tri = np.concatenate(batch_faces)
            triangles.append(tri.astype(np.int32) + base)
            uv_faces.append(uv[tri])
            vertices.append(xyz)
            base += len(xyz)
    if triangles:
        return tuple(np.concatenate(v) for v in (vertices, triangles, uv_faces, tex_ids, modes))


def split_giant_wmo(raw, cell_size=155.0, minimum=1500):
    """Split a giant city WMO into keyed, recentered spatial blocks for frustum culling."""
    if raw is None:
        return []
    vertices, triangles, uv_faces, tex_ids, modes = raw
    if len(triangles) < minimum or float(np.ptp(vertices, axis=0).max()) < 250.0:
        return []
    centers = vertices[triangles].mean(axis=1)
    keys = np.column_stack((
        np.floor(centers[:, 0] / cell_size).astype(np.int32),
        np.floor(centers[:, 1] / cell_size).astype(np.int32),
    ))
    uniq, inv = np.unique(keys, axis=0, return_inverse=True)
    if len(uniq) <= 1:
        return []
    blocks = []
    for idx in range(len(uniq)):
        mask = inv == idx
        if int(mask.sum()) < 12:
            continue
        sub_tris = triangles[mask]
        used_v, remap = np.unique(sub_tris, return_inverse=True)
        sub_v = vertices[used_v].copy()
        origin = sub_v.mean(axis=0).astype(np.float32)
        sub_v -= origin
        sub_t = remap.reshape(-1, 3).astype(np.int32)
        blocks.append((tuple(int(v) for v in uniq[idx]), origin,
                       (sub_v, sub_t, uv_faces[mask], tex_ids[mask], modes[mask])))
    return blocks


def surface_area(vertices, triangles):
    corners = np.asarray(vertices, dtype=np.float64)[triangles]
    return float(np.linalg.norm(np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0]), axis=1).sum() / 2)


def reduce_city_block(raw, reduce):
    """Use the smallest budget that keeps most of the surface.

    Reduction drops whole disconnected parts, such as houses, when the budget
    is too small. If the goal is out of reach, do not pay for tiny gains.
    """
    count = len(raw[1])
    original = surface_area(raw[0], raw[1])
    first = int(np.clip(count * 0.35, 110, 320))
    results = []
    for budget in (first, *(value for value in BLOCK_BUDGETS if value > first)):
        mesh = reduce(raw, budget)
        if mesh is None:
            return None
        kept = surface_area(mesh["vertices"], mesh["triangles"]) / original if original else 1
        results.append((kept, mesh))
        if kept >= BLOCK_SURFACE or budget >= count:
            break
    target = min(BLOCK_SURFACE, 0.95 * max(kept for kept, _ in results))
    return next(mesh for kept, mesh in results if kept >= target)


def reduce_mesh(raw, kind, tint, *, near=False, diagnostics=None, budget_override=None):
    """Preserve source texture corners and material semantics at both detail levels."""
    if raw is None:
        return
    vertices, triangles, uv, sources, modes = raw
    if len(triangles) == 0:
        return
    extent = np.ptp(vertices, axis=0).max()
    if budget_override is not None:
        target_budget = int(budget_override)
    else:
        if kind == "wmo":
            budget = int(np.clip(250 + extent * 2.0, 310, 1780))
            near_budget = min(2800, max(760, int(budget * 2.2)))
        else:
            budget = int(np.clip(18 + extent * 0.6, 22, 125))
            near_budget = min(300, max(90, budget * 3))
        # Nearly identical copies give no meaningful new geometry at close zoom.
        if near and min(len(triangles), near_budget) < 1.2 * min(len(triangles), budget):
            return
        target_budget = near_budget if near else budget
    material_types, labels = np.unique(np.column_stack((sources, modes)), axis=0, return_inverse=True)
    stats = {} if diagnostics is None else diagnostics
    points, faces, coords, retained = simplify_textured(
        vertices, triangles, uv, labels.astype(np.uint32), target_budget, diagnostics=stats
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
                blend_modes=selected[:, 1].astype(np.uint8), uvs=coords)


def save_model(path, arrays):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(".partial.npz")
    np.savez(temp, **arrays)
    os.replace(temp, path)


def texture_reader(read, textures):
    """Prefer exported artwork, as the client may not keep the texture on disk."""
    def load(file_id):
        path = textures / f"{file_id}.blp" if textures else None
        return path.read_bytes() if path and path.is_file() else read(file_id)

    return load


def _make_tint_helper(read):
    @lru_cache(maxsize=4096)
    def tint(file_id):
        if file_id:
            try:
                with Image.open(BytesIO(read(file_id))) as image:
                    image.thumbnail((16, 16))
                    rgba = np.asarray(image.convert("RGBA"))
                    mask = rgba[:, :, 3] > 96
                    if mask.any():
                        return np.median(rgba[mask, :3], axis=0).round().astype(np.uint8)
            except (OSError, ValueError, NotImplementedError):
                pass
        return (146, 136, 115)

    return tint


def _rotate_local_offset(origin, rx_deg, ry_deg, rz_deg, scale):
    rx, ry, rz = np.deg2rad([rx_deg, ry_deg, rz_deg])
    cx, sx = float(np.cos(rx)), float(np.sin(rx))
    cy, sy = float(np.cos(ry)), float(np.sin(ry))
    cz, sz = float(np.cos(rz)), float(np.sin(rz))
    x, y, z = float(origin[0]), float(origin[1]), float(origin[2])
    first_y, first_z = cz * y - sz * z, sz * y + cz * z
    second_x, second_z = cx * x + sx * first_z, -sx * x + cx * first_z
    deast = (sy * second_x + cy * first_y) * scale
    dsouth = (cy * second_x - sy * first_y) * scale
    dheight = second_z * scale
    return deast, dheight, dsouth


def split_cities(args, read, cell_size=155.0):
    """Replace giant city WMOs with recentered spatial blocks in placements and models."""
    tint = _make_tint_helper(texture_reader(read, args.textures))
    wmo_dest = args.models / "wmo"
    near_dest = args.near_models / "wmo" if args.near_models else None
    wmo_dest.mkdir(parents=True, exist_ok=True)
    if near_dest:
        near_dest.mkdir(parents=True, exist_ok=True)

    # Discover which WMO file IDs qualify for spatial city-block splitting.
    ids = [int(v) for v in (args.index / "wmo-ids.txt").read_text().split()]
    block_map = {}  # parent_fid -> [(synthetic_fid, origin), ...]
    next_id = 3_000_000_000
    for file_id in sorted(ids):
        if file_id >= 3_000_000_000:
            continue
        try:
            data = read(file_id)
            raw = wmo_mesh(data, read)
            blocks = split_giant_wmo(raw, cell_size=cell_size)
            fine = wmo_mesh(data, read, landmarks=True) if blocks and near_dest is not None else None
        except (KeyError, OSError, ValueError, IndexError, struct.error):
            continue
        if not blocks:
            continue
        detailed = {key: (origin, block) for key, origin, block in
                    split_giant_wmo(fine, cell_size=cell_size, minimum=0)} if fine is not None else {}
        entries = []
        for key, origin, sub_raw in blocks:
            raw_n = len(sub_raw[1])
            base_m = reduce_city_block(
                sub_raw, lambda block, budget: reduce_mesh(block, "wmo", tint, budget_override=budget))
            if base_m is None:
                continue
            syn_id = next_id
            next_id += 1
            save_model(wmo_dest / f"{syn_id}.npz", base_m)
            if near_dest is not None:
                near_origin, near_raw = detailed.get(key, (origin, sub_raw))
                near_b = int(np.clip(raw_n * 0.72, 260, 780))
                if len(near_raw[1]) > raw_n:
                    # Keep the authored landmark whole, around the base block's origin.
                    near_b = 780
                    near_raw = (near_raw[0] + (near_origin - origin), *near_raw[1:])
                else:
                    near_raw = sub_raw
                base_n = len(base_m["triangles"])
                near_m = reduce_mesh(near_raw, "wmo", tint, budget_override=near_b) \
                    if min(len(near_raw[1]), near_b) >= base_n * 1.2 else None
                if near_m is not None and len(near_m["triangles"]) > base_n:
                    save_model(near_dest / f"{syn_id}.npz", near_m)
            entries.append((syn_id, origin))
        if entries:
            block_map[file_id] = entries
            print(f"split city wmo {file_id} -> {len(entries)} blocks", flush=True)

    if not block_map:
        return

    # Rewrite placement JSONs to expand giant city placements into spatial blocks.
    next_uid = 4_000_000_000
    for path in sorted(args.index.glob("*.json")):
        if not path.stem.isdigit():
            continue
        rows = json.loads(path.read_bytes())
        out = []
        changed = False
        for row in rows:
            fid, uid, kind = row[0], row[1], row[2]
            if kind == "wmo" and fid in block_map:
                changed = True
                east, height, south, rx, ry, rz, scale_i = row[3:]
                sc = scale_i / 1024.0
                for syn_id, origin in block_map[fid]:
                    de, dh, ds = _rotate_local_offset(origin, rx, ry, rz, sc)
                    out.append([syn_id, next_uid, "wmo", east + de, height + dh, south + ds, rx, ry, rz, scale_i])
                    next_uid += 1
            else:
                out.append(row)
        if changed:
            path.write_text(json.dumps(out, separators=(",", ":")))


def convert(args, read):
    tint = _make_tint_helper(texture_reader(read, args.textures))
    kinds = (args.kind,) if args.kind else ("wmo", "m2")
    for kind in kinds:
        dest = args.models / kind
        dest.mkdir(parents=True, exist_ok=True)
        ids = [int(v) for v in (args.index / f"{kind}-ids.txt").read_text().split()]
        for i, file_id in enumerate(ids):
            if i % args.workers != args.shard:
                continue
            path = dest / f"{file_id}.npz"
            near_path = args.near_models / kind / path.name if args.near_models else None
            if not args.force and path.exists() and (near_path is None or near_path.exists()):
                continue
            try:
                parser = wmo_mesh if kind == "wmo" else m2_mesh
                data = read(file_id)
                raw = parser(data, read)
                result = reduce_mesh(raw, kind, tint)
                if result is None:
                    print(f"empty {kind} {file_id}", flush=True)
                    continue
                # Props carry a vegetation tag for the optional stump view.
                vegetation = np.asarray(is_vegetation_name(m2_model_name(data))) if kind == "m2" else None
                if vegetation is not None:
                    result["vegetation"] = vegetation
                save_model(path, result)
                if near_path is not None:
                    detailed = reduce_mesh(raw, kind, tint, near=True)
                    if detailed is not None:
                        if vegetation is not None:
                            detailed["vegetation"] = vegetation
                        save_model(near_path, detailed)
            except (KeyError, OSError, ValueError, IndexError, struct.error) as error:
                print(f"unavailable {kind} {file_id}: {error}", flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("client", type=Path)
    p.add_argument("library", type=Path)
    p.add_argument("cache", type=Path)
    p.add_argument("index", type=Path)
    p.add_argument("models", type=Path)
    p.add_argument("--near-models", type=Path, help="Write higher detail meshes for close inspection")
    p.add_argument("--index-only", action="store_true")
    p.add_argument("--split-cities", action="store_true", help="Split giant city WMOs into spatial blocks")
    p.add_argument("--kind", choices=("wmo", "m2"), help="Convert only one asset kind")
    p.add_argument("--force", action="store_true", help="Reconvert existing model files")
    p.add_argument("--textures", type=Path, help="Exported textures used to color faces without artwork")
    p.add_argument("--workers", type=int, default=1)
    p.add_argument("--shard", type=int, default=0)
    args = p.parse_args()
    store = ClientArchive(args.library, args.client)
    try:
        if args.index_only:
            index_objects(args.cache, args.index, store.read)
        elif args.split_cities:
            split_cities(args, store.read)
        else:
            convert(args, store.read)
    finally:
        store.close()
