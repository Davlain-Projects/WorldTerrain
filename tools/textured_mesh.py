"""Reduce indexed meshes while retaining source texture coordinates.

Build the pinned, offline-only meshoptimizer library with
`bash tools/build_meshoptimizer.sh`. A different installation path can be
set in WORLD_TERRAIN_MESHOPT. Neither Python nor the native library is
needed by the addon.
"""

import ctypes as ct
import heapq
import os
import warnings
from functools import lru_cache
from pathlib import Path

import numpy as np
from numpy.ctypeslib import ndpointer


DEFAULT_LIBRARY = Path("/tmp/forever-map-build/meshopt/libmeshopt.so")
_PRUNE = 1 << 3
_PERMISSIVE = 1 << 5
_REGULARIZE_LIGHT = 1 << 6
_PRESERVE_FOLDS = 1 << 7
_ERROR_CLAMPED = 1 << 8
_LOCK = 1 << 0
_PROTECT = 1 << 1


@lru_cache(maxsize=4)
def _load_library(path):
    try:
        library = ct.CDLL(path)
    except OSError as error:
        raise RuntimeError("meshoptimizer 1.3 unavailable; run bash tools/build_meshoptimizer.sh") from error
    index_array = ndpointer(dtype=np.uint32, ndim=1, flags="C_CONTIGUOUS")
    float_array = ndpointer(dtype=np.float32, flags="C_CONTIGUOUS")
    index_count = ct.c_size_t
    library.meshopt_simplifyWithAttributes.argtypes = [
        index_array, index_array, index_count, float_array, index_count, index_count, float_array,
        index_count, float_array, index_count, ct.c_void_p, index_count, ct.c_float, ct.c_uint,
        ct.POINTER(ct.c_float),
    ]
    library.meshopt_simplifyWithAttributes.restype = index_count
    library.meshopt_simplifySloppy.argtypes = [
        index_array, index_array, index_count, float_array, index_count, index_count,
        ct.c_void_p, index_count, ct.c_float, ct.POINTER(ct.c_float),
    ]
    library.meshopt_simplifySloppy.restype = index_count
    return library


def _area(vertices, faces):
    a, b, c = vertices[faces].astype(np.float64).transpose(1, 0, 2)
    return np.linalg.norm(np.cross(b - a, c - a), axis=1)


def _validate(vertices, triangles, face_uvs, texture_ids):
    vertices = np.asarray(vertices)
    triangles = np.asarray(triangles)
    face_uvs = np.asarray(face_uvs)
    texture_ids = np.asarray(texture_ids)
    if vertices.ndim != 2 or vertices.shape[1] != 3 or vertices.dtype.kind not in "uif" \
            or not np.isfinite(vertices).all() or np.any(np.abs(vertices) > np.finfo(np.float32).max):
        raise ValueError("vertices must be a finite Nx3 array within the float32 range")
    if triangles.ndim != 2 or triangles.shape[1] != 3 or triangles.dtype.kind not in "ui":
        raise ValueError("triangles must be an Fx3 index array")
    if triangles.size and (triangles.min() < 0 or triangles.max() >= len(vertices)):
        raise ValueError("triangle vertex index is outside the input array")
    if face_uvs.shape != (len(triangles), 3, 2) or face_uvs.dtype.kind not in "uif" \
            or not np.isfinite(face_uvs).all() or np.any(np.abs(face_uvs) > np.finfo(np.float32).max):
        raise ValueError("face_uvs must be finite Fx3x2 corner coordinates within the float32 range")
    if texture_ids.shape != (len(triangles),) or texture_ids.dtype.kind not in "ui" \
            or np.any((texture_ids < 0) | (texture_ids > 0xffffffff)):
        raise ValueError("texture_ids must contain one unsigned 32-bit value per face")
    return (vertices.astype(np.float32), triangles.astype(np.intp),
            face_uvs.astype(np.float32), texture_ids.astype(np.uint32))


