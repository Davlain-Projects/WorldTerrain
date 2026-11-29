from math import sqrt
import json
from pathlib import Path
import struct
import tempfile
import unittest

import numpy as np

from tools.scene_children import (
    Attachment, Parent, collect_exterior, merge_indices, placement_sets, pose, rotation_matrix,
)


def section(tag, payload):
    return struct.pack("<4sI", tag.encode()[::-1], len(payload)) + payload


def group(flags, indices):
    header = bytes(8) + struct.pack("<I", flags) + bytes(56)
    refs = struct.pack(f"<{len(indices)}H", *indices)
    return section("MOGP", header + section("MODR", refs))


class ExteriorMetadataTest(unittest.TestCase):
    def test_merge_ranks_models_and_rejects_spawn_collisions(self):
        def row(asset, spawn, kind="m2"):
            return [asset, spawn, kind, 100, 20, 300, 0, 0, 0, 1024]

        with tempfile.TemporaryDirectory() as working:
            direct, children, combined = (Path(working) / name for name in ("direct", "children", "combined"))
            direct.mkdir()
            children.mkdir()
            original = [row(50, 930), row(77, 931, "wmo"), row(51, 932)]
            attachments = [row(51, 933), row(49, 934)]
            (direct / "0.json").write_text(json.dumps(original))
            (children / "0.json").write_text(json.dumps(attachments))
            merge_indices(direct, children, combined)
            self.assertEqual(json.loads((combined / "0.json").read_text()), original + attachments)
            self.assertEqual((combined / "m2-ids.txt").read_text().split(), ["51", "49", "50"])
            self.assertEqual((combined / "wmo-ids.txt").read_text().split(), ["77"])
            (children / "0.json").write_text(json.dumps([row(49, 931)]))
            with self.assertRaisesRegex(ValueError, "Duplicate spawn ID 931"):
                merge_indices(direct, children, combined)
            self.assertEqual(json.loads((combined / "0.json").read_text()), original + attachments)

    def test_reads_only_active_exterior_group_references(self):
        header = bytes(4) + struct.pack("<I", 3) + bytes(56)
        sets = b"".join(struct.pack("<20sIII", b"example", offset, count, 0)
                        for offset, count in ((0, 2), (2, 1), (3, 1)))
        doodads = b"".join(struct.pack("<I3f4ffI", index, 0, 0, 0, 0, 0, 0, 1, 1, 0)
                          for index in range(4))
        data = (
            section("MOHD", header) + section("GFID", struct.pack("<4I", 10, 11, 12, 99))
            + section("MODI", struct.pack("<4I", 50, 51, 52, 53))
            + section("MODS", sets) + section("MODD", doodads)
        )
        files = {
            10: group(0x8, [0, 2, 3]), 11: group(0x2000, [1, 2]),
            12: group(0x08 | 0x2000, [1]), 99: group(0x8, [1]),
        }
        seen = []
        def read(file_id):
            seen.append(file_id)
            return files[file_id]

        attachments = collect_exterior(data, read, {})
        self.assertEqual(seen, [10, 11, 12])
        self.assertEqual([[item.file_id for item in members] for members in attachments],
                         [[50], [52], [53]])

    def test_default_and_multi_instance_sets(self):
        self.assertEqual(placement_sets(0, 2, (), ()), (0, 2))
        self.assertEqual(placement_sets(0, 0, (), ()), (0,))
        self.assertEqual(placement_sets(0x80, 1, ((0, 0), (1, 4)), (5, 2, 1, 2, 0)), (0, 2, 1))
        with self.assertRaises(ValueError):
            placement_sets(0x80, 9, ((1, 2),), (1, 2, 3))

    def test_assembly_applies_scale_and_parent_then_child_rotation(self):
        parent = Parent(77, 90, (100, 10, 200), (0, 90, 0), 2, (0,))
        attachment = Attachment(2, 91, (3, 4, 5), (0, 0, sqrt(0.5), sqrt(0.5)), 0.5)
        output = pose(parent, attachment, 300)
        self.assertEqual(output[:3], (91, 300, "m2"))
        np.testing.assert_allclose(output[3:6], [106, 20, 192], atol=1e-10)
        np.testing.assert_allclose(rotation_matrix(tuple(output[6:9])), np.diag([-1, -1, 1]), atol=1e-10)
        self.assertEqual(output[-1], 1024)

    def test_assembly_handles_noncommuting_rotations_and_singularity(self):
        parent = Parent(77, 90, (100, 10, 200), (0, 90, 0), 1, (0,))
        for quaternion, expected in (
            ((sqrt(0.5), 0, 0, sqrt(0.5)), ((0, 0, 1), (1, 0, 0), (0, 1, 0))),
            ((0, sqrt(0.5), 0, sqrt(0.5)), ((0, -1, 0), (0, 0, 1), (-1, 0, 0))),
        ):
            attachment = Attachment(2, 91, (0, 0, 0), quaternion, 1)
            output = pose(parent, attachment, 300)
            np.testing.assert_allclose(rotation_matrix(tuple(output[6:9])), expected, atol=1e-10)
