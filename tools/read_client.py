"""Export the world terrain directories from a local Forever installation.

Linux build tool. Requires libcasc.so (CascLib) and the game's installation
root. Archives may be mounted read-only if CascLib uses O_RDONLY for reads.
"""
import argparse
import ctypes
import os
import struct
from pathlib import Path

from build_terrain import REGIONS, chunks, tile_ids


class ClientArchive:
    def __init__(self, library, root):
        self.lib = ctypes.CDLL(str(library))
        handle = ctypes.c_void_p
        u32 = ctypes.c_uint32
        ptr = ctypes.POINTER
        for name, arguments in (
            ("CascOpenStorage", [ctypes.c_char_p, u32, ptr(handle)]),
            ("CascOpenFile", [handle, handle, u32, u32, ptr(handle)]),
            ("CascGetFileSize64", [handle, ptr(ctypes.c_uint64)]),
            ("CascReadFile", [handle, handle, u32, ptr(u32)]),
            ("CascCloseFile", [handle]), ("CascCloseStorage", [handle]),
        ):
            fn = getattr(self.lib, name)
            fn.argtypes = arguments
            fn.restype = ctypes.c_bool
        self.storage = handle()
        if not self.lib.CascOpenStorage(os.fsencode(root), 0, ctypes.byref(self.storage)):
            raise OSError(f"CascOpenStorage failed ({self.lib.GetCascError()})")

    def read(self, file_id):
        file = ctypes.c_void_p()
        if not self.lib.CascOpenFile(self.storage, file_id, 0, 3, ctypes.byref(file)):
            raise OSError(f"Cannot open client file {file_id} ({self.lib.GetCascError()})")
        try:
            size = ctypes.c_uint64()
            if not self.lib.CascGetFileSize64(file, ctypes.byref(size)) or not 0 < size.value < 32 * 1024**2:
                raise ValueError(f"Invalid directory/terrain file length for {file_id}")
            buffer = ctypes.create_string_buffer(size.value)
            read = ctypes.c_uint32()
            if not self.lib.CascReadFile(file, buffer, size.value, ctypes.byref(read)) or read.value != size.value:
                raise OSError(f"Could not read full client file {file_id} ({self.lib.GetCascError()})")
            return buffer.raw
        finally:
            self.lib.CascCloseFile(file)

    def close(self):
        self.lib.CascCloseStorage(self.storage)


def verify_forever_build(root):
    build_info = (root / ".build.info").read_text().splitlines()
    headers = [v.split("!")[0] for v in build_info[0].split("|")]
    builds = [dict(zip(headers, row.split("|"))) for row in build_info[1:]]
    if not any(b.get("Active") == "1" and b.get("Product") == "wowf" and
               b.get("Version") == "1.60.1.71139" for b in builds):
        raise ValueError("This region catalog targets wowf build 1.60.1.71139")


def extract(root, library, output, with_materials=False):
    verify_forever_build(root)
    if output.exists() and any(output.iterdir()):
        raise ValueError("Use an empty cache directory")
    archive = ClientArchive(library, root)
    try:
        for _, title, _, _, wdt_id in REGIONS:
            folder = output / str(wdt_id)
            folder.mkdir(parents=True, exist_ok=True)
            directory = archive.read(wdt_id)
            ids = tile_ids(directory)
            entries = dict(chunks(directory))["MAID"] if with_materials else None
            (folder / "root.wdt").write_bytes(directory)
            for key, file_id in ids.items():
                (folder / f"{key}.adt").write_bytes(archive.read(file_id))
                if entries is not None:
                    material_id = struct.unpack_from("<I", entries, key * 32 + 12)[0]
                    (folder / f"{key}.tex").write_bytes(archive.read(material_id))
            print(f"{title}: {len(ids)} tiles", flush=True)
    finally:
        archive.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client", type=Path)
    parser.add_argument("libcasc", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--with-materials", action="store_true", help="Include the native terrain layer tables")
    args = parser.parse_args()
    extract(args.client, args.libcasc, args.output, args.with_materials)
