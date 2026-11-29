import hashlib
import io
import struct
import sys
import unittest
import zlib
from pathlib import Path

import numpy as np
from PIL import Image
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from pack_materials import decode_blte, grain_blp


class MaterialCacheTest(unittest.TestCase):
    def test_cdn_chunk_hashes_checked_before_decode(self):
        content = b"native material" * 20
        part = b"Z" + zlib.compress(content)
        blte = (b"BLTE" + struct.pack(">I", 36) + b"\x0f\0\0\1"
                + struct.pack(">II", len(part), len(content)) + hashlib.md5(part).digest() + part)
        self.assertEqual(decode_blte(blte), content)
        with self.assertRaises(ValueError):
            decode_blte(blte[:-1] + bytes([blte[-1] ^ 1]))

    def test_grain_uses_rgb_even_when_specular_is_zero(self):
        header = bytearray(1172)
        struct.pack_into("<4sI4BII", header, 0, b"BLP2", 1, 2, 8, 7, 0, 4, 4)
        struct.pack_into("<I", header, 20, len(header))
        struct.pack_into("<I", header, 84, 16)
        prefix = bytes(header) + bytes(8)
        material = prefix + struct.pack("<HHI", 0xffff, 0, 0x11111111)
        result = grain_blp(material)
        rgba = np.array(Image.open(io.BytesIO(result)).convert("RGBA"))
        self.assertEqual(rgba.shape, (4,4,4))
        self.assertGreater(rgba[:,:,3].max(), 50)
        self.assertTrue(np.all((rgba[:,:,:3] == 0) | (rgba[:,:,:3] >= 248)))
        self.assertEqual(rgba[:,:,:3].min(), 0)
        self.assertGreaterEqual(rgba[:,:,:3].max(), 248)
        self.assertEqual(struct.unpack_from("<I",result,84+4*2)[0], 16)
        # A flat source has no grain: neither a white patch nor a dark tint.
        blank = grain_blp(prefix + struct.pack("<HHI", 0xffff, 0, 0))
        self.assertEqual(np.array(Image.open(io.BytesIO(blank)))[:,:,3].max(),0)

if __name__ == "__main__":
    unittest.main()
