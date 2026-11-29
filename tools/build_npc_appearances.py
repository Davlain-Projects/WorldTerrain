"""Build conservative display fallbacks for the 71139 native NPC model widget.

The game normally resolves a creature entry itself. For fallback the client
Creature table must have one display, or two supported server query caches
must independently agree on a single-display record. Export only numeric
creature/display IDs. Names, player data and query logs are never bundled.
"""
import argparse
import csv
import math
from pathlib import Path
import struct


def cache_singles(data, build, locale, known_displays):
    if len(data) < 24 or struct.unpack_from("<4sI4sIII", data) != (b"BOMW", build, locale, 688, 4, 0):
        raise ValueError("Unexpected Forever creature cache header")
    result = {}
    conflicts = set()
    offset = 24
    while offset + 8 <= len(data):
        entry, length = struct.unpack_from("<II", data, offset)
        offset += 8
        if offset + length > len(data):
            raise ValueError("Incomplete creature cache record")
        row = data[offset:offset+length]
        offset += length
        if entry == length == 0:
            if any(data[offset:]):
                raise ValueError("Unexpected content after cache terminator")
            return {key: value for key, value in result.items() if key not in conflicts}
        if entry == 0 or length < 62:
            continue
        # Narrow reader for the single primary-name layout only. Alternate
        # names and other layouts are deliberately left to SetCreature().
        name_end = 15 + row[4]
        if row[4] < 2 or any(row[5:15]) or name_end + 46 > len(row):
            continue
        if row[name_end-1] != 0 or b"\0" in row[15:name_end-1]:
            continue
        count, total, display, scale, probability = struct.unpack_from("<IfIff", row, name_end+26)
        if count != 1:
            conflicts.add(entry)
            continue
        if display not in known_displays or not 0.1 <= scale <= 8 or not 0 <= probability <= 100:
            continue
        if not math.isclose(total, probability, abs_tol=1e-6):
            continue
        if entry in result and result[entry] != display:
            conflicts.add(entry)
        result[entry] = display
    raise ValueError("Missing creature cache terminator")


def reconcile(creatures, current, other):
    result = dict(creatures)
    for entry, display in current.items():
        if other.get(entry) != display:
            if entry in other:
                result.pop(entry, None)
            continue
        if entry in creatures and creatures[entry] != display:
            result.pop(entry, None)
            continue
        result[entry] = display
    return result


def build(creature_table, display_table, current_cache, other_cache, output):
    with display_table.open(encoding="utf-8", newline="") as f:
        displays = {int(row["ID"]) for row in csv.DictReader(f) if int(row["ModelID"]) > 0}
    static = {}
    variant_entries = set()
    with creature_table.open(encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            entry = int(row["ID"])
            ids = {int(row[f"DisplayID_{i}"]) for i in range(4)} - {0}
            if len(ids) > 1:
                variant_entries.add(entry)
            elif ids and ids <= displays:
                static[entry] = ids.pop()
    current = cache_singles(current_cache.read_bytes(), 71139, b"XMse", displays)
    other = cache_singles(other_cache.read_bytes(), 70862, b"SUne", displays)
    unique = reconcile(static, current, other)
    lines = ["-- Verified unique display IDs. SetCreature is always preferred.",
             "local _, ns = ...", "ns.npcDisplayFallbacks = {"]
    for entry, display in sorted(unique.items()):
        if entry not in variant_entries:
            lines.append(f"    [{entry}] = {display},")
    lines.append("}\n")
    output.write_text("\n".join(lines), encoding="ascii")
    print(f"{len(lines)-4} native creature display fallbacks for build 71139")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("creature_csv", type=Path)
    parser.add_argument("display_csv", type=Path)
    parser.add_argument("esmx_71139_cache", type=Path)
    parser.add_argument("enus_70862_cache", type=Path)
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1]/"WorldTerrain"/"NPCProfiles.lua")
    a = parser.parse_args()
    build(a.creature_csv, a.display_csv, a.esmx_71139_cache, a.enus_70862_cache, a.output)