def _allocate(sizes, scores, budget):
    """Allocate fairly by area, keeping complete cards with two triangles."""
    limits = np.minimum(sizes, 2)
    targets = np.zeros_like(sizes)
    for index in np.argsort(-scores, kind="stable"):
        if limits[index] <= budget:
            targets[index] = limits[index]
            budget -= limits[index]
        if budget == 0:
            return targets
    choices = [(-scores[index] / (1 + count), index) for index, count in enumerate(targets)
               if count < sizes[index] and count > 0]
    if not choices and budget:
        # A strict one-face budget can cover only one side of a card.
        choices = [(-scores[index], index) for index in range(len(sizes)) if targets[index] < sizes[index]]
    heapq.heapify(choices)
    while budget and choices:
        _, index = heapq.heappop(choices)
        targets[index] += 1
        budget -= 1
        if targets[index] < sizes[index]:
            heapq.heappush(choices, (-scores[index] / (1 + targets[index]), index))
    return targets


def _fit_positions(positions):
    positions64 = positions.astype(np.float64)
    span = np.ptp(positions64, axis=0).max()
    return np.ascontiguousarray((positions64 - positions64.min(axis=0)) / (span or 1), dtype=np.float32)


def _fit_uvs(uvs, faces, textured):
    if not textured:
        return np.zeros_like(uvs), np.zeros(2, dtype=np.float32)
    uv64 = uvs.astype(np.float64)
    span = np.ptp(uv64, axis=0).max()
    normalized = np.ascontiguousarray((uv64 - uv64.min(axis=0)) / (span or 1), dtype=np.float32)
    a, b, c = normalized[faces].astype(np.float64).transpose(1, 0, 2)
    p, q = b - a, c - a
    area = np.abs(p[:, 0] * q[:, 1] - p[:, 1] * q[:, 0])
    density = max(1e-8, float(area.mean()))
    return normalized, np.full(2, min(100, 2 / np.sqrt(density)), dtype=np.float32)


def _native_simplify(library, positions, faces, uvs, weights, locks, budget, error, flags):
    input_indices = np.ascontiguousarray(faces, dtype=np.uint32).reshape(-1)
    result = np.empty_like(input_indices)
    length = library.meshopt_simplifyWithAttributes(
        result, input_indices, input_indices.size, positions, len(positions), 12, uvs, 8,
        weights, 2, locks.ctypes.data, 3 * int(budget), error, flags, None,
    )
    return result[:length].reshape(-1, 3)


def _native_sloppy(library, positions, faces, budget):
    compact, remap = np.unique(faces, return_inverse=True)
    input_indices = np.ascontiguousarray(remap, dtype=np.uint32).reshape(-1)
    local_positions = _fit_positions(positions[compact])
    result = np.empty_like(input_indices)
    length = library.meshopt_simplifySloppy(
        result, input_indices, input_indices.size, local_positions, len(local_positions), 12,
        None, 3 * int(budget), 1.0, None,
    )
    return compact[result[:length]].reshape(-1, 3)


def _adjacency(faces):
    neighbors = [[] for _ in faces]
    edges = {}
    for index, (a, b, c) in enumerate(faces.tolist()):
        for x, y in ((a, b), (b, c), (c, a)):
            edge = (x, y) if x < y else (y, x)
            other = edges.setdefault(edge, index)
            if other != index:
                neighbors[index].append(other)
                neighbors[other].append(index)
    return neighbors


def _charts(neighbors):
    seen = set()
    for index in range(len(neighbors)):
        if index in seen:
            continue
        chart, waiting = [], [index]
        seen.add(index)
        while waiting:
            face = waiting.pop()
            chart.append(face)
            for other in neighbors[face]:
                if other not in seen:
                    seen.add(other)
                    waiting.append(other)
        yield np.asarray(sorted(chart), dtype=np.intp)


