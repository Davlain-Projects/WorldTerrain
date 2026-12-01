import struct
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import numpy as np
from scene_source import (_finest_exterior, _refine_landmarks, is_vegetation_name, m2_mesh, m2_model_name,
                          placement_records, project_uvs, reduce_city_block, split_giant_wmo, wmo_mesh)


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

    def test_m2_light_effects_are_not_drawn_as_solid_surfaces(self):
        def outer(tag, payload):
            return tag + struct.pack("<I", len(payload)) + payload

        def model(batches):
            """Two triangles, one section each. Batches are (section, blend mode, texture index)."""
            raw = bytearray(1024)
            raw[:4] = b"MD20"
            struct.pack_into("<II", raw, 60, 6, 196)
            struct.pack_into("<II", raw, 112, len(batches), 600)
            for index, (_, mode, _) in enumerate(batches):
                struct.pack_into("<HH", raw, 600 + 4*index, 0, mode)
            struct.pack_into("<II", raw, 128, 2, 700)
            struct.pack_into("<HH", raw, 700, 0, 1)
            skin = bytearray(400)
            skin[:4] = b"SKIN"
            for field, size, offset in ((4, 6, 48), (12, 6, 60), (28, 2, 72), (36, len(batches), 200)):
                struct.pack_into("<II", skin, field, size, offset)
            struct.pack_into("<6H", skin, 48, *range(6))
            struct.pack_into("<6H", skin, 60, *range(6))
            for section in (0, 1):
                struct.pack_into("<6H", skin, 72 + 48*section, 0, 0, 0, 3, 3*section, 3)
            for index, (section, _, texture) in enumerate(batches):
                struct.pack_into("<H", skin, 200 + 24*index + 4, section)
                struct.pack_into("<H", skin, 200 + 24*index + 10, index)
                struct.pack_into("<3H", skin, 200 + 24*index + 12, 0, 1, texture)
            data = outer(b"MD21", raw) + outer(b"SFID", struct.pack("<I", 5)) + outer(b"TXID", struct.pack("<2I", 17, 18))
            return m2_mesh(data, lambda _: bytes(skin))

        lamp = model([(0, 0, 0), (1, 4, 1)])
        self.assertEqual((len(lamp[1]), lamp[3].tolist(), lamp[4].tolist()), (1, [17], [0]))
        self.assertEqual(lamp[2].shape, (1, 3, 2))
        # A glow over a solid part must not replace it, in either order.
        for batches in ([(0, 1, 0), (0, 4, 1), (1, 2, 0)], [(0, 4, 1), (0, 1, 0), (1, 2, 0)]):
            result = model(batches)
            self.assertEqual((result[3].tolist(), result[4].tolist()), ([17, 17], [1, 2]))
        self.assertEqual(len(model([(0, 4, 0), (1, 7, 1)])[1]), 0)

    def test_long_building_is_split_below_the_city_size(self):
        def building(faces, length):
            x = np.linspace(0, length, faces)
            vertices = np.stack([np.column_stack((x + dx, np.full(faces, y), np.zeros(faces)))
                                 for dx, y in ((0, 0), (0, 1), (1, 0))], axis=1).reshape(-1, 3).astype("f4")
            return (vertices, np.arange(3*faces).reshape(-1, 3), np.zeros((faces, 3, 2)),
                    np.zeros(faces, "<u4"), np.zeros(faces, "u1"))

        self.assertEqual(len(split_giant_wmo(building(2181, 446))), 3)
        self.assertEqual(split_giant_wmo(building(1400, 446)), [])
        self.assertEqual(split_giant_wmo(building(2181, 200)), [])

    def test_city_block_uses_the_smallest_budget_that_keeps_its_surface(self):
        def flat(count):
            vertices = np.array([[i, y, 0] for i in range(count) for y in (0, 1)] + [[count, 0, 0]], dtype=float)
            return vertices, np.array([[2*i, 2*i + 1, 2*i + 2] for i in range(count)])

        raw = (*flat(1556), None, None, None)

        def reducer(shares):
            tried = []

            def reduce(block, budget):
                tried.append(budget)
                vertices, triangles = flat(int(1556 * shares[budget]))
                return dict(vertices=vertices, triangles=triangles, budget=budget)

            return reduce, tried

        reduce, tried = reducer({320: 0.45, 420: 0.6, 520: 0.82, 650: 0.9, 780: 0.96})
        self.assertEqual(reduce_city_block(raw, reduce)["budget"], 520)
        self.assertEqual(tried, [320, 420, 520])
        reduce, tried = reducer({320: 0.5, 420: 0.69, 520: 0.7, 650: 0.7, 780: 0.71})
        self.assertEqual(reduce_city_block(raw, reduce)["budget"], 420)
        self.assertEqual(tried, [320, 420, 520, 650, 780])

    def test_split_blocks_are_keyed_and_keep_world_positions(self):
        vertices, triangles = [], []
        for cell in range(3):
            for i in range(20):
                start = len(vertices)
                vertices += [[cell*200 + i, 10, 5], [cell*200 + i, 12, 5], [cell*200 + i + 1, 10, 5]]
                triangles.append([start, start + 1, start + 2])
        raw = (np.array(vertices, "f4"), np.array(triangles), np.zeros((60, 3, 2)), np.arange(60), np.zeros(60, "u1"))
        self.assertEqual(split_giant_wmo(raw), [])
        blocks = split_giant_wmo(raw, minimum=0)
        self.assertEqual([key for key, _, _ in blocks], [(0, 0), (1, 0), (2, 0)])
        for index, (_, origin, block) in enumerate(blocks):
            np.testing.assert_allclose((block[0] + origin)[block[1]], raw[0][raw[1][index*20:(index + 1)*20]], atol=1e-3)

    def test_sparse_landmark_uses_a_finer_authored_lod(self):
        def chunk(tag, body):
            return tag[::-1].encode() + struct.pack("<I", len(body)) + body

        def group(faces):
            return chunk("MOGP", bytes(68) + chunk("MOVI", bytes(faces * 6)))

        # Rows: LOD 0 to 3. Columns: sparse landmark, small part, detailed district, landmark without a fit.
        counts = [[9000, 800, 9000, 9000], [1047, 700, 8000, 5000], [547, 600, 6000, 3000], [283, 40, 2000, 100]]
        files = {1 + 4*row + column: group(faces) for row, values in enumerate(counts)
                 for column, faces in enumerate(values)}
        boxes = np.zeros((4, 8), "<f4")
        boxes[:, 4] = [300, 60, 300, 300]
        root = {"GFID": np.arange(1, 17, dtype="<u4").tobytes(), "MOGI": boxes.tobytes()}
        refined = _refine_landmarks(root, 4, np.arange(13, 17, dtype="<u4"), files.__getitem__)
        self.assertEqual(refined.tolist(), [5, 14, 15, 16])

    def test_finest_exterior_uses_lod_1_and_adds_districts_from_the_full_model(self):
        # Rows: LOD 0 (with interiors) to LOD 3. The second group has no LOD 1.
        # The last two exist only in LOD 0: an open-air district and a house interior.
        lods = np.array([[1, 2, 3, 20, 21], [4, 0, 6, 0, 0], [7, 8, 9, 0, 0], [10, 11, 0, 0, 0]], "<u4")
        outdoor = np.array([True, False, True, True, False])
        result = _finest_exterior({"GFID": lods.tobytes()}, 5, lods[3], outdoor)
        self.assertEqual(result.tolist(), [4, 11, 6, 20, 0])

    def test_finest_building_adds_open_air_groups_and_marks_one_sided_faces(self):
        def chunk(tag, body):
            return tag[::-1].encode() + struct.pack("<I", len(body)) + body

        def group(x):
            header = bytearray(68)
            struct.pack_into("<3H", header, 40, 0, 0, 2)
            vertices = struct.pack("<9f", x, 0, 0, x + 1, 0, 0, x, 1, 0)
            batches = b"".join(struct.pack("<12sIHHHBB", bytes(12), 0, 3, 0, 2, 0, material) for material in (0, 1))
            return chunk("MOGP", bytes(header) + chunk("MOVI", struct.pack("<3H", 0, 1, 2)) + chunk("MOVT", vertices)
                         + chunk("MOTV", bytes(24)) + chunk("MOBA", batches))

        # An outdoor group, a district lit like the outdoors, and a house interior.
        flags = (0x8, 0x2040, 0x2000)
        mogi = b"".join(struct.pack("<I6fi", flag, *([0] * 6), -1) for flag in flags)
        # The second material is drawn on both sides.
        momt = b"".join(struct.pack("<16I", two_sided, 0, 0, texture, *([0] * 12))
                        for two_sided, texture in ((0, 71), (4, 72)))
        root = (chunk("MOHD", struct.pack("<2I", 2, 3) + bytes(56)) + chunk("MOMT", momt) + chunk("MOGI", mogi)
                + chunk("GFID", struct.pack("<3I", 100, 101, 102)))
        read = {100: group(0), 101: group(10), 102: group(20)}.__getitem__
        live = wmo_mesh(root, read)
        self.assertEqual(sorted(set(live[0][:, 0])), [0, 1])
        self.assertEqual(live[4].tolist(), [0, 0])
        image = wmo_mesh(root, read, finest=True)
        self.assertEqual(sorted(set(image[0][:, 0])), [0, 1, 10, 11])
        self.assertEqual((image[3].tolist(), image[4].tolist()), ([71, 72] * 2, [4, 0] * 2))

    def test_native_building_scale_flag(self):
        payload = struct.pack("<II6f6f4H", 498, 42, 100, 7, 122, 0, 90, 0, *([0]*6), 8,0,0,0)
        self.assertEqual(list(placement_records("MODF", payload))[0], (498,42,"wmo",100,7,122,0,90,0,1024))

    def test_m2_model_name_reads_the_embedded_header_name(self):
        raw = bytearray(64)
        raw[:4] = b"MD20"
        struct.pack_into("<II", raw, 8, 16, 40)
        raw[40:56] = b"ElwynnTreeMid01\0"
        model = b"MD21" + struct.pack("<I", len(raw)) + bytes(raw)
        self.assertEqual(m2_model_name(model), "ElwynnTreeMid01")
        self.assertEqual(m2_model_name(b"MD21" + struct.pack("<I", 4) + b"MD20"), "")
        self.assertEqual(m2_model_name(b"junk"), "")

    def test_vegetation_names_match_plants_but_not_lookalikes(self):
        plants = ("ElwynnTreeMid01", "AshenvaleBush03", "stranglethorntree07", "BarrensShrub02", "DuskwoodFern01",
                  "JunglePalm03", "JungleVines01", "TanarisCactus01", "FelwoodMushroom02", "Seaweed01",
                  "WesternPlaguelandsFlower05", "Razorfen_Thorns01", "OakTree02", "Grass_Clump01")
        others = ("StormwindStreetLamp01", "Street_Sign01", "StranglethornRuins01", "InfernalRock01",
                  "DarnassusTreeHouse01", "TreeStump01", "BushLog01", "Napalm01", "CloakRack01", "RavineCrate02",
                  "ElwynnFence03", "")
        for name in plants:
            self.assertTrue(is_vegetation_name(name), name)
        for name in others:
            self.assertFalse(is_vegetation_name(name), name)
