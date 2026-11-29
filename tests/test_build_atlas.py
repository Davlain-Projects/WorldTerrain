import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from build_atlas import Atlas, parse_position


def position(world=0, north=200, west=100, zone=1429):
    return {"instance": world, "uiMap": zone, "worldX": north, "worldY": west}


class AtlasTest(unittest.TestCase):
    def test_world_coordinates_decrease_east_and_south(self):
        point = parse_position(position())
        self.assertEqual((point.region, point.ui_map), ("Azeroth", 1429))
        self.assertLess(point.x, 0.5)
        self.assertLess(point.y, point.x)
        self.assertEqual(parse_position(position(world=3021)).region, "Preserved")
        self.assertIsNone(parse_position(position(world=600)))
        self.assertIsNone(parse_position(position(north=20000)))

    def test_newer_nearby_pins_win_without_merging_quest_roles(self):
        atlas = Atlas()
        for build, x in ((71091, 100), (71139, 105)):
            atlas.consume(build, "npcs", {"npcs": {"9": {
                "name": "Guide",
                "positions": [position(west=x)],
                "offers": {"7": {}},
                "takes": {"7": {}},
            }}})
        atlas.consume(71139, "objectives", {"quests": {"7": {
            "1": {"positions": [position(west=130)]},
            "2": {"positions": [position(west=135)]},
        }}})
        output = atlas.render()
        self.assertEqual(output.count('"Guide"'), 1)
        self.assertNotIn("71091", output)
        self.assertEqual(len(atlas.npcs["Azeroth"]), 1)
        self.assertEqual({pin.kind for pin in atlas.quests[7]}, {"start", "end", "quest"})
        self.assertEqual({pin.objective for pin in atlas.quests[7] if pin.kind == "quest"}, {1, 2})

    def test_observed_coordinates_do_not_require_ui_vector(self):
        atlas = Atlas()
        atlas.consume(71139, "creatures", {"creatures": {
            "5": {"name": "Field creature", "positions": [position(world=2991, zone=2521)]},
            "6": {"name": "Unmapped creature", "positions": [position(world=63)]},
        }})
        output = atlas.render()
        self.assertIn("Zephras", atlas.npcs)
        self.assertNotIn("Unmapped creature", output)


if __name__ == "__main__":
    unittest.main()
