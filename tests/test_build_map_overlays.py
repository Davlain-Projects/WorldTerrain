import struct
import unittest

from tools.build_map_overlays import Overlay, Row, assemble, lua_source, measure_padding, padded, read_table


def wdc5(records, storage, *, pallet=b"", common=b"", ids=(), relations=(), copies=(), record_size=8):
    """Build a one-section WDC5 table for the parser."""
    fields = len(storage)
    header_size = 4 + 4 + 128 + 68 + 40 + fields * 4 + fields * 24 + len(pallet) + len(common)
    body = b"".join(records)
    id_data = struct.pack(f"<{len(ids)}I", *ids)
    copy_data = b"".join(struct.pack("<2I", *row) for row in copies)
    relation = b""
    if relations:
        relation = struct.pack("<3I", len(relations), 0, 0) + b"".join(struct.pack("<2I", *r) for r in relations)
    head = b"WDC5" + struct.pack("<I", 5) + bytes(128)
    head += struct.pack("<9I2H7I", len(records), fields, record_size, 0, 0, 0, 0, 0, 0, 4, 0,
                        fields, 0, 0, fields * 24, len(common), len(pallet), 1)
    head += struct.pack("<Q8I", 0, header_size, len(records), 0, 0, len(id_data), len(relation), 0, len(copies))
    head += bytes(fields * 4) + b"".join(struct.pack("<2H5I", *s) for s in storage) + pallet + common
    if len(head) != header_size:
        raise AssertionError("The test table header is malformed")
    return head + body + id_data + copy_data + relation


class MapOverlayTest(unittest.TestCase):
    def test_reads_every_numeric_compression_with_copies_and_parents(self):
        storage = [
            (0, 16, 0, 0, 0, 0, 0),      # Plain
            (16, 5, 0, 1, 0, 0, 0),      # Bitpacked
            (21, 4, 0, 5, 0, 0, 0),      # Signed
            (25, 0, 8, 2, 77, 0, 0),     # Common, with one override
            (25, 1, 8, 3, 0, 0, 0),      # Pallet
            (26, 1, 16, 4, 0, 0, 2),     # Pallet array
        ]

        def record(plain, packed, signed, pallet, array):
            value = plain | packed << 16 | (signed & 15) << 21 | pallet << 25 | array << 26
            return value.to_bytes(8, "little")

        data = wdc5([record(500, 17, -3, 1, 1), record(9, 2, 4, 0, 0)], storage,
                    pallet=struct.pack("<6I", 40, 41, 1, 2, 3, 4), common=struct.pack("<2I", 11, 88),
                    ids=(10, 11), copies=((12, 10),), relations=((1429, 0), (1436, 1)))
        rows = {row.id: row for row in read_table(data)}
        self.assertEqual(rows[10].fields, [500, 17, -3, 77, 41, (3, 4)])
        self.assertEqual(rows[11].fields, [9, 2, 4, 88, 40, (1, 2)])
        self.assertEqual(rows[12].fields, rows[10].fields)
        self.assertEqual([rows[i].parent for i in (10, 11, 12)], [1429, 1436, 1429])

    def test_rejects_other_formats(self):
        with self.assertRaises(ValueError):
            read_table(b"WDC3" + bytes(400))

    def test_joins_default_art_and_drops_incomplete_pieces(self):
        overlays = [Row(i, [i, art, w, h, 5, 6] + [0] * 7) for i, art, w, h in
                    ((1, 50, 300, 100), (2, 50, 300, 100), (3, 60, 64, 64))]
        tiles = [Row(91, [0, 1, 0, 702], 1), Row(90, [0, 0, 0, 701], 1),
                 Row(92, [0, 0, 0, 703], 2), Row(93, [0, 0, 0, 704], 3)]
        maps = assemble(overlays, tiles, [Row(1, [0, 50], 1429), Row(2, [7, 60], 1436)])
        self.assertEqual(maps, {1429: [Overlay(300, 100, 5, 6, [701, 702])]})
        self.assertIn("    [1429] = {\n        { 300, 100, 5, 6, 701, 702 },\n    },", lua_source(maps))

    def test_measures_source_padding(self):
        self.assertEqual([padded(n, 16) for n in (1, 17, 256)], [16, 32, 256])

        def reader(sizes):
            return lambda file_id: b"BLP2" + bytes(8) + struct.pack("<2I", *sizes[file_id])

        piece = Overlay(266, 64, 0, 0, [1, 2])
        measure_padding(piece, reader({1: (256, 64), 2: (32, 64)}))
        self.assertEqual(piece.padding, 32)
        self.assertIn("1, 2, padding = 32 }", lua_source({1433: [piece]}))
        with self.assertRaises(ValueError):
            measure_padding(piece, reader({1: (256, 64), 2: (128, 64)}))


if __name__ == "__main__":
    unittest.main()
