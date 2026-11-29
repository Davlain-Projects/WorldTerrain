#!/usr/bin/env python3
"""Compile observed NPC and quest locations from a pinned EG Link snapshot."""

import argparse
import json
import math
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from urllib.request import urlopen

SOURCE = "JIVESCORP/eg-link-output-wowf"
REVISION = "62b0bbc6786fb719ace03c57b39f3255e908f06f"
FIRST_BUILD = 70790
TARGET_BUILD = 71139
WORLD_REGIONS = {
    0: "Azeroth", 1: "Kalimdor", 30: "Alterac", 489: "Warsong",
    529: "Arathi", 2991: "Zephras", 2997: "Darkspear",
    37: "AzsharaCrater", 2868: "ScarletPhase", 2980: "Dalaran",
    2995: "HyjalCrater", 2996: "WinterWarsong", 3005: "Gilneas",
    3021: "Preserved", 3104: "Map3104",
}
SPAN_YARDS = 64 * 1600 / 3
DATASETS = ("npcs", "objectives", "creatures")
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / "WorldTerrain" / "AtlasData.lua"


@dataclass(frozen=True)
class Point:
    region: str
    x: float
    y: float
    ui_map: int


@dataclass(frozen=True)
class Pin:
    point: Point
    kind: str
    build: int
    npc_id: int = 0
    objective: int = 0
    name: str = ""


def natural_id(value):
    try:
        number = int(value)
    except (ValueError, TypeError):
        return None
    return number if number > 0 and str(value) == str(number) else None


def parse_position(record):
    region = WORLD_REGIONS.get(record.get("instance"))
    north, west = record.get("worldX"), record.get("worldY")
    if not region or type(north) not in (int, float) or type(west) not in (int, float):
        return None
    x, y = 0.5 - west / SPAN_YARDS, 0.5 - north / SPAN_YARDS
    if 0 <= x < 1 and 0 <= y < 1:
        return Point(region, x, y, natural_id(record.get("uiMap")) or 0)
    return None


def lua_string(value):
    raw = value.encode("utf-8")
    chars = []
    for c in raw:
        if c in (34, 92):
            chars.append("\\" + chr(c))
        elif 32 <= c < 127:
            chars.append(chr(c))
        else:
            chars.append(f"\\{c:03d}")
    return '"' + "".join(chars) + '"'


def read_name(record):
    name = record.get("name")
    if not isinstance(name, str):
        return ""
    return "".join(c for c in name if c.isprintable() and c != "|").strip()[:100]


