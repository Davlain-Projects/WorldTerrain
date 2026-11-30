"""Export the native zone map overlay layout from a local Forever client.

A zone's base map art is blank parchment. Its roads, rivers and towns are
separate overlay pieces, which the game API only returns once explored. This
tool reads the placement of every piece from the client's own tables, so the
2D view can show the complete map. It writes texture IDs and positions only;
the artwork itself always comes from the game.
"""
import argparse
import os
import struct
import tempfile
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

if __package__:
    from .read_client import ClientArchive, verify_forever_build
else:
    from read_client import ClientArchive, verify_forever_build

# FileDataID, number of stored fields. A different field count means that the
# table layout changed, so fail instead of exporting misread values.
TABLES = {
    "WorldMapOverlay": (1134579, 13),
    "WorldMapOverlayTile": (1957212, 4),
    "UiMapXMapArt": (1957217, 2),
}
HEADER = struct.Struct("<9I2H7I")
SECTION = struct.Struct("<Q8I")
STORAGE = struct.Struct("<2H5I")
NONE, BITPACKED, COMMON, PALLET, PALLET_ARRAY, BITPACKED_SIGNED = range(6)


@dataclass
class Row:
    id: int
    fields: list
    parent: int | None = None


@dataclass
class Overlay:
    width: int
    height: int
    x: int
    y: int
    textures: list = field(default_factory=list)
    # Narrow edge textures are padded to at least this many texels.
    padding: int = 16


def _bits(record, offset, size):
    first = offset // 8
    last = (offset + size + 7) // 8
    return int.from_bytes(record[first:last], "little") >> (offset % 8) & ((1 << size) - 1)


def _field(record, info, pallet, common, row_id):
    offset, size, _, kind, *extra = info
    if kind == NONE:
        # Plain arrays occupy several 32-bit (or smaller) elements.
        return _bits(record, offset, size)
    if kind in (BITPACKED, BITPACKED_SIGNED):
        value = _bits(record, offset, size)
        if kind == BITPACKED_SIGNED and size and value >> (size - 1):
            value -= 1 << size
        return value
    if kind == COMMON:
        return common.get(row_id, extra[0])
    index = _bits(record, offset, size)
    if kind == PALLET:
        return pallet[index]
    if kind == PALLET_ARRAY:
        count = extra[2]
        return tuple(pallet[index * count:(index + 1) * count])
    raise ValueError(f"Unsupported WDC5 field compression {kind}")


def read_table(data):
    """Read the numeric rows of a dense WDC5 table."""
    if data[:4] != b"WDC5":
        raise ValueError("Expected a WDC5 table")
    at = 4 + 4 + 128
    (_, _, record_size, _, _, _, _, _, _, flags, id_index, field_count, _, _, storage_size,
     common_size, pallet_size, section_count) = HEADER.unpack_from(data, at)
    if flags & 1:
        raise ValueError("Sparse WDC5 tables are not supported")
    at += HEADER.size
    sections = [SECTION.unpack_from(data, at + i * SECTION.size) for i in range(section_count)]
    at += section_count * SECTION.size + field_count * 4
    if storage_size != field_count * STORAGE.size:
        raise ValueError("Unexpected WDC5 field storage size")
    storage = [STORAGE.unpack_from(data, at + i * STORAGE.size) for i in range(field_count)]
    at += storage_size
    pallets, commons = [], []
    for info in storage:
        size = info[2] if info[3] in (PALLET, PALLET_ARRAY) else 0
        pallets.append(struct.unpack_from(f"<{size // 4}I", data, at))
        at += size
    for info in storage:
        size = info[2] if info[3] == COMMON else 0
        commons.append(dict(struct.iter_unpack("<2I", data[at:at + size])))
        at += size
    if sum(i[2] for i in storage if i[3] in (PALLET, PALLET_ARRAY)) != pallet_size \
            or sum(i[2] for i in storage if i[3] == COMMON) != common_size:
        raise ValueError("Unexpected WDC5 auxiliary data size")

    rows = []
    for key, start, count, strings, _, id_bytes, relation_bytes, _, copies in sections:
        body = data[start:start + count * record_size]
        if key and not any(body):
            continue  # Encrypted section without an available key.
        if len(body) != count * record_size:
            raise ValueError("Truncated WDC5 section")
        cursor = start + count * record_size + strings
        ids = struct.unpack_from(f"<{id_bytes // 4}I", data, cursor)
        cursor += id_bytes
        copied = struct.unpack_from(f"<{copies * 2}I", data, cursor)
        cursor += copies * 8
        parents = {}
        if relation_bytes:
            relation_count = struct.unpack_from("<I", data, cursor)[0]
            for parent, index in struct.iter_unpack("<2I", data[cursor + 12:cursor + 12 + relation_count * 8]):
                parents[index] = parent
        by_id = {}
        for index in range(count):
            record = body[index * record_size:(index + 1) * record_size]
            row_id = ids[index] if ids else _field(record, storage[id_index], pallets[id_index], {}, 0)
            values = [_field(record, info, pallets[i], commons[i], row_id) for i, info in enumerate(storage)]
            by_id[row_id] = Row(row_id, values, parents.get(index))
        for new_id, source_id in zip(copied[::2], copied[1::2]):
            source = by_id[source_id]
            by_id[new_id] = Row(new_id, list(source.fields), source.parent)
        rows.extend(by_id.values())
    return rows


