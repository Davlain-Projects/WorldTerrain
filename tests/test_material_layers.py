import os
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

import numpy as np

from tools.material_layers import decode_alpha, pack_tile, parse_texture_tile, read_details, write_detail_files


MATERIALS = (44, 31, 4200000001, 51, 19)


def chunk(tag, body):
    return tag.encode("ascii")[::-1] + struct.pack("<I", len(body)) + body


def rle(constant):
    return bytes([255, constant] * 32 + [128 + 32, constant])


def chunk_layers(*weights, compressed=False):
    flags = 0x300 if compressed else 0x100
    body = struct.pack("<IIIi", 0, 0, 0, -1)
    chunks_ = []
    total = 0
    for index, weight in enumerate(weights, 1):
        body += struct.pack("<IIIi", index, flags, total, -1)
        data = rle(weight) if compressed else weight.tobytes()
        total += len(data)
        chunks_.append(data)
    return chunk("MCLY", body) + chunk("MCAL", b"".join(chunks_))


def texture_fixture():
    version = chunk("MVER", struct.pack("<I", 18))
    root = [version]
    texture = [version, chunk("MDID", struct.pack("<5I", *MATERIALS))]
    texture.append(chunk("MTXP", b"".join(struct.pack("<4I", i << 4, 0, 0, 0) for i in range(5))))
    raw = np.zeros((64, 64), dtype=np.uint8)
    raw[:, 32:] = 102
    four = []
    for index in range(4):
        layer = np.zeros((64, 64), dtype=np.uint8)
        layer[:, 8 + 8 * index:16 + 8 * index] = 255
        four.append(layer)
    for key in reversed(range(256)):
        x, y = key % 16, key // 16
        root.append(chunk("MCNK", struct.pack("<III", 0x8000, x, y) + bytes(116)))
        if (x, y) == (3, 7):
            payload = chunk_layers(raw)
        elif (x, y) == (7, 3):
            payload = chunk("MCLY", struct.pack("<IIIi", 2, 0, 0, -1))
        elif (x, y) == (5, 6):
            payload = chunk_layers(*four)
        elif (x, y) == (8, 9):
            payload = chunk_layers(120, compressed=True)
        else:
            payload = b""
        texture.append(chunk("MCNK", payload))
    return b"".join(root), b"".join(texture)


class MaterialLayersTest(unittest.TestCase):
    def test_alpha_formats(self):
        np.testing.assert_array_equal(decode_alpha(bytes([0xE1, 0x73]), 2, packed=True, compressed=False),
                                      [[17, 238], [51, 119]])
        np.testing.assert_array_equal(decode_alpha(bytes([0x82, 8, 2, 235, 240]), 2, packed=False, compressed=True),
                                      [[8, 8], [235, 240]])
        np.testing.assert_array_equal(decode_alpha(bytes([11, 22, 33, 44]), 2, packed=False, compressed=False),
                                      [[11, 22], [33, 44]])
        with self.assertRaisesRegex(ValueError, "truncated"):
            decode_alpha(bytes([4, 1, 2]), 2, packed=False, compressed=True)
        with self.assertRaisesRegex(ValueError, "run"):
            decode_alpha(bytes([0x85, 1]), 2, packed=False, compressed=True)

    def test_chunk_order_and_native_scales(self):
        root, tex = texture_fixture()
        grid = parse_texture_tile(tex, root, wdt_flags=4)
        first = grid[7 * 16 + 3]
        single = grid[3 * 16 + 7]
        wide = grid[6 * 16 + 5]
        self.assertEqual(first[0], [(44, 0), (31, 1)])
        self.assertEqual(single[0], [(4200000001, 2)])
        self.assertEqual(wide[0], list(zip(MATERIALS, range(5))))
        self.assertIsNone(grid[2 * 16 + 12])
        materials = {}
        result = pack_tile(grid, materials)
        self.assertLess(len(result), 720, "per-tile offset table and sparse chunk records should be compact")
        self.assertEqual(len(materials), 5)

    def test_legacy_mtex_path_and_4bit_alpha(self):
        root, _ = texture_fixture()
        version = chunk("MVER", struct.pack("<I", 18))
        texture = version + chunk("MTEX", b"Tileset\\FICTIONAL_base.blp\0Tileset\\FICTIONAL_sand.blp\0")
        layers = struct.pack("<IIIiIIIi", 0, 0, 0, -1, 1, 0x100, 0, -1)
        material_chunk = chunk("MCLY", layers) + chunk("MCAL", bytes([0x66]) * 2048)
        texture += chunk("MCNK", material_chunk) + chunk("MCNK", b"") * 255
        grid = parse_texture_tile(texture, root, wdt_flags=0,
                                  listfile={"tileset/fictional_base.blp": 71, "tileset/fictional_sand.blp": 72})
        self.assertEqual(grid[255], ([(71, 0), (72, 0)], 0, bytes([196])))
        self.assertTrue(all(entry is None for entry in grid[:255]))

    @unittest.skipUnless(os.environ.get("WORLD_TERRAIN_LUA") or shutil.which("lua"), "Lua 5.1 interpreter required")
    def test_generated_manifest_and_lazy_sampler(self):
        lua = os.environ.get("WORLD_TERRAIN_LUA") or shutil.which("lua")
        repo = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as temp:
            addon = Path(temp)
            directory = addon / "123"
            directory.mkdir()
            main, maid = bytearray(4096 * 8), bytearray(4096 * 32)
            struct.pack_into("<I", main, 8, 1)
            struct.pack_into("<I", maid, 32, 88)
            (directory / "root.wdt").write_bytes(chunk("MPHD", struct.pack("<I", 4))
                                                 + chunk("MAIN", main) + chunk("MAID", maid))
            root, tex = texture_fixture()
            (directory / "1.adt").write_bytes(root)
            (directory / "1.tex").write_bytes(tex)
            materials, tiles, stats = read_details(addon, side=8, jobs=1, listfile={},
                                                  regions=[("Fixture", "Fixture", 2, 3, 123)])
            self.assertEqual(stats["Fixture"]["detailedTiles"], 1)
            self.assertEqual(write_detail_files(addon, materials, tiles, 8),
                             write_detail_files(addon, materials, tiles, 8))
            shutil.copy(repo / "WorldTerrain/DetailData.lua", addon)
            subprocess.run([lua, str(repo / "tests/test_detail_data.lua"), str(addon)], check=True)


if __name__ == "__main__":
    unittest.main()
