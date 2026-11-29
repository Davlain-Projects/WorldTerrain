"""Resolve the 71139 material palette locally or from Blizzard archive ranges.

The client's own immutable file keys authenticate the decoded bytes before
writing any artwork. The archive range must be respected by the HTTP server.
"""
import argparse
import ctypes
from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path
import struct
from urllib.request import Request, urlopen

from pack_materials import decode_blte, required_ids
from read_client import ClientArchive, verify_forever_build


def file_keys(archive, file_id):
    lib = archive.lib
    info = lib.CascGetFileInfo
    info.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p,
                     ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)]
    info.restype = ctypes.c_bool
    handle = ctypes.c_void_p()
    if not lib.CascOpenFile(archive.storage, file_id, 0, 3, ctypes.byref(handle)):
        raise OSError(f"File is absent from the client index: {file_id}")
    try:
        keys = []
        for mode in (0, 1):
            buf, required = ctypes.create_string_buffer(16), ctypes.c_size_t()
            if not info(handle, mode, buf, 16, ctypes.byref(required)):
                raise OSError(f"Missing file key for {file_id}")
            keys.append(buf.raw)
        return tuple(keys)
    finally:
        lib.CascCloseFile(handle)


def archive_locations(client, wanted):
    def scan(path):
        data = path.read_bytes()
        footer = data[-36:]
        if len(footer) != 36 or footer[16:19] != b"\1\0\0" or footer[20:24] != bytes((4,4,16,8)):
            return []
        page_size = footer[19] * 1024
        pages = len(data) // (page_size + 16)
        result = []
        for offset in range(0, pages*page_size, page_size):
            view = memoryview(data)[offset:offset + page_size//24*24]
            for key, size, start in struct.iter_unpack(">16sII", view):
                if key in wanted:
                    result.append((key, (path.stem, start, size)))
        return result
    locations = {}
    with ThreadPoolExecutor(max_workers=4) as pool:
        for found in pool.map(scan, (client/"Data"/"indices").glob("*.index")):
            locations.update(found)
    return locations


def download_range(location):
    name, start, size = location
    if len(name)!=32 or any(c not in "0123456789abcdef" for c in name) or not 0<size<32*1024**2:
        raise ValueError("Invalid material archive entry")
    end = start + size - 1
    url = f"https://us.cdn.blizzard.com/tpr/wow/data/{name[:2]}/{name[2:4]}/{name}"
    with urlopen(Request(url, headers={"Range":f"bytes={start}-{end}"}), timeout=40) as response:
        if response.status != 206 or not response.headers.get("Content-Range","").startswith(f"bytes {start}-{end}/"):
            raise ValueError("CDN did not return the requested file range")
        encoded = response.read(size+1)
    if len(encoded)!=size:
        raise ValueError("CDN range size mismatch")
    return decode_blte(encoded)


def download_loose(encoded):
    # Some EKeys are distributed as standalone BLTE objects in the same CDN.
    name = encoded.hex()
    url = f"https://us.cdn.blizzard.com/tpr/wow/data/{name[:2]}/{name[2:4]}/{name}"
    with urlopen(url, timeout=40) as response:
        blob = response.read(32 * 1024**2 + 1)
    if len(blob) > 32 * 1024**2:
        raise ValueError("Oversized loose material")
    return decode_blte(blob)


def fetch(client, library, addon, destination, file_ids=None):
    verify_forever_build(client)
    destination.mkdir(parents=True, exist_ok=True)
    archive = ClientArchive(library.resolve(),client.resolve())
    pending = {}
    try:
        for file_id in (required_ids(addon) if file_ids is None else sorted(set(file_ids))):
            content, encoded = file_keys(archive,file_id)
            path = destination/f"{file_id}.blp"
            if path.is_file() and hashlib.md5(path.read_bytes()).digest()==content:
                continue
            try:
                data=archive.read(file_id)
            except (ValueError,OSError):
                pending[file_id]=(content,encoded)
                continue
            if hashlib.md5(data).digest()!=content:
                raise ValueError(f"Unexpected local content for {file_id}")
            path.write_bytes(data)
    finally:
        archive.close()
    if pending:
        locations = archive_locations(client,{encoded for _,encoded in pending.values()})
        def remote(entry):
            file_id,(content,encoded)=entry
            data = download_range(locations[encoded]) if encoded in locations else download_loose(encoded)
            if hashlib.md5(data).digest()!=content:
                raise ValueError(f"Unexpected CDN content for {file_id}")
            path=destination/f"{file_id}.blp"
            tmp=path.with_suffix(".partial")
            tmp.write_bytes(data)
            tmp.replace(path)
        with ThreadPoolExecutor(max_workers=4) as pool:
            list(pool.map(remote,pending.items()))


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client",type=Path)
    parser.add_argument("libcasc",type=Path)
    parser.add_argument("destination",type=Path)
    parser.add_argument("--addon",type=Path,default=Path(__file__).resolve().parents[1]/"WorldTerrain")
    parser.add_argument("--ids", type=Path, help="Optional newline-separated list of numeric scenery material IDs")
    args=parser.parse_args()
    ids = [int(value) for value in args.ids.read_text().split()] if args.ids else None
    fetch(args.client,args.libcasc,args.addon,args.destination,ids)
