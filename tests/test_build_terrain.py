import struct
import unittest

from tools.build_terrain import chunks, sample_tile, lua_bytes, tile_ids, framing_bounds


def chunk(tag, data):
    return tag[::-1].encode() + struct.pack("<I", len(data)) + data


def synthetic_tile(tx, ty, fraction=0):
    parts = []
    for cy in range(16):
        for cx in range(16):
            header = bytearray(128)
            struct.pack_into("<II", header, 4, cx, cy)
            north = (32 - ty - cy / 16) * 1600 / 3
            west = (32 - tx - cx / 16) * 1600 / 3
            struct.pack_into("<fff", header, 104, north, west, -500 + fraction + cy * 32 + cx * 8)
            relative = [0.0] * 145
            for y in range(9):
                for x in range(9):
                    relative[y * 17 + x] = y * 4 + x
            parts.append(chunk("MCNK", header + chunk("MCVT", struct.pack("<145f", *relative))))
    return b"".join(reversed(parts))


class TerrainTest(unittest.TestCase):
    def test_true_units_and_world_axes(self):
        grid = sample_tile(synthetic_tile(22, 19), 22, 19)
        self.assertEqual(grid.shape, (65, 65))
        self.assertEqual([grid[0, 0], grid[0, -1], grid[-1, 0], grid[-1, -1]], [-500, -372, 12, 140])
        with self.assertRaises(ValueError):
            sample_tile(synthetic_tile(22, 19), 19, 22)

    def test_fractional_slopes_survive_encoding(self):
        grid = sample_tile(synthetic_tile(22, 19, 0.36), 22, 19, units_per_yard=8)
        self.assertEqual(grid[0, 0] / 8, -499.625)
        self.assertEqual(grid[-1, -1] / 8, 140.375)

    def test_invalid_input_fails(self):
        with self.assertRaises(ValueError):
            list(chunks(b"REVM" + struct.pack("<I", 100)))
        with self.assertRaises(ValueError):
            sample_tile(b"", 0, 0)

    def test_preserve_numeric_bytes_next_to_ascii_digit(self):
        self.assertEqual(lua_bytes(bytes([1, 50, 92, 34, 10])), r'"\0012\\\"\010"')

    def test_wdt_index_cannot_drop_a_listed_tile(self):
        with self.assertRaises(ValueError):
            tile_ids(chunk("MAIN", struct.pack("<II", 1, 0) + bytes(4095 * 8)) + chunk("MAID", bytes(4096 * 32)))

    def test_remote_ocean_outlier_does_not_shrink_initial_view(self):
        self.assertEqual(framing_bounds({0: (-515, 10), 2020: (11, 50), 2021: (-30, 18)}), (36, 31, 38, 32))
