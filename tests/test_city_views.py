from io import BytesIO
import json
import math
from pathlib import Path
import struct
import tempfile
import unittest

import numpy as np
from PIL import Image

from tools.build_terrain import water_mask, water_surface
from tools.city_views import (CITIES, CLOSED_CEILINGS, FAR_GROUND, FAR_OBJECTS, NEAR_GROUND, edge_mask, encode_blp, grid_center,
                              ground_margin, hidden_directions, is_exterior_tower, is_tree, make_city, object_margin, pack, project,
                              to_local, tree_directions, view_files, visible_faces)
from tools.render_city_views import (ONE_SIDED, double_sided_walls, foundation_skirts, frontal_ground_clip,
                                     frontal_object_clip, surface_height_grid)

TILE_YARDS = 1600 / 3


class CityViewTest(unittest.TestCase):
    def test_render_projection_matches_the_addon_camera(self):
        city = CITIES["theramore"]
        center_x, center_y = grid_center(city)
        points = np.array([[16900.0, 40, 20700], [16600, -5, 20950], [16560, 90, 20880]])
        local = to_local(points, city)
        pitch, base = math.radians(city["pitch"]), 12.0
        for yaw in (0, math.pi / 8, 2.3, -1.1):
            # This is project() in Viewer.lua, with the camera at the image center.
            dx = points[:, 0] / TILE_YARDS - center_x
            dy = points[:, 2] / TILE_YARDS - center_y
            right = dx * math.cos(yaw) + dy * math.sin(yaw)
            forward = dx * math.sin(yaw) - dy * math.cos(yaw)
            up = forward * math.sin(pitch) + (points[:, 1] - base) / TILE_YARDS * math.cos(pitch)
            np.testing.assert_allclose(project(local, yaw, pitch, base),
                                       np.column_stack((right, up)) * TILE_YARDS, atol=1e-6)

    def test_mask_is_solid_inside_and_clear_at_every_border(self):
        for city in CITIES.values():
            mask = edge_mask(city, 256)
            self.assertEqual(mask[128, 128], 255)
            for border in (mask[0], mask[-1], mask[:, 0], mask[:, -1]):
                self.assertEqual(border.max(), 0)
            np.testing.assert_array_equal(mask, mask[::-1])
            np.testing.assert_array_equal(mask, mask[:, ::-1])
            inner = round(128 + 256 * 0.95 * city["inner"] / city["width"])
            self.assertEqual(mask[128, inner], 255)

    def test_blp_has_a_complete_readable_mip_chain(self):
        x = np.linspace(0, 255, 64).astype(np.uint8)
        pixels = np.stack((np.tile(x, (32, 1)), np.full((32, 64), 90, np.uint8), np.tile(x[::-1], (32, 1))), axis=2)
        data = encode_blp(Image.fromarray(pixels))
        self.assertEqual((data[:4], data[8], data[9], data[10], data[11]), (b"BLP2", 2, 0, 0, 1))
        self.assertEqual(struct.unpack_from("<2I", data, 12), (64, 32))
        offsets, sizes = struct.unpack_from("<16I", data, 20), struct.unpack_from("<16I", data, 84)
        expected = [((max(1, 64 >> i) + 3)//4) * ((max(1, 32 >> i) + 3)//4) * 8 for i in range(7)]
        self.assertEqual(list(sizes), expected + [0] * 9)
        self.assertEqual(offsets[0], 1172)
        self.assertEqual(offsets[6] + sizes[6], len(data))
        with Image.open(BytesIO(data)) as image:
            decoded = np.asarray(image.convert("RGB")).astype(int)
        self.assertLess(np.abs(decoded - pixels).mean(), 6)
        with self.assertRaises(ValueError):
            encode_blp(Image.new("RGB", (60, 32)))

    def test_pack_writes_every_direction_the_mask_and_the_catalog(self):
        with tempfile.TemporaryDirectory() as temp:
            scene, addon = Path(temp) / "scene", Path(temp) / "addon"
            scene.mkdir()
            addon.mkdir()
            city = dict(CITIES["theramore"], name="theramore", base=12.0, directions=2, tile=(32, 16))
            (scene / "city.json").write_text(json.dumps(city))
            for index in range(2):
                Image.new("RGB", (78, 45), (20, 60 + index, 90)).save(scene / f"view_{index:02d}.png")
            pack([scene], addon)
            self.assertEqual(sorted(path.name for path in (addon / "CityViews").iterdir()),
                             ["theramore_00.blp", "theramore_01.blp", "theramore_mask.tga"])
            view = (addon / "CityViews" / "theramore_01.blp").read_bytes()
            self.assertEqual(struct.unpack_from("<2I", view, 12), (32, 16))
            with Image.open(addon / "CityViews" / "theramore_mask.tga") as mask:
                self.assertEqual((mask.mode, mask.size), ("RGBA", (512, 512)))
            catalog = (addon / "CityViewData.lua").read_text()
            self.assertIn('name = "theramore", region = "Kalimdor"', catalog)
            self.assertIn("pitch = 35, columns = 1, rows = 1, directions = 2 }", catalog)

    def test_pack_shows_the_map_background_where_the_view_is_empty(self):
        with tempfile.TemporaryDirectory() as temp:
            scene, addon = Path(temp) / "scene", Path(temp) / "addon"
            scene.mkdir()
            addon.mkdir()
            city = dict(CITIES["theramore"], name="theramore", base=12.0, directions=1, tile=(32, 16))
            (scene / "city.json").write_text(json.dumps(city))
            Image.new("RGBA", (32, 16), (255, 255, 255, 0)).save(scene / "view_00.png")
            pack([scene], addon)
            with Image.open(addon / "CityViews" / "theramore_00.blp") as view:
                color = np.asarray(view.convert("RGB")).reshape(-1, 3).mean(axis=0)
        np.testing.assert_allclose(color, (0, 0, 0), atol=6)

    def test_ground_reaches_mountains_that_rise_in_front_of_the_city(self):
        # A peak 350 yards above the center hides ground this far away.
        self.assertGreaterEqual(ground_margin("orgrimmar"), 350 / math.tan(math.radians(CITIES["orgrimmar"]["pitch"])))
        # High cliffs (Darnassus) and tall surrounding ridges (Menethil) need extra ground reach.
        self.assertGreater(ground_margin("darnassus"), ground_margin("orgrimmar"))
        self.assertGreater(ground_margin("menethil"), ground_margin("orgrimmar"))
        self.assertTrue(set(NEAR_GROUND) <= set(CITIES))
        self.assertTrue(set(FAR_GROUND) <= set(CITIES))

    def test_tall_towers_outside_zephras_are_complete(self):
        # The tower's base is 654 yards from the center, beyond the usual limit.
        city = CITIES["zephras"]
        self.assertGreater(city["outer"] + object_margin("zephras"), 654)
        self.assertLess(object_margin("goldshire"), object_margin("zephras"))
        self.assertTrue(set(FAR_OBJECTS) <= set(CITIES))
        self.assertTrue(CLOSED_CEILINGS <= set(CITIES))

    def test_pack_splits_a_large_view_in_reading_order(self):
        with tempfile.TemporaryDirectory() as temp:
            scene, addon = Path(temp) / "scene", Path(temp) / "addon"
            scene.mkdir()
            addon.mkdir()
            city = dict(make_city(0, -8680, 790, 640), name="big", base=90.0, directions=1, tile=(16, 8))
            self.assertEqual((city["columns"], city["rows"]), (2, 2))
            (scene / "city.json").write_text(json.dumps(city))
            view = np.zeros((16, 32, 3), np.uint8)
            colors = [(248, 0, 0), (0, 252, 0), (0, 0, 248), (248, 252, 0)]
            for part, color in enumerate(colors):
                row, column = divmod(part, 2)
                view[8*row:8*row + 8, 16*column:16*column + 16] = color
            Image.fromarray(view).save(scene / "view_00.png")
            pack([scene], addon)
            for name, color in zip(view_files(city, 0), colors, strict=True):
                with Image.open(addon / "CityViews" / f"{name}.blp") as image:
                    middle = np.asarray(image.convert("RGB"))[4, 8].astype(int)
                self.assertLess(np.abs(middle - color).max(), 12, name)

    def test_every_place_fits_its_image_and_places_do_not_overlap(self):
        for name, city in CITIES.items():
            self.assertGreaterEqual(city["width"], 2 * city["outer"], name)
            self.assertGreaterEqual(city["height"], 2 * city["outer"] * math.sin(math.radians(city["pitch"])), name)
            self.assertGreater(city["tile"][0] * city["columns"] / city["width"], 1.9, name)
            for other, second in CITIES.items():
                if other > name and second["world"] == city["world"]:
                    distance = math.hypot(city["north"] - second["north"], city["west"] - second["west"])
                    self.assertGreater(distance, city["inner"] + second["inner"], (name, other))
        self.assertEqual((CITIES["theramore"]["width"], CITIES["theramore"]["height"]), (780, 450))

    def test_water_uses_real_levels_visible_cells_and_valid_heights(self):
        body = bytearray(256 * 12)

        def add(chunk, low, high, left, top, width, height, bitmap=None, heights=None):
            struct.pack_into("<3I", body, chunk * 12, len(body), 1, 0)
            instance = len(body)
            body.extend(bytes(24))
            bits = levels = 0
            if bitmap is not None:
                bits = len(body)
                body.extend(bitmap)
            if heights is not None:
                levels = len(body)
                body.extend(struct.pack(f"<{len(heights)}f", *heights))
            struct.pack_into("<2H2f4B2I", body, instance, 5, 42, low, high, left, top, width, height, bits, levels)

        add(0, 56, 56, 0, 0, 8, 8)
        add(17, -274, -270, 2, 3, 2, 1, b"\x02", [-274, -272, -270, 1e9, float("nan"), -271])
        water = water_surface(bytes(body), 0, 0)
        self.assertEqual(water.shape, (65, 4, 3))
        self.assertTrue((water[:64, :, 2] == 56).all())
        np.testing.assert_allclose(water[:64, :, :2].reshape(-1, 2).max(axis=0), [1 / 16, 1 / 16])
        # Only the second cell is visible. Its invalid corners stay within the stored range.
        expected = [(3, 3, -272), (3, 4, -274), (4, 4, -271), (4, 3, -270)]
        np.testing.assert_allclose(water[64], [((1 + x / 8) / 16, (1 + y / 8) / 16, z) for x, y, z in expected])
        self.assertEqual(water_surface(bytes(256 * 12), 0, 0).shape, (0, 4, 3))

        # One bit per cell, by rows, where the water is above the ground.
        mask = water_mask(bytes(body), np.zeros((65, 65)))
        self.assertEqual(mask, b"".join(b"\x0f" + bytes(7) if row < 4 else bytes(8) for row in range(64)))
        self.assertIsNone(water_mask(bytes(body), np.full((65, 65), 80.0)))
        below = water_mask(bytes(body), np.full((65, 65), -300.0))
        self.assertEqual(sum(bin(byte).count("1") for byte in below), 17)

    def test_tall_trees_hide_only_when_they_cover_a_building(self):
        city = dict(CITIES["theramore"], base=0.0)

        def box(east, north, half, tall):
            return np.array([(east + a * half, north + b * half, c * tall)
                             for a in (-1, 0, 1) for b in (-1, 0, 1) for c in (0, 0.5, 1)], dtype=float)

        house = [box(0, 0, 10, 12)]
        # Direction 0 looks north, so a tree to the south stands in front.
        south = hidden_directions(box(0, -40, 20, 60), house, city)
        self.assertTrue(south & 1)
        self.assertFalse(south & 1 << 8)
        north = hidden_directions(box(0, 40, 20, 60), house, city)
        self.assertFalse(north & 1)
        self.assertTrue(north & 1 << 8)
        # A tower overlaps the tree behind it on screen, but stays in front.
        tower = [box(0, 0, 10, 90)]
        behind = hidden_directions(box(0, 40, 20, 60), tower, city)
        self.assertFalse(behind & 1)
        self.assertTrue(behind & 1 << 8)
        # A low or distant tree never covers the house.
        self.assertEqual(hidden_directions(box(0, -40, 8, 10), house, city), 0)
        self.assertEqual(hidden_directions(box(0, -300, 20, 60), house, city), 0)
        # Buildings outside the visible circle do not count.
        self.assertEqual(hidden_directions(box(600, -40, 20, 60), [box(600, 0, 10, 12)], city), 0)

    def test_giant_trees_around_a_city_hide_in_every_direction(self):
        city = make_city(1, 0, 0, 200)

        def tree(tall, wide, bottom=1300):
            return np.array([[500, 500, bottom], [500 + wide, 520, bottom + tall]], float)

        self.assertEqual(tree_directions(1, tree(200, 200), [], city, 1300), 0xFFFF)
        # Tall, narrow pines and smaller trees stay. So do trees below the city.
        self.assertEqual(tree_directions(1, tree(200, 60), [], city, 1300), 0)
        self.assertEqual(tree_directions(1, tree(100, 200), [], city, 1300), 0)
        self.assertEqual(tree_directions(1, tree(200, 200, 1150), [], city, 1300), 0)
        # The flat crown of this model looks wrong from above at any size.
        self.assertEqual(tree_directions(202050, tree(80, 100), [], city, 1300), 0xFFFF)

    def test_still_images_skip_moving_smoke_and_placeholder_surfaces(self):
        textures = np.array([0, 128695, 123755, 325175, 383204, 7955478], dtype="<u4")
        self.assertEqual(visible_faces(textures).tolist(), [False, True, False, False, False, False])

    def test_only_tall_leafy_models_count_as_trees(self):
        leaves, solid = np.array([1, 1, 0], np.uint8), np.zeros(3, np.uint8)
        self.assertTrue(is_tree(190121, leaves, 60))
        self.assertFalse(is_tree(190121, leaves, 20))
        self.assertFalse(is_tree(190121, solid, 60))
        # A windmill also has cutout sails.
        self.assertFalse(is_tree(204144, leaves, 60))

    def test_exterior_towers_are_identified_outside_outer_only(self):
        city = dict(CITIES["zephras"], base=659.0)
        # Tall tower far outside outer (like Zephras's distant white towers at r ~ 654).
        far_tower = np.array([[100.0, -640.0, 650.0], [140.0, -600.0, 1080.0]])
        self.assertTrue(is_exterior_tower(far_tower, city, city["base"]))
        # Low cottage outside outer stays visible.
        low_cottage = np.array([[340.0, 0.0, 650.0], [370.0, 20.0, 700.0]])
        self.assertFalse(is_exterior_tower(low_cottage, city, city["base"]))
        # Tall tower inside the visible circle belongs to the city and stays visible.
        inner_tower = np.array([[0.0, 0.0, 650.0], [30.0, 30.0, 1080.0]])
        self.assertFalse(is_exterior_tower(inner_tower, city, city["base"]))

    def test_frontal_ground_clip_hides_only_tall_foreground_mountains_outside_outer(self):
        city = dict(make_city(1, 0, 0, 170), base=100.0)
        # Flat terrain tile covering [-1000, 1000] x [-1000, 1000] at z = 100, with a tall mountain to the south (y = -450).
        size = 2000.0
        n = 65
        heights = np.full((n, n), 100.0, dtype=np.float32)
        across, down = np.meshgrid(np.linspace(0, 1, n), np.linspace(0, 1, n))
        gx = -1000.0 + across * size
        gy = 1000.0 - down * size
        heights[(np.abs(gx) < 120) & (gy < -350) & (gy > -600)] = 600.0
        grids = [(-1000.0, 1000.0, size, heights)]

        # Direction 0 looks north (yaw=0), so y < 0 is in front of the city toward the camera.
        pts = np.array([
            [0.0, 0.0, 100.0],      # City center (inside outer) -> never clipped
            [0.0, -100.0, 500.0],   # High cliff inside outer -> never clipped
            [0.0, -450.0, 100.0],   # Flat foreground ground outside outer -> never clipped
            [0.0, -450.0, 600.0],   # Tall foreground mountain outside outer -> CLIPPED (> 0)
            [0.0, 450.0, 600.0],    # Tall background mountain behind city -> never clipped
        ])
        north = frontal_ground_clip(pts, grids, city, yaw=0.0)
        self.assertLessEqual(north[0], 0.0)
        self.assertLessEqual(north[1], 0.0)
        self.assertLessEqual(north[2], 0.0)
        self.assertGreater(north[3], 0.0)
        self.assertLessEqual(north[4], 0.0)

        # Looking south (yaw=pi), the south mountain is now BEHIND the city and stays visible.
        south = frontal_ground_clip(pts, grids, city, yaw=math.pi)
        self.assertLessEqual(south[3], 0.0)
        self.assertGreater(south[4], 0.0)

    def test_frontal_ground_clip_uses_water_level_at_coastal_lip(self):
        city = dict(make_city(0, 0, 0, 260), base=10.0)
        size = 2000.0
        n = 65
        seabed = np.full((n, n), -40.0, dtype=np.float32)
        # Water surface at z = 0 across the entire tile.
        water = np.array([[[u, v, 0.0] for u, v in ((0, 0), (1, 0), (1, 1), (0, 1))]], dtype=np.float32)
        # Populate every water cell along the grid.
        xs = np.linspace(0, 1, n)
        grid_u, grid_v = np.meshgrid(xs, xs)
        water_all = np.stack((grid_u, grid_v, np.zeros_like(grid_u)), axis=-1).reshape(-1, 1, 3)
        surface = surface_height_grid(seabed, water_all)
        self.assertEqual(float(surface.min()), 0.0)
        grids = [(-1000.0, 1000.0, size, surface)]
        # Water surface just outside outer (y = -340, z = 0) must NOT be clipped.
        vals = frontal_ground_clip(np.array([[0.0, -340.0, 0.0]]), grids, city, yaw=0.0)
        self.assertLessEqual(vals[0], 0.0)

    def test_frontal_object_clip_hides_trees_on_clipped_mountains_only(self):
        city = dict(make_city(1, 0, 0, 170), base=100.0)
        size = 2000.0
        n = 65
        heights = np.full((n, n), 100.0, dtype=np.float32)
        across, down = np.meshgrid(np.linspace(0, 1, n), np.linspace(0, 1, n))
        gx = -1000.0 + across * size
        gy = 1000.0 - down * size
        heights[(np.abs(gx) < 120) & (gy < -350) & (gy > -600)] = 600.0
        grids = [(-1000.0, 1000.0, size, heights)]

        # Tree on clipped mountain vs tree on flat foreground ground vs tree inside city.
        objs = np.array([
            [0.0, -450.0, 620.0],   # On clipped mountain -> CLIPPED (> 0)
            [250.0, -450.0, 130.0], # On flat foreground ground -> NOT clipped (<= 0)
            [0.0, -50.0, 130.0],    # Inside city -> NOT clipped (<= 0)
        ])
        vals = frontal_object_clip(objs, grids, city, yaw=0.0)
        self.assertGreater(vals[0], 0.0)
        self.assertLessEqual(vals[1], 0.0)
        self.assertLessEqual(vals[2], 0.0)

    def test_double_sided_walls_clears_walls_and_roofs_but_keeps_ceilings(self):
        # 0: vertical wall (nz = 0), 1: upward roof (nz = +1), 2: downward ceiling (nz = -1)
        verts = np.array([
            [0.0, 0.0, 0.0], [10.0, 0.0, 0.0], [0.0, 0.0, 10.0],
            [0.0, 0.0, 10.0], [10.0, 0.0, 10.0], [0.0, 10.0, 10.0],
            [0.0, 0.0, 8.0], [0.0, 10.0, 8.0], [10.0, 0.0, 8.0],
        ], dtype=np.float32)
        tris = np.array([[0, 1, 2], [3, 4, 5], [6, 7, 8]], dtype=np.int32)
        modes = np.array([ONE_SIDED | 1, ONE_SIDED, ONE_SIDED], dtype=np.uint8)
        updated, count = double_sided_walls(verts, tris, modes)
        self.assertEqual(count, 2)
        # Vertical wall keeps cutout bit (1) but drops ONE_SIDED.
        self.assertEqual(int(updated[0]), 1)
        # Upward roof drops ONE_SIDED.
        self.assertEqual(int(updated[1]), 0)
        # Downward ceiling keeps ONE_SIDED (avoids loose floating rocks in Orgrimmar).
        self.assertEqual(int(updated[2]), ONE_SIDED)

    def test_foundation_skirts_ground_wide_dry_bases_and_skip_water_bridges_and_eaves(self):
        city = dict(make_city(0, 0, 0, 200), base=59.0)
        n = 65
        grids = [(-500.0, 500.0, 1000.0, np.full((n, n), 59.0, dtype=np.float32))]

        def make_quad(x0, x1, y0, y1, z):
            pts = np.array([[x0, y0, z], [x1, y0, z], [x1, y1, z], [x0, y1, z]], dtype=np.float32)
            return pts, np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int32)

        def make_box(x0, x1, y0, y1, z0, z1):
            # Floor at z0 + 4 vertical walls up to z1 (open at bottom edge z0).
            pts = np.array([
                [x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0],
                [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1],
            ], dtype=np.float32)
            tris = np.array([
                [0, 1, 2], [0, 2, 3],
                [0, 1, 5], [0, 5, 4],
                [1, 2, 6], [1, 6, 5],
                [2, 3, 7], [2, 7, 6],
                [3, 0, 4], [3, 4, 7],
            ], dtype=np.int32)
            return pts, tris

        # 1. Wide dry elevated building (28x28 yd at z=120) + overhanging roof eave (z=138) -> extrudes from z=120 only.
        bv, bt = make_box(-14, 14, -14, 14, 120.0, 136.0)
        ev, et = make_quad(-16, 16, -16, 16, 138.0)
        verts = np.concatenate((bv, ev), axis=0)
        tris = np.concatenate((bt, et + len(bv)), axis=0)
        texs = np.array([999] * 2 + [777] * 8 + [555] * 2, dtype=np.uint32)  # 777 is dominant wall texture
        modes = np.zeros(len(tris), dtype=np.uint8)
        hidden = np.zeros(len(tris), dtype=np.uint16)

        sv, st, suv, stex = foundation_skirts(verts, tris, texs, modes, hidden, grids, np.zeros((0, 2)), city)
        self.assertGreater(len(st), 0)
        self.assertEqual(set(stex.tolist()), {777})
        # Top of skirts must be at base (z=120), NEVER at overhanging roof eave (z=138), bottom buried below z=59.
        self.assertLessEqual(float(sv[:, 2].max()), 121.0)
        self.assertLess(float(sv[:, 2].min()), 59.0)

        # 2. Same platform over water -> ZERO skirts generated (protects docks/harbors).
        water_xy = np.array([[x, y] for x in range(-20, 21, 4) for y in range(-20, 21, 4)], dtype=np.float64)
        _, st_w, _, _ = foundation_skirts(verts, tris, texs, modes, hidden, grids, water_xy, city)
        self.assertEqual(len(st_w), 0)

        # 3. Narrow suspension bridge (6 yd wide over dry canyon) -> ZERO skirts generated.
        br_v, br_t = make_quad(-3, 3, -40, 40, 110.0)
        _, st_br, _, _ = foundation_skirts(
            br_v, br_t, np.full(len(br_t), 777, np.uint32),
            np.zeros(len(br_t), np.uint8), np.zeros(len(br_t), np.uint16), grids, np.zeros((0, 2)), city
        )
        self.assertEqual(len(st_br), 0)

        # 4. Floating sky-island (gap > 150 yd, like Zephras) -> ZERO skirts generated.
        sky_v, sky_t = make_quad(-20, 20, -20, 20, 660.0)
        _, st_sky, _, _ = foundation_skirts(
            sky_v, sky_t, np.full(len(sky_t), 777, np.uint32),
            np.zeros(len(sky_t), np.uint8), np.zeros(len(sky_t), np.uint16), grids, np.zeros((0, 2)), city
        )
        self.assertEqual(len(st_sky), 0)


if __name__ == "__main__":
    unittest.main()
