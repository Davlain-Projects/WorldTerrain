import unittest
from unittest.mock import patch

import numpy as np

from tools.mesh_lod import material_palette, simplify_mesh


def gable_mesh():
    # Triangularly subdivide a small, original gable building. Each face has
    # separate vertices at material seams, as in an authored outdoor mesh.
    corners = np.array([
        [-2, -3, 0], [2, -3, 0], [2, -3, 6], [0, -3, 9], [-2, -3, 6],
        [-2, 3, 0], [2, 3, 0], [2, 3, 6], [0, 3, 9], [-2, 3, 6],
    ], dtype=float)
    wall, roof = (186, 143, 108), (62, 91, 73)
    sides = ((0, 1, 2), (0, 2, 4), (2, 3, 4), (5, 7, 6), (5, 9, 7), (7, 9, 8),
             (0, 4, 9), (0, 9, 5), (1, 6, 7), (1, 7, 2), (0, 5, 6), (0, 6, 1))
    tops = ((2, 7, 8), (2, 8, 3), (3, 8, 9), (3, 9, 4))
    vertices, triangles, colors = [], [], []
    for face, color in [(face, wall) for face in sides] + [(face, roof) for face in tops]:
        a, b, c = corners[list(face)]
        ab, bc, ca = (a + b) / 2, (b + c) / 2, (c + a) / 2
        for triangle in ((a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca)):
            base = len(vertices)
            vertices.extend(triangle)
            triangles.append((base, base + 1, base + 2))
            colors.append(color)
    return np.array(vertices), np.array(triangles), np.array(colors, dtype=np.uint8)


class MeshLodTest(unittest.TestCase):
    def test_gable_preserves_silhouette_and_materials(self):
        vertices, triangles, colors = gable_mesh()
        out_vertices, out_triangles, out_colors = simplify_mesh(vertices, triangles, colors, 16)
        self.assertEqual(len(out_triangles), 16)
        np.testing.assert_allclose(out_vertices.min(axis=0), vertices.min(axis=0), atol=0.001)
        np.testing.assert_allclose(out_vertices.max(axis=0), vertices.max(axis=0), atol=0.001)
        np.testing.assert_array_equal(np.unique(out_colors, axis=0), np.unique(colors, axis=0))
        self.assertEqual(out_vertices.dtype, np.float32)
        self.assertEqual(out_triangles.dtype, np.int32)
        self.assertEqual(out_colors.dtype, np.uint8)

    def test_budget_and_face_alignment_under_heavy_reduction(self):
        vertices, triangles, colors = gable_mesh()
        a = simplify_mesh(vertices, triangles, colors, 8)
        b = simplify_mesh(vertices, triangles, colors, 8)
        self.assertGreater(len(a[1]), 0)
        self.assertLessEqual(len(a[1]), 8)
        for left, right in zip(a, b):
            np.testing.assert_array_equal(left, right)
        self.assertEqual(len(a[1]), len(a[2]))
        self.assertGreaterEqual(a[1].min(), 0)
        self.assertLess(a[1].max(), len(a[0]))

    def test_welds_duplicates_and_drops_degenerate_faces(self):
        vertices = np.array([[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 0, 0], [80, 70, 60]])
        triangles = np.array([[0, 1, 2], [0, 2, 3], [1, 3, 2]])
        colors = np.array([[32, 64, 96], [1, 1, 1], [8, 8, 8]])
        out_vertices, out_triangles, out_colors = simplify_mesh(vertices, triangles, colors, 8)
        self.assertEqual(out_vertices.shape, (3, 3))
        self.assertEqual(out_triangles.shape, (1, 3))
        np.testing.assert_array_equal(out_colors, colors[:1])

    def test_rejects_bad_indices_before_native_call(self):
        vertices, triangles, colors = gable_mesh()
        triangles[0][0] = -1
        with self.assertRaises(ValueError):
            simplify_mesh(vertices, triangles, colors, 8)

    def test_falls_back_when_native_decimation_returns_nonfinite_results(self):
        vertices, triangles, colors = gable_mesh()
        bad_vertices = np.full((3, 3), np.nan)
        bad_faces = np.array([[0, 1, 2]])
        collapses = np.array([[0, 1]])
        with patch("fast_simplification.simplify", return_value=(bad_vertices, bad_faces, collapses)), \
                patch("fast_simplification.replay_simplification", return_value=(bad_vertices, bad_faces, None)):
            result = simplify_mesh(vertices, triangles, colors, 8)
        self.assertTrue(np.isfinite(result[0]).all())
        self.assertEqual(len(result[1]), 8)
        self.assertEqual(len(result[2]), 8)

    def test_replaces_finite_displaced_vertex_with_source_centroid(self):
        vertices = np.array([[0, 0, 0], [4, 0, 0], [0, 4, 0], [0, 0, 10], [2, 0, 10]], dtype=float)
        triangles = np.array([[0, 1, 2], [0, 3, 1], [0, 2, 3], [1, 3, 4], [2, 4, 3]])
        colors = np.tile([40, 50, 60], (len(triangles), 1))
        displaced = np.array([[0, 0, 0], [0.4, 0, 0], [0, 0.4, 0], [40000, -40000, 39999.9]])
        faces = np.array([[0, 1, 2], [0, 2, 3], [2, 1, 3]])
        collapses = np.array([[1, 3]])
        # The normalized source points were sorted when the seams were welded.
        mapping = np.array([0, 3, 2, 3, 1])
        with patch("fast_simplification.simplify", return_value=(displaced, faces, collapses)), \
                patch("fast_simplification.replay_simplification", return_value=(displaced, faces, mapping)):
            result, simplified, _ = simplify_mesh(vertices, triangles, colors, 3)
        self.assertEqual(len(simplified), 3)
        self.assertTrue(np.all(result >= vertices.min(axis=0)) and np.all(result <= vertices.max(axis=0)))
        np.testing.assert_allclose(result[-1], [1, 0, 10], atol=0.000001)

    def test_palette_uses_original_colors_and_consistent_indices(self):
        colors = np.array([[255, 30, 30], [25, 25, 20], [110, 30, 45], [25, 25, 20]])
        exact, indices = material_palette(colors, max_colors=4)
        np.testing.assert_array_equal(exact[indices], colors)
        reduced, indices = material_palette(colors, max_colors=2, weights=[2, 10, 1, 8])
        self.assertEqual(reduced.shape, (2, 3))
        self.assertEqual(indices.dtype, np.uint8)
        self.assertLess(indices.max(), 2)
        self.assertTrue(all(tuple(color) in set(map(tuple, colors)) for color in reduced))


if __name__ == "__main__":
    unittest.main()
