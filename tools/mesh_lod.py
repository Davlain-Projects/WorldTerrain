"""Build small, deterministic meshes from caller-supplied geometry.

Requires NumPy and fast-simplification 0.2.0 for quadratic decimation. This
tool runs during prototype generation. The addon consumes the resulting arrays.
"""

from threading import Lock

import numpy as np

_decimator_lock = Lock()


def _face_colors(colors):
    array = np.asarray(colors)
    if array.ndim != 2 or array.shape[1] != 3 or array.dtype.kind not in "uif":
        raise ValueError("colors must be an Mx3 array of RGB values")
    if not np.isfinite(array).all() or np.any((array < 0) | (array > 255)):
        raise ValueError("RGB values must be between 0 and 255")
    return np.rint(array).astype(np.uint8)


def _checked_arrays(vertices, triangles, colors):
    vertices = np.asarray(vertices, dtype=np.float64)
    triangles = np.asarray(triangles)
    colors = _face_colors(colors)
    if vertices.ndim != 2 or vertices.shape[1] != 3 or not np.isfinite(vertices).all():
        raise ValueError("vertices must be a finite Nx3 array")
    if np.any(np.abs(vertices) > np.finfo(np.float32).max):
        raise ValueError("vertices exceed the float32 coordinate range")
    if triangles.ndim != 2 or triangles.shape[1] != 3 or triangles.dtype.kind not in "ui":
        raise ValueError("triangles must be an Mx3 integer array")
    if len(colors) != len(triangles):
        raise ValueError("each triangle needs one RGB color")
    if triangles.size and (triangles.min() < 0 or triangles.max() >= len(vertices)):
        raise ValueError("triangle vertex index is outside the array")
    return vertices, triangles.astype(np.int32), colors


def _compact(vertices, triangles, colors):
    used, remap = np.unique(triangles, return_inverse=True)
    return vertices[used], remap.reshape(triangles.shape).astype(np.int32), colors


def _area_vectors(vertices, triangles):
    points = vertices[triangles]
    return np.cross(points[:, 1] - points[:, 0], points[:, 2] - points[:, 0])


def _valid_faces(vertices, triangles):
    area = _area_vectors(vertices, triangles)
    nondegenerate = np.flatnonzero(np.isfinite(area).all(axis=1) & np.any(area != 0, axis=1))
    _, deduplicated = np.unique(np.sort(triangles[nondegenerate], axis=1), axis=0, return_index=True)
    return nondegenerate[np.sort(deduplicated)]


def _representative_faces(vertices, triangles, count):
    """Bound disconnected geometry when there are no useful edge collapses."""
    areas = np.linalg.norm(_area_vectors(vertices, triangles), axis=1)
    centers = vertices[triangles].mean(axis=1)
    nearest = np.full(len(triangles), np.inf)
    used = np.zeros(len(triangles), dtype=bool)
    selected = []
    # Surface area starts the selection. Each next face fills the largest
    # spatial gap among faces with substantial area.
    score = areas.copy()
    for _ in range(count):
        index = np.argmax(score)
        selected.append(index)
        used[index] = True
        distance = np.square(centers - centers[index]).sum(axis=1)
        np.minimum(nearest, distance, out=nearest)
        score = (nearest + 1e-12) * np.sqrt(areas)
        score[used] = -1
    return np.sort(selected)


def _remap_colors(vertices, triangles, source_colors, reduced_vertices, reduced_triangles, mapping):
    areas = np.linalg.norm(_area_vectors(vertices, triangles), axis=1)
    mapped = mapping[triangles]
    best_original = {}
    for source_index, face in enumerate(np.sort(mapped, axis=1)):
        if face[0] < 0 or face[0] == face[1] or face[1] == face[2]:
            continue
        key = tuple(face)
        previous = best_original.get(key)
        if previous is None or areas[previous] < areas[source_index]:
            best_original[key] = source_index
    result = np.empty((len(reduced_triangles), 3), dtype=np.uint8)
    source_centers = None
    for index, face in enumerate(reduced_triangles):
        source_index = best_original.get(tuple(sorted(face)))
        if source_index is None:
            if source_centers is None:
                source_centers = vertices[triangles].mean(axis=1)
            center = reduced_vertices[face].mean(axis=0)
            source_index = np.square(source_centers - center).sum(axis=1).argmin()
        result[index] = source_colors[source_index]
    return result


def _repair_positions(source, reduced, mapping, direct=None):
    lower, upper = source.min(axis=0), source.max(axis=0)
    # Vertices are normalized by the largest source extent. This tolerance
    # permits roundoff in flat dimensions while rejecting unstable solves.
    tolerance = 1e-6

    def in_bounds(positions):
        return ((positions >= lower - tolerance) & (positions <= upper + tolerance)).all(axis=1)

    repaired = reduced.astype(np.float64, copy=True)
    if direct is not None:
        safe = in_bounds(direct)
        repaired[safe] = direct[safe]

    accepted = in_bounds(repaired)
    if not accepted.all():
        mapped = (mapping >= 0) & (mapping < len(repaired))
        mapped &= ~accepted[np.clip(mapping, 0, len(repaired) - 1)]
        destinations = mapping[mapped].astype(np.intp)
        counts = np.bincount(destinations, minlength=len(repaired))
        recoverable = counts > 0
        for axis in range(3):
            sums = np.bincount(destinations, weights=source[mapped, axis], minlength=len(repaired))
            repaired[recoverable, axis] = sums[recoverable] / counts[recoverable]
        accepted |= recoverable
    return np.clip(repaired, lower, upper), accepted


