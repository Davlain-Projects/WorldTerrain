"""Package precisely the files loaded by the addon plus its attribution."""
import argparse
import os
import re
import tempfile
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "WorldTerrain"


def package(destination, addon=ROOT):
    addon = addon.resolve()
    toc = addon / "WorldTerrain.toc"
    declared = [line.strip() for line in toc.read_text().splitlines()
                if line.strip() and not line.lstrip().startswith("#")]
    paths = [toc]
    for name in declared:
        path = addon / name.replace("\\", "/")
        paths.append(path)
        if path.name == "SceneryMaterialFiles.lua":
            ids = re.findall(r"^    \[(\d+)\] = [12],$", path.read_text(), re.MULTILINE)
            if not ids:
                raise ValueError("Empty scenery material catalog")
            paths.extend(addon / "SceneryMaterials" / (file_id + ".blp") for file_id in ids)
            opaque = re.findall(r'^    \[(\d+)\] = "o",$', path.read_text(), re.MULTILINE)
            paths.extend(addon / "SceneryMaterials" / (file_id + "o.blp") for file_id in opaque)
        if path.name == "CityViewData.lua":
            for city, columns, rows, count in re.findall(
                    r'name = "(\w+)".*columns = (\d+), rows = (\d+), directions = (\d+) }', path.read_text()):
                parts = int(columns) * int(rows)
                suffixes = [f"_{part + 1}" for part in range(parts)] if parts > 1 else [""]
                paths.extend(addon / "CityViews" / f"{city}_{index:02d}{suffix}.blp"
                             for index in range(int(count)) for suffix in suffixes)
                paths.append(addon / "CityViews" / f"{city}_mask.tga")
        if path.name == "MaterialFiles.lua":
            ids = re.findall(r"^    \[(\d+)\] = true,$", path.read_text(), re.MULTILINE)
            if not ids:
                raise ValueError("Empty bundled material catalog")
            paths.extend(addon / "Materials" / (file_id + ".blp") for file_id in ids)
        if path.suffix == ".xml":
            for node in ET.parse(path).getroot().iter():
                if node.tag.rsplit("}", 1)[-1] == "Script":
                    paths.append(path.parent / node.attrib["file"].replace("\\", "/"))
    media_dir = addon / "Media"
    if media_dir.is_dir():
        paths.extend(sorted(media_dir.glob("*.tga")))
    paths.append(addon / "ATLAS_NOTICE.txt")
    zone_notice = addon / "ZONE_DATA_NOTICE.txt"
    if zone_notice.is_file():
        paths.append(zone_notice)
    if len(set(paths)) != len(paths):
        raise ValueError("Duplicate entries in addon manifest")
    destination = destination.resolve()
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=destination.parent, delete=False) as tmp:
        stage = Path(tmp.name)
    try:
        with zipfile.ZipFile(stage, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            for path in paths:
                rel = path.resolve().relative_to(addon)
                entry = zipfile.ZipInfo("WorldTerrain/" + rel.as_posix(), (2026, 11, 29, 0, 0, 0))
                entry.external_attr = 0o100644 << 16
                archive.writestr(entry, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        with zipfile.ZipFile(stage) as archive:
            if archive.testzip() is not None:
                raise ValueError("Invalid ZIP checksum")
        os.replace(stage, destination)
    finally:
        stage.unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--addon", type=Path, default=ROOT, help="Path to the locally built addon folder")
    args = parser.parse_args()
    package(args.destination, args.addon)
