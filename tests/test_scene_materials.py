import struct
import tempfile
import unittest
from pathlib import Path

import numpy as np

from tools.scene_materials import (UnsupportedMaterial, blend_usage, complete_catalog, mip_chain, pack_cache,
                                   selected_materials, without_alpha)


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

    def test_single_level_sheet_is_kept_whole(self):
        source, mips = original_bc3()
        sheet = bytearray(source[:1172]) + mips[0]
        for level in range(1, 4):
            struct.pack_into("<I", sheet, 20+4*level, 0)
            struct.pack_into("<I", sheet, 84+4*level, 0)
        self.assertEqual(mip_chain(bytes(sheet), 4), (bytes(sheet), True))

    def test_incomplete_chain_is_still_rejected(self):
        source = bytearray(original_bc3()[0])
        struct.pack_into("<I", source, 84+4*3, 0)
        with self.assertRaises(ValueError):
            mip_chain(bytes(source), 8)

    def test_catalog_covers_every_mesh_texture_and_keeps_base_quality(self):
        with tempfile.TemporaryDirectory() as temp:
            near, far = Path(temp) / "near", Path(temp) / "far"
            for root, kind, ids in ((far, "wmo", [0, 10, 11]), (near, "wmo", [12]), (far, "m2", [11, 20, 21])):
                (root / kind).mkdir(parents=True, exist_ok=True)
                np.savez(root / kind / "1.npz", texture_ids=np.array(ids, "<u4"))
            self.assertEqual(complete_catalog({10: 1024, 20: 512}, [far, near]),
                             {10: 1024, 11: 512, 12: 512, 20: 512, 21: 256})

    def test_pack_can_leave_unsupported_textures_to_the_client(self):
        source, _ = original_bc3()
        palette = bytearray(source)
        palette[8] = 1
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "5.blp").write_bytes(source)
            (root / "6.blp").write_bytes(palette)
            with self.assertRaises(UnsupportedMaterial):
                pack_cache(root / "addon", root, {5: 8, 6: 8})
            pack_cache(root / "addon", root, {5: 8, 6: 8}, skip_unsupported=True)
            listing = (root / "addon" / "SceneryMaterialFiles.lua").read_text()
            self.assertIn("[5] = 1,", listing)
            self.assertNotIn("[6]", listing)
            self.assertEqual([p.name for p in (root / "addon" / "SceneryMaterials").glob("*.blp")], ["5.blp"])

    def test_removing_alpha_keeps_every_color(self):
        def shades(color0, color1, four):
            def rgb(value):
                return np.array([value >> 11, value >> 5 & 63, value & 31]) * [8, 4, 8]
            a, b = rgb(color0), rgb(color1)
            return [a, b, 2*a + b, a + 2*b] if four else [a, b, None, None]

        pairs = ((0x1234, 0xF00F), (0xF00F, 0x1234), (0x4321, 0x4321))
        blocks = b"".join(bytes([0, 0]) + bytes(6) + struct.pack("<HHI", a, b, 0xE4E4E4E4) for a, b in pairs)
        header = bytearray(original_bc3()[0][:1172])
        for level in range(16):
            struct.pack_into("<I", header, 20+4*level, 1172 if level == 0 else 0)
            struct.pack_into("<I", header, 84+4*level, len(blocks) if level == 0 else 0)
        result = without_alpha(bytes(header) + blocks)
        self.assertEqual((result[9], result[10]), (0, 0))
        self.assertEqual(struct.unpack_from("<I", result, 84)[0], len(blocks) // 2)
        for index, (a, b) in enumerate(pairs):
            c0, c1, bits = struct.unpack_from("<HHI", result, 1172 + 8*index)
            before, after = shades(a, b, True), shades(c0, c1, c0 > c1)
            for texel in range(16):
                old, new = 0xE4E4E4E4 >> 2*texel & 3, bits >> 2*texel & 3
                expected = before[old] if old < 2 else before[old] / 3
                actual = after[new] if new < 2 else after[new] / 3
                np.testing.assert_allclose(expected, actual)
        self.assertIsNone(without_alpha(result))

    def test_pack_removes_alpha_only_where_surfaces_are_opaque(self):
        source, _ = original_bc3()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "models" / "wmo").mkdir(parents=True)
            np.savez(root / "models" / "wmo" / "1.npz", texture_ids=np.array([5, 6, 6, 7], "<u4"),
                     blend_modes=np.array([0, 0, 1, 1], "u1"))
            for file_id in (5, 6, 7):
                (root / f"{file_id}.blp").write_bytes(source)
            usage = blend_usage([root / "models"])
            self.assertEqual(usage, {5: {0}, 6: {0, 1}, 7: {1}})
            pack_cache(root / "addon", root, {5: 4, 6: 4, 7: 4}, usage=usage)
            folder = root / "addon" / "SceneryMaterials"
            formats = {path.stem: path.read_bytes()[10] for path in folder.glob("*.blp")}
            self.assertEqual(formats, {"5": 0, "6": 7, "6o": 0, "7": 7})
            listing = (root / "addon" / "SceneryMaterialFiles.lua").read_text()
            self.assertIn("    [5] = 1,\n    [6] = 2,\n    [7] = 2,\n}", listing)
            self.assertIn('ns.sceneryOpaque = {\n    [6] = "o",\n}', listing)

    def test_overlapping_selection_preserves_higher_source_budget(self):
        scores = {"wmo":{str(k):1000-k for k in range(1,252)}, "m2":{"130":10,"300":5}}
        selected = selected_materials(scores)
        self.assertEqual(selected[130],1024)
        self.assertEqual(selected[249],512)
        self.assertNotIn(251,selected)
        self.assertEqual(selected[300],1024)