def simplify_mesh(vertices, triangles, colors, max_faces):
    """Return compact float32 vertices, int32 triangles and uint8 face colors.

    Weld coincident vertices before minimizing geometric deviation, which keeps
    paired sides of a material seam attached. Replay the same simplification
    to retain face colors from the input surface. The budget is a hard upper
    bound. If a solver proposes vertices outside the source bounds, recover
    them from their original vertices. Isolated faces can be culled when edge
    collapse cannot reach the budget.
    """
    if not isinstance(max_faces, (int, np.integer)) or isinstance(max_faces, bool) or max_faces < 1:
        raise ValueError("max_faces must be a positive integer")
    vertices, triangles, colors = _checked_arrays(vertices, triangles, colors)
    vertices, triangles, colors = _compact(vertices, triangles, colors)
    if not triangles.size:
        return vertices.astype(np.float32), triangles, colors

    origin = vertices.min(axis=0)
    scale = np.ptp(vertices, axis=0).max()
    if not np.isfinite(scale):
        raise ValueError("mesh extent is too large")
    scale = scale or 1.0
    vertices, remap = np.unique((vertices - origin) / scale, axis=0, return_inverse=True)
    triangles = remap[triangles].astype(np.int32)
    keep = _valid_faces(vertices, triangles)
    vertices, triangles, colors = _compact(vertices, triangles[keep], colors[keep])

    if len(triangles) > max_faces:
        from fast_simplification import replay_simplification, simplify

        reduced_triangles = np.empty((0, 3), dtype=np.int32)
        direct_candidate = None
        try:
            with _decimator_lock:
                direct_vertices, direct_triangles, collapses = simplify(
                    vertices, triangles, target_count=max_faces, return_collapses=True,
                )
                if collapses.size:
                    reduced_vertices, reduced_triangles, mapping = replay_simplification(
                        vertices.astype(np.float32), triangles, collapses,
                    )
                    if direct_vertices.shape == reduced_vertices.shape and np.array_equal(direct_triangles, reduced_triangles):
                        direct_candidate = direct_vertices
        except (IndexError, RuntimeError, ValueError):
            # Degenerate inputs can defeat collapse replay. The original mesh
            # is still available for deterministic spatial sampling below.
            reduced_triangles = np.empty((0, 3), dtype=np.int32)
        if (reduced_triangles.size and reduced_triangles.min() >= 0 and reduced_triangles.max() < len(reduced_vertices)
                and isinstance(mapping, np.ndarray) and mapping.shape == (len(vertices),) and mapping.dtype.kind in "ui"):
            reduced_vertices, accepted = _repair_positions(vertices, reduced_vertices, mapping, direct_candidate)
            valid = reduced_triangles[accepted[reduced_triangles].all(axis=1)]
            kept = valid[_valid_faces(reduced_vertices, valid)]
            if len(kept) >= min((len(reduced_triangles) + 1) // 2, max_faces):
                reduced_colors = _remap_colors(vertices, triangles, colors, reduced_vertices, kept, mapping)
                vertices, triangles, colors = reduced_vertices, kept, reduced_colors
        if len(triangles) > max_faces:
            keep = _representative_faces(vertices, triangles, max_faces)
            triangles, colors = triangles[keep], colors[keep]

    vertices, triangles, colors = _compact(vertices, triangles, colors)
    return (vertices * scale + origin).astype(np.float32), triangles, colors


def material_palette(colors, max_colors=16, weights=None):
    """Select a compact original-color palette and a uint8 index per face.

    Distance in RGB and optional per-face areas guide which representative
    colors survive. Colors that already fit the budget are retained exactly.
    """
    colors = _face_colors(colors)
    if not isinstance(max_colors, (int, np.integer)) or isinstance(max_colors, bool) or not 1 <= max_colors <= 256:
        raise ValueError("max_colors must be between 1 and 256")
    unique, remap, counts = np.unique(colors, axis=0, return_inverse=True, return_counts=True)
    if weights is not None:
        weights = np.asarray(weights, dtype=np.float64)
        if weights.shape != (len(colors),) or not np.isfinite(weights).all() or np.any(weights < 0):
            raise ValueError("weights must be finite, nonnegative and aligned with the faces")
    if len(unique) <= max_colors:
        return unique, remap.astype(np.uint8)

    if weights is None or not np.any(weights > 0):
        color_weights = counts
    else:
        color_weights = np.bincount(remap, weights=weights / weights.max())
    positions = unique.astype(np.float64)
    nearest = np.full(len(unique), np.inf)
    assignment = np.zeros(len(unique), dtype=np.uint8)
    score = color_weights
    palette = []
    for index in range(max_colors):
        color_index = score.argmax()
        palette.append(unique[color_index])
        squared_distance = np.square(positions - positions[color_index]).sum(axis=1)
        better = squared_distance < nearest
        assignment[better] = index
        np.minimum(nearest, squared_distance, out=nearest)
        score = nearest * (1 + np.sqrt(color_weights))
    return np.array(palette, dtype=np.uint8), assignment[remap]
