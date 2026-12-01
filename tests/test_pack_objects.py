import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

import numpy as np

from tools.pack_objects import (
    MAX_SCRIPT, NEAR_MODEL_OFFSET, PLACEMENT, TILE_YARDS, collect, encode_placement, pack, read_prototype,
    scripts_for,
)


REGION = ("Fixture", "Fixture", 901, None, 23)
BASE = [14, 42, "wmo", TILE_YARDS + 1.25, -2.75, 2 * TILE_YARDS + 15.5, 270, -721, 359.25, 512]


class PackObjectsTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.placements = self.root / "placements"
        self.placements.mkdir()
        self.models = self.root / "models"
        self.addon = self.root / "addon"
        self.addon.mkdir()
        self.regions = (REGION,)
        for file_id, kind in ((14, "wmo"), (77, "m2")):
            destination = self.models / kind / f"{file_id}.npz"
            destination.parent.mkdir(parents=True)
            np.savez(destination, vertices=[[-4, 0, 0], [2, 0, 0.25], [0, 2, 9.375], [0, -2, 0]],
                     triangles=[[0, 1, 2], [0, 2, 3]], colors=[[11, 22, 33], [40, 50, 60]],
                     texture_ids=np.asarray([4200000000, 0], dtype=np.uint32),
                     uvs=[[[-0.125, 0.5], [1.125, 1.5], [3.0, -0.5]], [[0, 0], [0, 0], [0, 0]]])

    def write_rows(self, rows):
        (self.placements / "901.json").write_text(json.dumps(rows), encoding="utf-8")

    def test_placement_wire_format(self):
        file_id, unique_id, kind, tile, raw, scale = encode_placement(BASE)
        self.assertEqual((file_id, unique_id, kind, tile, scale), (14, 42, "wmo", 129, 512))
        self.assertEqual(len(raw), 18)
        self.assertEqual(PLACEMENT.unpack(raw), (14, 40, 496, -22, -9000, -100, -75, 512))

    def test_sorted_mixed_tile_and_coverage(self):
        unknown = [23, 200, "m2", *BASE[3:]]
        out_of_range = [15, 201, "m2", -1, *BASE[4:]]
        self.write_rows([[77, 3, "m2", *BASE[3:]], BASE, unknown, BASE, out_of_range])
        models, tiles, counts = collect(self.placements, self.models, self.regions)
        self.assertEqual(set(models), {14, 77})
        self.assertEqual([record[0] for record in PLACEMENT.iter_unpack(tiles["Fixture"][129])], [14, 77])
        self.assertEqual(counts["missingModelIDs"], {"wmo": [], "m2": [23]})
        self.assertEqual(counts["regions"]["Fixture"],
                         {"seen": 5, "duplicates": 1, "outOfRange": 1, "missingPrototype": 1, "packed": 2})
        self.assertGreaterEqual(counts["objectMaxRadiusYards"], (2**2 + 9.375**2)**0.5 / 2)

    def test_manifest_stable_and_keeps_prior_generation_on_partial_input(self):
        self.write_rows([BASE])
        first = pack(self.placements, self.models, self.addon, regions=self.regions)
        path = self.addon / "Objects.xml"
        before = path.read_bytes()
        names = [node.attrib["file"] for node in ET.parse(path).getroot()]
        self.assertEqual(names[0], "SceneData.lua")
        self.assertTrue(all((self.addon / name).stat().st_size <= MAX_SCRIPT for name in names[1:]))
        self.assertEqual(pack(self.placements, self.models, self.addon, regions=self.regions), first)
        (self.placements / "901.json").unlink()
        with self.assertRaisesRegex(ValueError, "incomplete placement input"):
            pack(self.placements, self.models, self.addon, regions=self.regions)
        self.assertEqual(path.read_bytes(), before)

    def test_invalid_vertex_and_conflicting_unique_id_are_rejected(self):
        path = self.root / "bad.npz"
        np.savez(path, vertices=[[np.nan, 0, 0], [0, 0, 0], [1, 0, 0]], triangles=[[0, 1, 2]], colors=[[4, 5, 6]])
        with self.assertRaisesRegex(ValueError, "finite"):
            read_prototype(path, "m2")
        self.write_rows([BASE, [77, 42, "m2", *BASE[3:]]])
        with self.assertRaisesRegex(ValueError, "conflicting placement ID"):
            collect(self.placements, self.models, self.regions)

    def test_material_palette_keeps_blend_modes_after_color_reduction(self):
        path = self.root / "stained-glass.npz"
        tint = np.stack([np.resize(np.arange(100, dtype=np.uint8), 300),
                         np.arange(300) // 100, np.full(300, 24)], axis=1)
        modes = np.arange(300, dtype=np.uint16) // 100
        inputs = dict(vertices=[[0, 0, 0], [1, 0, 0], [1, 1, 1]],
                      triangles=np.tile([0, 1, 2], (300, 1)), colors=tint,
                      texture_ids=np.full(300, 777, dtype=np.uint32),
                      uvs=np.zeros((300, 3, 2)))
        np.savez(path, **inputs, blend_modes=modes.astype(np.uint8))
        prototype = read_prototype(path, "wmo")
        self.assertLessEqual(prototype.material_count, 255)
        material_offset = prototype.vertex_count * 6 + prototype.face_count * 6 + prototype.material_count * 3
        slots = np.frombuffer(prototype.packed, dtype=np.uint8, count=300, offset=material_offset)
        palette_modes = np.frombuffer(prototype.packed[-prototype.material_count:], dtype=np.uint8)
        np.testing.assert_array_equal(palette_modes[slots - 1], modes)
        np.savez(path, **inputs, blend_modes=np.full(300, 3, dtype=np.uint8))
        with self.assertRaisesRegex(ValueError, "invalid blend mode"):
            read_prototype(path, "wmo")

    def test_near_models_use_separate_keys_without_changing_base_placements(self):
        near = self.root / "near"
        for kind, file_id, faces in (("wmo", 14, 5), ("m2", 77, 2), ("wmo", 95, 5)):
            output = near / kind / f"{file_id}.npz"
            output.parent.mkdir(parents=True, exist_ok=True)
            np.savez(output, vertices=[[0, 0, 0], [7, 0, 0], [0, 6, 20]],
                     triangles=np.tile([0, 1, 2], (faces, 1)), colors=np.tile([31, 42, 53], (faces, 1)),
                     texture_ids=np.ones(faces, dtype=np.uint32),
                     uvs=np.zeros((faces, 3, 2)), blend_modes=np.ones(faces, dtype=np.uint8))
        self.write_rows([[77, 3, "m2", *BASE[3:]], BASE, [95, 10, "wmo", *BASE[3:]]])
        before, initial_tiles, initial_counts = collect(self.placements, self.models, self.regions)
        after, tiles, counts = collect(self.placements, self.models, self.regions, near_model_dir=near)
        self.assertEqual(set(before), {14, 77})
        self.assertEqual(set(after), {14, 77, 14 + NEAR_MODEL_OFFSET})
        self.assertEqual(after[14 + NEAR_MODEL_OFFSET].face_count, 5)
        self.assertEqual(after[14], before[14])
        self.assertEqual(tiles, initial_tiles)
        self.assertEqual(counts["regions"], initial_counts["regions"])
        self.assertEqual(counts["modelCount"], initial_counts["modelCount"])
        self.assertEqual(counts["nearModels"], 1)
        self.assertEqual(counts["nearModelsByKind"], {"wmo": 1, "m2": 0})
        self.assertGreater(counts["objectMaxRadiusYards"], initial_counts["objectMaxRadiusYards"])
        pack(self.placements, self.models, self.addon, regions=self.regions, near_model_dir=near)
        lua = os.environ.get("WORLD_TERRAIN_LUA") or shutil.which("lua")
        if lua:
            repo = Path(__file__).resolve().parents[1]
            shutil.copy(repo / "WorldTerrain/SceneData.lua", self.addon)
            subprocess.run([lua, str(repo / "tests/test_scene_lod.lua"), str(self.addon),
                            str(repo / "WorldTerrain/SceneObjects.lua")], check=True)

    def test_vegetation_tags_reach_the_lua_metadata_only_when_every_prop_is_classified(self):
        self.write_rows([[77, 3, "m2", *BASE[3:]], BASE])

        def scripts():
            models, tiles, counts = collect(self.placements, self.models, self.regions)
            return "".join(text for _, text in scripts_for(models, tiles, counts["objectMaxRadiusYards"]))

        untagged = scripts()
        self.assertNotIn("vegetation", untagged)
        self.assertNotIn("objectVegetationTagged", untagged)
        with np.load(self.models / "m2/77.npz") as mesh:
            arrays = dict(mesh)
        np.savez(self.models / "m2/77.npz", **arrays, vegetation=np.asarray(True))
        tagged = scripts()
        self.assertIn("ns.objectVegetationTagged = true", tagged)
        self.assertRegex(tagged, r"models\[77\] = \{kind=\"m2\",[^\n]*,vegetation=true\}")
        self.assertNotRegex(tagged, r"models\[14\] = [^\n]*vegetation")
        np.savez(self.models / "m2/77.npz", **arrays, vegetation=np.asarray(False))
        rock = scripts()
        self.assertIn("ns.objectVegetationTagged = true", rock)
        self.assertNotRegex(rock, r"models\[77\] = [^\n]*vegetation")
        np.savez(self.models / "m2/77.npz", **arrays, vegetation=np.asarray([True, False]))
        with self.assertRaisesRegex(ValueError, "vegetation"):
            scripts()

    @unittest.skipUnless(os.environ.get("WORLD_TERRAIN_LUA") or shutil.which("lua"), "Lua 5.1 interpreter required")
    def test_native_decoder_loads_packed_generation(self):
        np.savez(self.models / "m2/77.npz", vertices=[[-4, 0, 0], [2, 0, 0.25], [0, 2, 9.375]],
                 triangles=[[0, 1, 2]] * 3, colors=[[11, 22, 33]] * 3,
                 texture_ids=np.asarray([4200000000] * 3, dtype=np.uint32),
                 uvs=np.zeros((3, 3, 2)), blend_modes=np.array([0, 1, 2], dtype=np.uint8))
        self.write_rows([[77, 3, "m2", *BASE[3:]], BASE])
        pack(self.placements, self.models, self.addon, regions=self.regions)
        repo = Path(__file__).resolve().parents[1]
        shutil.copy(repo / "WorldTerrain/SceneData.lua", self.addon)
        shutil.copy(repo / "WorldTerrain/SceneObjects.lua", self.addon)
        lua = os.environ.get("WORLD_TERRAIN_LUA") or shutil.which("lua")
        subprocess.run([lua, str(repo / "tests/test_scene_data.lua"), str(self.addon)], check=True)


if __name__ == "__main__":
    unittest.main()