def _connected_patch(chart, area, neighbors, limit):
    first = int(chart[np.argmax(area[chart])])
    pending = [(-area[first], first)]
    picked, queued = [], {first}
    while pending and len(picked) < limit:
        _, face = heapq.heappop(pending)
        picked.append(face)
        for other in neighbors[face]:
            if other not in queued:
                queued.add(other)
                heapq.heappush(pending, (-area[other], other))
    return sorted(picked)


def _chart_targets(positions, faces, charts, area, budget):
    sizes = np.array([len(chart) for chart in charts])
    scores = np.sqrt([area[chart].sum() for chart in charts])
    minimum = np.minimum(sizes, 2)
    if minimum.sum() <= budget:
        return _allocate(sizes, scores, budget)

    targets = np.zeros_like(sizes)
    centers = np.array([positions[faces[chart]].astype(np.float64).mean(axis=(0, 1)) for chart in charts])
    nearest = np.full(len(centers), np.inf)
    while budget > 0:
        eligible = (targets == 0) & (minimum <= budget)
        if not eligible.any():
            if not targets.any():
                targets[np.argmax(scores)] = budget
            break
        coverage = scores * (nearest if targets.any() else 1)
        index = np.argmax(np.where(eligible, coverage, -1))
        targets[index] = minimum[index]
        budget -= targets[index]
        np.minimum(nearest, np.square(centers - centers[index]).sum(axis=1), out=nearest)
    return targets


def _fit_charts(library, positions, faces, budget, stats, topology=None):
    area = _area(positions, faces)
    if topology is None:
        neighbors = _adjacency(faces)
        charts = list(_charts(neighbors))
    else:
        neighbors, charts = topology
    targets = _chart_targets(positions, faces, charts, area, budget)
    selected = []
    for chart, target in zip(charts, targets, strict=True):
        if target == 0:
            stats["dropped_charts"] += 1
        elif target >= len(chart):
            selected.append(faces[chart])
        else:
            reduced = _native_sloppy(library, positions, faces[chart], target)
            reduced = reduced[_area(positions, reduced) > 0]
            if 0 < len(reduced) <= target:
                selected.append(reduced)
                stats["sloppy_charts"] += 1
            else:
                selected.append(faces[_connected_patch(chart, area, neighbors, target)])
                stats["clipped_charts"] += 1
    return np.concatenate(selected)


def _reduce_domain(positions, faces, uvs, border, texture, budget, stats):
    if len(faces) <= budget:
        return faces
    library = _load_library(os.environ.get("WORLD_TERRAIN_MESHOPT", str(DEFAULT_LIBRARY)))
    if len(positions) >= len(faces) * 1.25:
        neighbors = _adjacency(faces)
        charts = list(_charts(neighbors))
        cards = sum(len(chart) for chart in charts if len(chart) <= 2)
        if len(charts) > 1 and cards >= len(faces) * 0.85:
            # Pruning by error alone can remove adjacent planes from one
            # whole side of a tree. Keep complete cards distributed in space.
            stats["card_domains"] += 1
            return _fit_charts(library, positions, faces, budget, stats, (neighbors, charts))
    normalized = _fit_positions(positions)
    attributes, weights = _fit_uvs(uvs, faces, bool(texture))
    _, position_indices, duplicates = np.unique(positions, axis=0, return_inverse=True, return_counts=True)
    protected = (duplicates[position_indices] > 1).astype(np.uint8) * _PROTECT
    strict_locks = protected | (border.astype(np.uint8) * _LOCK)
    standard = _REGULARIZE_LIGHT | _PRESERVE_FOLDS | _ERROR_CLAMPED
    best = faces
    for locks, error, flags in (
            (strict_locks, 0.075, standard),
            (strict_locks, 0.75, standard | _PERMISSIVE | _PRUNE),
            (protected, 1.0, standard | _PERMISSIVE | _PRUNE),
    ):
        candidate = _native_simplify(library, normalized, faces, attributes, weights, locks, budget, error, flags)
        candidate = candidate[_area(positions, candidate) > 0]
        if 0 < len(candidate) <= budget:
            if locks is protected and border.any():
                stats["relaxed_material_borders"] += 1
            return candidate
        if 0 < len(candidate) < len(best):
            best = candidate
    return _fit_charts(library, positions, best, budget, stats)


