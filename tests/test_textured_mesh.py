import os
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np

from tools.textured_mesh import DEFAULT_LIBRARY, simplify_textured


def sheet(left, right, bottom, top, *, subdivisions=6, atlas_u=0.1, z=-1):
    vertices, triangles, uv = [], [], []
    side = subdivisions + 1
    for row in range(side):
        for col in range(side):
            u, v = col / subdivisions, row / subdivisions
            vertices.append((left + u * (right - left), bottom + v * (top - bottom), z + 0.3 * u))
            uv.append((atlas_u + 0.1 * u, 0.25 + 0.3 * v))
    for row in range(subdivisions):
        for col in range(subdivisions):
            first = row * side + col
            triangles.extend(((first, first + 1, first + side + 1), (first, first + side + 1, first + side)))
    triangles = np.asarray(triangles)
    return np.asarray(vertices), triangles, np.asarray(uv)[triangles]


def join(parts):
    positions, faces, uvs, ids = [], [], [], []
    offset = 0
    for points, triangles, coords, material in parts:
        positions.append(points)
        faces.append(triangles + offset)
        uvs.append(coords)
        ids.append(np.full(len(triangles), material, dtype=np.uint32))
        offset += len(points)
    return tuple(np.concatenate(rows) for rows in (positions, faces, uvs, ids))


def corners(vertices, triangles, uvs, ids):
    positions = vertices.astype(np.float32)[triangles].reshape(-1, 3)
    uv = uvs.astype(np.float32).reshape(-1, 2)
    return {(int(material), *xyz.tolist(), *coords.tolist())
            for material, xyz, coords in zip(ids.repeat(3), positions, uv, strict=True)}


HAS_NATIVE = Path(os.environ.get("WORLD_TERRAIN_MESHOPT", DEFAULT_LIBRARY)).is_file()


@unittest.skipUnless(HAS_NATIVE, "build the pinned library with bash tools/build_meshoptimizer.sh")
class TexturedReductionTest(unittest.TestCase):
    def test_atlas_seam_keeps_original_corner_uvs_and_flat_faces_cover_area(self):
        # Two spatially adjacent roof charts share the geometric edge at x=0,
        # while their UV islands are separated. A third face uses another ID.
        models = join([
            (*sheet(-6, 0, -4, 4, atlas_u=0.10, z=-0.3), 4200000000),
            (*sheet(0, 6, -4, 4, atlas_u=0.70, z=0), 4200000000),
            (*sheet(-6, 6, 4, 5, atlas_u=0.35, z=0), 83),
        ])
        stats = {}
        result = simplify_textured(*models, 18, diagnostics=stats)
        vertices, faces, uvs, ids = result
        self.assertLessEqual(len(faces), 18)
        self.assertEqual(set(ids.tolist()), {4200000000, 83})
        self.assertTrue(corners(*result) <= corners(*models))
        roof_u = uvs[ids == 4200000000, :, 0]
        self.assertTrue(np.all((roof_u < 0.3).all(axis=1) | (roof_u > 0.6).all(axis=1)))
        self.assertTrue(np.any(roof_u < 0.3) and np.any(roof_u > 0.6))
        low = vertices[faces].min(axis=(0, 1))
        high = vertices[faces].max(axis=(0, 1))
        np.testing.assert_allclose(low[:2], [-6, -4], atol=0.01)
        np.testing.assert_allclose(high[:2], [6, 5], atol=0.01)
        self.assertEqual(stats["clipped_charts"], 0)

    def test_flat_cards_preserve_complete_geometry_across_cluster(self):
        parts = []
        for index in range(20):
            v, f, u = sheet(8 * index, 8 * index + 1.5, 0, 8, subdivisions=1)
            v = v[:, [0, 2, 1]]
            v[:, 1] = 0
            parts.append((v, f, u, 27))
        models = join(parts)
        stats = {}
        result = simplify_textured(*models, 8, diagnostics=stats)
        vertices, faces, _, _ = result
        cards = np.floor(vertices[faces].mean(axis=1)[:, 0] / 8)
        card_ids, sizes = np.unique(cards, return_counts=True)
        self.assertEqual(len(faces), 8)
        self.assertEqual((card_ids[0], card_ids[-1]), (0, 19))
        np.testing.assert_array_equal(sizes, [2, 2, 2, 2])
        self.assertTrue(corners(*result) <= corners(*models))
        self.assertEqual(stats["card_domains"], 1)
        self.assertEqual(stats["dropped_charts"], 16)

    def test_strict_budget_drops_whole_materials_and_reports_sparse_fallback(self):
        models = join([
            (*sheet(0, 10, 0, 10), 92),
            (*sheet(0, 1, 0, 1, subdivisions=1, z=20), 98),
        ])
        stats = {}
        with patch("tools.textured_mesh._native_simplify", side_effect=lambda _l, _p, faces, *_: faces), \
                patch("tools.textured_mesh._native_sloppy", return_value=np.empty((0, 3), dtype=np.uint32)):
            result = simplify_textured(*models, 1, diagnostics=stats)
        self.assertEqual(len(result[1]), 1)
        self.assertEqual(result[3].tolist(), [92])
        self.assertTrue(corners(*result) <= corners(*models))
        self.assertEqual(stats["dropped_materials"], 1)
        self.assertEqual(stats["clipped_charts"], 1)


class TextureInputTest(unittest.TestCase):
    def test_degenerate_faces_removed_without_moving_other_corners(self):
        vertices = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 0]]
        triangles = np.array([[0, 1, 2], [0, 3, 2]])
        uvs = [((0, 0), (1, 0), (0, 1)), ((0, 0), (2, 0), (0, 1))]
        stats = {}
        result = simplify_textured(vertices, triangles, uvs, [17, 23], 8, diagnostics=stats)
        self.assertEqual(result[0].shape, (3, 3))
        self.assertEqual(result[3].tolist(), [17])
        np.testing.assert_array_equal(result[2], uvs[:1])
        self.assertEqual(stats["degenerate_faces"], 1)

    def test_rejects_nonfinite_uvs_and_out_of_range_indices(self):
        vertices, triangles, uvs = sheet(0, 10, 0, 10)
        ids = np.ones(len(triangles), dtype=np.uint32)
        invalid_uvs = uvs.copy()
        invalid_uvs[0, 0, 0] = np.nan
        with self.assertRaisesRegex(ValueError, "face_uvs"):
            simplify_textured(vertices, triangles, invalid_uvs, ids, 4)
        invalid_faces = triangles.copy()
        invalid_faces[0, 0] = -1
        with self.assertRaisesRegex(ValueError, "index"):
            simplify_textured(vertices, invalid_faces, uvs, ids, 4)


if __name__ == "__main__":
    unittest.main()
