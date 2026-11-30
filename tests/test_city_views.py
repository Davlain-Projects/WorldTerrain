from io import BytesIO
import json
import math
from pathlib import Path
import struct
import tempfile
import unittest

import numpy as np
from PIL import Image

from tools.city_views import CITIES, TEXTURE_SIZE, edge_mask, encode_blp, grid_center, pack, project, to_local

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
            city = dict(CITIES["theramore"], name="theramore", base=12.0, directions=2)
            (scene / "city.json").write_text(json.dumps(city))
            for index in range(2):
                Image.new("RGB", (78, 45), (20, 60 + index, 90)).save(scene / f"view_{index:02d}.png")
            pack([scene], addon)
            self.assertEqual(sorted(path.name for path in (addon / "CityViews").iterdir()),
                             ["theramore_00.blp", "theramore_01.blp", "theramore_mask.tga"])
            view = (addon / "CityViews" / "theramore_01.blp").read_bytes()
            self.assertEqual(struct.unpack_from("<2I", view, 12), TEXTURE_SIZE)
            with Image.open(addon / "CityViews" / "theramore_mask.tga") as mask:
                self.assertEqual((mask.mode, mask.size), ("RGBA", (512, 512)))
            catalog = (addon / "CityViewData.lua").read_text()
            self.assertIn('name = "theramore", region = "Kalimdor"', catalog)
            self.assertIn("pitch = 35, directions = 2 }", catalog)


if __name__ == "__main__":
    unittest.main()