def simplify_textured(vertices, triangles, face_uvs, texture_ids, budget, *, diagnostics=None):
    """Return compact float32 vertices, int32 faces, retained corner UVs and FileDataIDs.

    Texture groups have independent budgets. UV seams become distinct
    vertices, and every selected corner retains a source position/UV pair
    within the material that owns the face.
    """
    if not isinstance(budget, (int, np.integer)) or isinstance(budget, bool) or budget < 1:
        raise ValueError("budget must be a positive triangle count")
    vertices, triangles, face_uvs, texture_ids = _validate(vertices, triangles, face_uvs, texture_ids)
    areas = _area(vertices, triangles)
    valid = areas > 0
    stats = dict(input_faces=len(triangles), degenerate_faces=int(np.sum(~valid)), card_domains=0,
                 dropped_materials=0, dropped_charts=0, sloppy_charts=0, clipped_charts=0,
                 relaxed_material_borders=0, output_faces=0)
    triangles, areas = triangles[valid], areas[valid]
    face_uvs, texture_ids = face_uvs[valid], texture_ids[valid]
    if len(triangles) <= budget:
        used, remap = np.unique(triangles, return_inverse=True)
        stats["output_faces"] = len(triangles)
        if diagnostics is not None:
            diagnostics.update(stats)
        return vertices[used], remap.reshape(-1, 3).astype(np.int32), face_uvs, texture_ids

    _, vertex_positions = np.unique(vertices, axis=0, return_inverse=True)
    corner_positions = vertex_positions[triangles]
    first, last = np.full(len(vertices), 0xffffffff, dtype=np.uint32), np.zeros(len(vertices), dtype=np.uint32)
    face_textures = texture_ids.repeat(3)
    np.minimum.at(first, corner_positions.ravel(), face_textures)
    np.maximum.at(last, corner_positions.ravel(), face_textures)
    borders = first != last
    materials, counts = np.unique(texture_ids, return_counts=True)
    sorted_faces = np.argsort(texture_ids, kind="stable")
    groups = np.split(sorted_faces, np.cumsum(counts)[:-1])
    scores = np.sqrt([areas[group].sum() for group in groups])
    targets = _allocate(counts, scores, budget)
    all_vertices, all_faces, all_uvs, all_ids = [], [], [], []
    for texture, group, target in zip(materials, groups, targets, strict=True):
        if not target:
            stats["dropped_materials"] += 1
            continue
        corners = np.column_stack((vertices[triangles[group]].reshape(-1, 3), face_uvs[group].reshape(-1, 2)))
        welded, origin, remap = np.unique(corners, axis=0, return_index=True, return_inverse=True)
        positions = np.ascontiguousarray(welded[:, :3])
        uvs = np.ascontiguousarray(welded[:, 3:])
        faces = remap.reshape(-1, 3).astype(np.uint32)
        shared = borders[corner_positions[group].reshape(-1)[origin]]
        selected = _reduce_domain(positions, faces, uvs, shared, texture, int(target), stats)
        all_vertices.append(positions[selected].reshape(-1, 3))
        all_uvs.append(uvs[selected])
        all_ids.append(np.full(len(selected), texture, dtype=np.uint32))
    points, remap = np.unique(np.concatenate(all_vertices), axis=0, return_inverse=True)
    all_faces = remap.reshape(-1, 3).astype(np.int32)
    stats["output_faces"] = len(all_faces)
    if diagnostics is not None:
        diagnostics.update(stats)
    elif any(stats[key] for key in ("dropped_materials", "dropped_charts", "sloppy_charts", "clipped_charts",
                                   "relaxed_material_borders")):
        warnings.warn("mesh fell back to a lower-detail reduction; pass diagnostics={} for counts",
                      RuntimeWarning, stacklevel=2)
    return points, all_faces, np.concatenate(all_uvs), np.concatenate(all_ids)