def assemble(overlays, tiles, links):
    """Join pieces and their textures, in row-major order, under each UiMap."""
    pieces = {}
    by_art = defaultdict(list)
    for row in overlays:
        # ID, UiMapArtID, width, height, x, y, hit rectangle, condition, flags, areas.
        art, width, height, x, y = row.fields[1:6]
        if width > 0 and height > 0:
            pieces[row.id] = Overlay(width, height, x, y)
            by_art[art].append(row.id)
    grids = defaultdict(dict)
    for tile in tiles:
        # Row, column, layer, texture, with the overlay as the row's parent.
        row, column, layer, texture = tile.fields
        if layer == 0 and texture:
            grids[tile.parent][row, column] = texture
    for piece_id, piece in pieces.items():
        columns, rows = -(-piece.width // 256), -(-piece.height // 256)
        grid = grids.get(piece_id, {})
        wanted = [(r, c) for r in range(rows) for c in range(columns)]
        if all(cell in grid for cell in wanted):
            piece.textures = [grid[cell] for cell in wanted]
    result = {}
    for link in links:
        # Phase, art, with the UiMap as the row's parent. Phase 0 is the default art.
        phase, art = link.fields
        found = [pieces[i] for i in sorted(by_art.get(art, ())) if pieces[i].textures]
        if phase == 0 and link.parent and found:
            result[link.parent] = found
    return result


def padded(size, minimum):
    """Smallest power of two, up to 256, that holds an edge strip."""
    edge = minimum
    while edge < size and edge < 256:
        edge *= 2
    return edge


def measure_padding(piece, read):
    """Find the padding that matches every source texture, or fail."""
    columns = -(-piece.width // 256)
    sizes = []
    for index, texture in enumerate(piece.textures):
        row, column = divmod(index, columns)
        data = read(texture)
        if data[:4] != b"BLP2":
            raise ValueError(f"Expected a BLP2 map overlay: {texture}")
        sizes.append((min(256, piece.width - column * 256), min(256, piece.height - row * 256),
                      *struct.unpack_from("<2I", data, 12)))
    for minimum in (16, 32):
        if all((padded(w, minimum), padded(h, minimum)) == (tw, th) for w, h, tw, th in sizes):
            piece.padding = minimum
            return
    raise ValueError(f"Unexpected map overlay texture size: {piece.textures[0]}")


def lua_source(maps):
    lines = ["-- Native map overlay layout generated by tools/build_map_overlays.py.",
             "local _, ns = ...", "ns.mapOverlays = {"]
    for map_id, pieces in sorted(maps.items()):
        lines.append(f"    [{map_id}] = {{")
        for p in pieces:
            values = ", ".join(map(str, (p.width, p.height, p.x, p.y, *p.textures)))
            suffix = f", padding = {p.padding}" if p.padding != 16 else ""
            lines.append(f"        {{ {values}{suffix} }},")
        lines.append("    },")
    lines.append("}")
    return "\n".join(lines) + "\n"


def read_maps(read):
    tables = {}
    for name, (file_id, fields) in TABLES.items():
        rows = read_table(read(file_id))
        if not rows or any(len(row.fields) != fields for row in rows):
            raise ValueError(f"Unexpected {name} layout")
        tables[name] = rows
    maps = assemble(tables["WorldMapOverlay"], tables["WorldMapOverlayTile"], tables["UiMapXMapArt"])
    if not maps:
        raise ValueError("No native map overlays found")
    for pieces in maps.values():
        for piece in pieces:
            measure_padding(piece, read)
    return maps


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client", type=Path)
    parser.add_argument("libcasc", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    verify_forever_build(args.client)
    archive = ClientArchive(args.libcasc, args.client)
    try:
        exported = read_maps(archive.read)
    finally:
        archive.close()
    with tempfile.NamedTemporaryFile("w", dir=args.output.parent, delete=False, encoding="ascii", newline="\n") as tmp:
        tmp.write(lua_source(exported))
    os.chmod(tmp.name, 0o644)
    os.replace(tmp.name, args.output)
    print(f"{len(exported)} maps, {sum(map(len, exported.values()))} overlays")
