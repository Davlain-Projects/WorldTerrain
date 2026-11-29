import struct
import tempfile
import unittest
from pathlib import Path

from PIL import Image

from tools import build_ui_assets


class UIAssetsTests(unittest.TestCase):
    def test_generated_tgas_are_valid_power_of_two_uncompressed_rgba(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            paths = build_ui_assets.build_all(out)
            self.assertEqual(len(paths), len(build_ui_assets.ASSET_NAMES))

            for path in paths:
                raw = path.read_bytes()
                # TGA header: id_len(B), cmap_type(B), image_type(B), cmap(5s), x(H), y(H), w(H), h(H), bpp(B), desc(B)
                id_len, cmap_type, image_type, _, _, _, width, height, bpp, _ = struct.unpack_from("<BBB5sHHHHBB", raw)
                self.assertEqual(id_len, 0)
                self.assertEqual(cmap_type, 0)
                self.assertEqual(image_type, 2, f"{path.name} must be uncompressed true-color TGA")
                self.assertEqual(bpp, 32, f"{path.name} must be 32-bit RGBA TGA")
                self.assertEqual(width, height)
                self.assertEqual(width & (width - 1), 0, f"{path.name} must have power-of-two dimensions")

                img = Image.open(path).convert("RGBA")
                self.assertEqual(img.size, (width, height))
                alpha = img.getchannel("A")
                lo, hi = alpha.getextrema()
                if path.name == "panel_parchment.tga":
                    self.assertGreaterEqual(lo, 200, f"{path.name} should be a full-bleed panel texture")
                else:
                    self.assertEqual(lo, 0, f"{path.name} should have transparent corners")
                self.assertGreater(hi, 200, f"{path.name} should have opaque artwork")

    def test_generation_is_deterministic_and_matches_checked_in_media(self):
        with tempfile.TemporaryDirectory() as tmp:
            out_a = Path(tmp) / "a"
            out_b = Path(tmp) / "b"
            build_ui_assets.build_all(out_a)
            build_ui_assets.build_all(out_b)
            for name in build_ui_assets.ASSET_NAMES:
                bytes_a = (out_a / name).read_bytes()
                bytes_b = (out_b / name).read_bytes()
                self.assertEqual(bytes_a, bytes_b, f"{name} generation is not deterministic")
                checked_in = build_ui_assets.ROOT / name
                self.assertTrue(checked_in.is_file(), f"Missing checked-in asset {checked_in}")
                self.assertEqual(checked_in.read_bytes(), bytes_a, f"Checked-in {name} out of sync with build_ui_assets.py")


if __name__ == "__main__":
    unittest.main()
