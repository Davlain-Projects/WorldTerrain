import struct
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import numpy as np
from scene_source import project_uvs, placement_records, m2_mesh


class SceneFormatTest(unittest.TestCase):
    def test_affine_uv_after_geometry_reduction(self):
        source = np.array([[[0, 0, 3], [2, 0, 3], [0, 4, 3]]], dtype=float)
        reduced = np.array([[[1, 1, 3], [2, 0, 3], [0, 3, 3]]], dtype=float)
        np.testing.assert_allclose(project_uvs(source, np.array([[[0,0],[1,0],[0,1]]]), reduced),
                                   [[[0.5,0.25],[1,0],[0,0.75]]])

    def test_m2_skin_reads_cutout_from_its_selected_render_material(self):
        raw = bytearray(196 + 3 * 48 + 8)
        raw[:4] = b"MD20"
        struct.pack_into("<II", raw, 60, 3, 196)
        struct.pack_into("<II", raw, 112, 1, 340)
        struct.pack_into("<HH", raw, 340, 0, 1)
        struct.pack_into("<II", raw, 128, 1, 344)
        skin = bytearray(144)
        skin[:4] = b"SKIN"
        for field, size, offset in [(4,3,48), (12,3,54), (28,1,60), (36,1,108)]:
            struct.pack_into("<II", skin, field, size, offset)
        struct.pack_into("<3H", skin, 48, 0, 1, 2)
        struct.pack_into("<3H", skin, 54, 0, 1, 2)
        struct.pack_into("<6H", skin, 60, 0, 0, 0, 3, 0, 3)
        def outer(tag, payload):
            return tag + struct.pack("<I",len(payload)) + payload
        model = outer(b"MD21",raw) + outer(b"SFID",struct.pack("<I",5)) + outer(b"TXID",struct.pack("<I",17))
        result = m2_mesh(model, lambda _: bytes(skin))
        np.testing.assert_array_equal(result[3], [17])
        np.testing.assert_array_equal(result[4], [1])

    def test_native_building_scale_flag(self):
        payload = struct.pack("<II6f6f4H", 498, 42, 100, 7, 122, 0, 90, 0, *([0]*6), 8,0,0,0)
        self.assertEqual(list(placement_records("MODF", payload))[0], (498,42,"wmo",100,7,122,0,90,0,1024))
