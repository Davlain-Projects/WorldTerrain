import os
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

from tools import build_zone_data, package_addon


class BuildZoneDataTests(unittest.TestCase):
    def test_simplify_polyline_preserves_endpoints_and_bounds_count(self):
        raw = [0, 0, 10, 1, 20, 2, 30, 50, 40, 2, 50, 1, 60, 0, 70, 0]
        reduced = build_zone_data.simplify_polyline(raw, max_points=4)
        self.assertEqual(len(reduced), 8)
        self.assertEqual(reduced[:2], [0, 0])
        self.assertEqual(reduced[-2:], [70, 0])
        self.assertIn(50, reduced)

    def test_build_zone_data_from_fixture_loads_in_lua(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            om = root / "openmap"
            om.mkdir()
            (om / "Levels.lua").write_text(
                "local _, ns = ...\nns.MapLevels = {\n  [1429] = { 1, 10 },\n  [2521] = { 1, 12 },\n}\n",
                encoding="utf-8",
            )
            (om / "Places.lua").write_text(
                """local _, ns = ...
ns.MapPlaces = {
  instances = {
    { 0, -11207.8, 1681.2, { { 36, "Deadmines", false, 17, 26 } } },
    { nil, 0.213, 0.278, { { 2970, "The Drowned City", false, 35, 42 } }, map = 1434 },
  },
  bosses = {
    [36] = { "Rhahk'Zor", "Edwin VanCleef" },
    [2970] = { "Zul'Alai" },
  },
  transports = {
    { "boat", "Booty Bay - Ratchet", 0, -14277.7, 582.9, 1, -1005.6, -3841.6 },
  },
  sailings = {
    { "boat", "Booty Bay - Ratchet", { { 0, { -14336, 1558, -14300, 900, -14278, 583 } } } },
  },
}
""",
                encoding="utf-8",
            )
            (om / "FlightData.lua").write_text(
                """local _, ns = ...
ns.MapFlights = {
  nodes = {
    [2] = { "Stormwind, Elwynn", 0, -8832.8, 478.6, 1 },
    [4] = { "Sentinel Hill, Westfall", 0, -10628.9, 1036.7, 1 },
  },
  paths = {
    { 2, 4, 2100, 50, { -8832, 478, -9500, 800, -10628, 1036 } },
    { 4, 2, 2100, 50, { -10628, 1036, -9500, 800, -8832, 478 } },
  },
}
""",
                encoding="utf-8",
            )
            (om / "Caves.lua").write_text(
                """local _, ns = ...
ns.MapCaves = {
  [38] = { "Fargodeep Mine", 0, -9860.0, 41.8, -9700.0, 281.8, 0, 0, 1, 1, { 1 } },
  [39] = { "Fargodeep Mine", 0, -9880.0, 34.2, -9710.0, 289.2, 0, 0, 1, 1, { 2 } },
}
""",
                encoding="utf-8",
            )
            zones_csv = root / "zones.csv"
            zones_csv.write_text(
                "world_id,ui_map_id,name,north_yards,west_yards\n0,1429,Elwynn Forest,-9096.8745,-200.0\n",
                encoding="utf-8",
            )
            output = root / "ZoneData.lua"
            stats = build_zone_data.build_zone_data(om, zones_csv, output, revision="test-rev")
            self.assertEqual(stats["zones"], 2)
            self.assertEqual(stats["instances"], 2)
            self.assertEqual(stats["flight_nodes"], 2)
            self.assertEqual(stats["flight_links"], 1)  # deduplicated undirected link
            self.assertEqual(stats["caves"], 1)         # deduplicated multi-floor mine

            lua_bin = os.environ.get("WORLD_TERRAIN_LUA") or shutil.which("lua") or shutil.which("lua5.1")
            if lua_bin:
                check = (
                    f'local ns = {{}}; assert(loadfile({output.as_posix()!r}))("WT", ns); '
                    'assert(ns.zoneData.zones[1429].min == 1 and #ns.zoneData.caves == 1 and #ns.zoneData.flights.links == 1)'
                )
                subprocess.run([lua_bin, "-e", check], check=True)

    def test_package_addon_bundles_media_tgas_and_zone_notice(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            addon = root / "WorldTerrain"
            addon.mkdir()
            (addon / "WorldTerrain.toc").write_text(
                "## Interface: 16001\n## Version: 0.6.0\nZoneData.lua\nMap.lua\n",
                encoding="utf-8",
            )
            (addon / "ZoneData.lua").write_text("-- data\n", encoding="utf-8")
            (addon / "Map.lua").write_text("-- map\n", encoding="utf-8")
            (addon / "ATLAS_NOTICE.txt").write_text("atlas\n", encoding="utf-8")
            (addon / "ZONE_DATA_NOTICE.txt").write_text("mit\n", encoding="utf-8")
            media = addon / "Media"
            media.mkdir()
            (media / "pin_dungeon.tga").write_bytes(b"TGA")
            dest = root / "WorldTerrain.zip"
            package_addon.package(dest, addon=addon)
            with zipfile.ZipFile(dest) as zf:
                names = set(zf.namelist())
            self.assertIn("WorldTerrain/Media/pin_dungeon.tga", names)
            self.assertIn("WorldTerrain/ZONE_DATA_NOTICE.txt", names)
            self.assertIn("WorldTerrain/ATLAS_NOTICE.txt", names)


if __name__ == "__main__":
    unittest.main()