class Atlas:
    def __init__(self):
        self.pins = []
        self.npcs = defaultdict(list)
        self.quests = defaultdict(list)

    def consume(self, build, dataset, data):
        if dataset in ("npcs", "creatures"):
            groups = ("npcs", "objects") if dataset == "npcs" else ("creatures",)
            for group in groups:
                for record_id, record in data.get(group, {}).items():
                    npc_id = natural_id(record_id)
                    if not npc_id:
                        continue
                    name = read_name(record)
                    kind = "encounter" if group == "creatures" else "npc"
                    for observation in record.get("positions", ()):
                        point = parse_position(observation)
                        if not point:
                            continue
                        if group != "objects":
                            self.pins.append((None, Pin(point, kind, build, npc_id, name=name)))
                        for field, phase in (("offers", "start"), ("takes", "end")):
                            for quest in record.get(field, {}):
                                quest_id = natural_id(quest)
                                if quest_id:
                                    related_npc = npc_id if group == "npcs" else 0
                                    self.pins.append((quest_id, Pin(point, phase, build, related_npc)))
        else:
            for record_id, objectives in data.get("quests", {}).items():
                quest_id = natural_id(record_id)
                if not quest_id:
                    continue
                for objective_id, record in objectives.items():
                    objective = natural_id(objective_id)
                    if objective:
                        for observation in record.get("positions", ()):
                            point = parse_position(observation)
                            if point:
                                self.pins.append((quest_id, Pin(point, "quest", build, objective=objective)))
            for record_id, record in data.get("completed", {}).items():
                quest_id = natural_id(record_id)
                if quest_id:
                    for observation in record.get("positions", ()):
                        point = parse_position(observation)
                        if point:
                            self.pins.append((quest_id, Pin(point, "quest", build)))

    def deduplicate(self):
        self.npcs.clear()
        self.quests.clear()
        groups = defaultdict(list)
        # Build wins among nearby records. Service interactions outrank encounters.
        for quest, pin in sorted(self.pins, key=lambda item: (item[1].kind == "encounter", -item[1].build)):
            point = pin.point
            key = (point.region, quest, pin.kind, pin.npc_id, pin.objective)
            group = groups[key]
            if len(group) >= 12:
                continue
            yards = 150 if pin.kind in ("encounter", "quest") else 35
            separation = yards / SPAN_YARDS
            if any(math.hypot(point.x - previous.x, point.y - previous.y) < separation for previous in group):
                continue
            group.append(point)
            if quest:
                self.quests[quest].append(pin)
            else:
                self.npcs[point.region].append(pin)

    def render(self):
        self.deduplicate()
        lines = [
            "-- Generated by tools/build_atlas.py.",
            "-- Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0.",
            f"-- Sparse observed locations adapted from {SOURCE}@{REVISION}.",
            "local _, ns = ...",
            "ns.atlas = {",
            "    npcs = {",
        ]
        for region, pins in sorted(self.npcs.items()):
            lines.append(f"        {region} = {{")
            for pin in pins:
                p = pin.point
                interaction = "true" if pin.kind == "npc" else "false"
                lines.append(f"            {{{pin.npc_id},{p.x:.7f},{p.y:.7f},{p.ui_map},{pin.build},{interaction},{lua_string(pin.name)}}},")
            lines.append("        },")
        lines += ["    },", "    quests = {"]
        for quest, pins in sorted(self.quests.items()):
            lines.append(f"        [{quest}] = {{")
            for pin in pins:
                p = pin.point
                lines.append(f'            {{"{p.region}",{p.x:.7f},{p.y:.7f},{p.ui_map},{pin.build},"{pin.kind}",{pin.npc_id},{pin.objective}}},')
            lines.append("        },")
        return "\n".join(lines + ["    },", "}", ""])


def fetch(path, cache):
    destination = cache / path
    if destination.is_file():
        return json.loads(destination.read_bytes())
    with urlopen(f"https://raw.githubusercontent.com/{SOURCE}/{REVISION}/{path}", timeout=30) as stream:
        raw = stream.read()
    parsed = json.loads(raw)
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(raw)
    return parsed


def build(cache):
    atlas = Atlas()
    index = fetch("data/index.json", cache)
    downloads = []
    for version, datasets in sorted(index["products"]["wowf"].items(), reverse=True):
        build_number = int(version.rsplit(".", 1)[1])
        if FIRST_BUILD <= build_number <= TARGET_BUILD:
            for dataset in DATASETS:
                if dataset in datasets:
                    downloads.append((build_number, dataset, f"data/wowf/{version}/{dataset}.json"))
    if not downloads or downloads[0][0] != TARGET_BUILD:
        raise ValueError("Expected source build is missing")
    with ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(lambda item: fetch(item[2], cache), downloads))
    for (build_number, dataset, _), data in zip(downloads, results, strict=True):
        metadata = data.get("meta", {})
        if metadata.get("clientBuild") != f"1.60.1.{build_number}" or metadata.get("schemaVersion") != 1 \
            or metadata.get("dataset") != dataset or metadata.get("license") != "CC BY 4.0":
            raise ValueError(f"Unexpected metadata for {dataset} ({build_number})")
        atlas.consume(build_number, dataset, data)
    return atlas


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, required=True, help="Directory for the pinned observation files")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    options = parser.parse_args()
    atlas = build(options.cache)
    output = atlas.render()
    temporary = options.output.with_suffix(".lua.tmp")
    temporary.write_text(output, encoding="ascii")
    temporary.replace(options.output)
    npc_count = len({pin.npc_id for pins in atlas.npcs.values() for pin in pins})
    print(f"{npc_count} distinct NPC IDs ({sum(map(len, atlas.npcs.values()))} pins), "
          f"{len(atlas.quests)} quest IDs ({sum(map(len, atlas.quests.values()))} pins)")


if __name__ == "__main__":
    main()
