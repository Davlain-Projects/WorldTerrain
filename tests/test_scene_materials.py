import struct
import unittest
from tools.scene_materials import mip_chain, selected_materials


def original_bc3():
    header = bytearray(1172)
    struct.pack_into("<4sI4BII", header, 0, b"BLP2", 1, 2, 8, 7, 1, 8, 4)
    native = []
    for i, (w,h) in enumerate(((8,4),(4,2),(2,1),(1,1))):
        length = 16 * ((w+3)//4) * ((h+3)//4)
        block = bytes([30 + i]) * length
        struct.pack_into("<I", header, 20+4*i, len(header))
        struct.pack_into("<I", header, 84+4*i, length)
        header.extend(block)
        native.append(block)
    return bytes(header), native


class SceneryMaterialsTest(unittest.TestCase):
    def test_trim_uses_actual_source_mips_and_keeps_authored_alpha(self):
        source, mips = original_bc3()
        trimmed, full = mip_chain(source, 4)
        self.assertFalse(full)
        self.assertEqual(trimmed[8:12],source[8:12])
        self.assertEqual(struct.unpack_from("<II",trimmed,12),(4,2))
        self.assertEqual(trimmed[1172:],b"".join(mips[1:]))
        retained, full = mip_chain(source, 8)
        self.assertTrue(full)
        self.assertEqual(retained, source)

    def test_overlapping_selection_preserves_higher_source_budget(self):
        scores = {"wmo":{str(k):1000-k for k in range(1,252)}, "m2":{"130":10,"300":5}}
        selected = selected_materials(scores)
        self.assertEqual(selected[130],1024)
        self.assertEqual(selected[249],512)
        self.assertNotIn(251,selected)
        self.assertEqual(selected[300],1024)
