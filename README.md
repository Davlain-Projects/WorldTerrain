# WorldTerrain for World of Warcraft: Forever

WorldTerrain adds an interactive **2D and 3D cartographic view** to the native World Map. Open the map with **M** and choose **3D** to explore Azeroth continuously in **2D** (top-down pan & zoom) or **3D** (tilted terrain, outdoor scenery and 3D NPCs), inspect zone level ranges, dungeons, raids, flight paths, ships and caves, or return to the native map with **2D** in the title bar.

WorldTerrain **0.6.0** targets WoW: Forever **1.60.1.71139** (interface **16001**). This public repository contains the addon source, the attributed observation atlas, the MIT-attributed zone encyclopedia data, original TGA UI icons, the asset build tools and tests. An installable package requires a local build from a copy of the game. The generated height grids, geometry and texture caches stay in your local build directory.

Version 0.6.0 introduces an autonomous **2D | 3D** view switcher inside WorldTerrain, a rotating interactive compass rose, a collapsible floating zone info card, live player and cursor coordinates, flight and boat/zeppelin routes, dungeon and raid entrances with boss lists, cave entrances, dynamic player-relative zone level coloring, and original 32-bit TGA UI iconography.

## Install and use

1. Build `WorldTerrain.zip` using the instructions below.
2. Extract it into `World of Warcraft/_forever_/Interface/AddOns`. Check that the resulting path is `WorldTerrain/WorldTerrain.toc` inside `AddOns`.
3. Enable **World Terrain** in the character's addon list. Restart a running client if it has yet to discover the folder.
4. Open **M → 3D** and switch freely between **2D** (left-drag to pan) and **3D** (left-drag to orbit and tilt, right-drag to pan). Click the compass to align North (right-click to toggle 2D/3D), use the mouse wheel or zoom buttons to change scale, **My location** to center on your character, and **Reset** to frame the region.

The built addon runs inside the game without a companion program or other addons. The **Layers** menu filters quests, NPCs, 3D NPCs, guides, dungeons and raids, flight masters, boats/zeppelins, flight and sea routes, caves, zone level ranges, and the floating zone card. It also integrates optional data from [SnetForever](https://github.com/Davlain-Projects/SnetForever), Questie, RestedXP and TomTom, and coexists cleanly if OpenMap is also installed. WorldTerrain keeps its settings and your own observations in its SavedVariables.

## Terrain coverage

The targeted build covers **2,306 terrain tiles across 15 outdoor map spaces**. The first seven spaces are associated with native map views. The remaining spaces are selectable from the region menu and include terrain that may be inaccessible in play. Regional labels on the continents include Mount Hyjal, Riverglades and Shen'dralas.

| Map space | Terrain tiles |
| --- | ---: |
| Eastern Kingdoms | 736 |
| Kalimdor | 988 |
| Zephras Isle | 72 |
| Darkspear Islands | 25 |
| Alterac Valley | 35 |
| Warsong Gulch | 16 |
| Arathi Basin | 16 |
| Azshara Crater | 30 |
| Eastern Plaguelands (Scarlet Raid Phase) | 12 |
| Dalaran City | 16 |
| Hyjal Crater | 35 |
| Warsong Gulch (Winter) | 9 |
| Battle for Gilneas | 16 |
| Eastern Kingdoms Preserved | 60 |
| Client map 3104 | 240 |

Each tile uses a 65 × 65 height grid, with points about 8.33 yards apart and elevations stored in eighths of a yard. The client supplies the original overhead map texture. The viewer uses clean native ground art where available and feathers the scenery blend across terrain faces.

## Surface detail and outdoor scenery

Zooming in blends fine detail from grass, rock, dirt and cobblestone according to the local build's ground-layer data. A complete local build prepares 410 surface-detail textures with multiple resolutions for rendering at different distances. Of those, 405 retain their 1024 × 1024 source dimensions. The detail covers 2,033 tiles with ground-material layers. The other 273 tiles use the original overhead art. These textures improve surface detail while the height grid remains the same.

The **Objects** control displays buildings, bridges and outdoor props using simplified exterior surfaces in the same camera as the terrain. The reference build draws **458,478 of 459,214 placements** from **5,712 static models**. The 736 other placements reference 36 assets that yielded no usable exterior surface, including collision-only barriers and animated effects. Close-up geometry preserves texture seams and distinguishes cutout foliage from solid materials. The reference build has 4,904 additional high-detail meshes and a 513-texture scenery cache. Zooming out or panning can reduce detail.

High detail keeps the full 3D scene detail when rotating. Turning High detail off uses a smaller scene budget for smoother movement. When a 3D view opens, the addon prepares terrain images around the camera in small batches, including tiles beyond the opening angle. Both modes keep texture references across turns. In dense scenes, additional objects can load as they come into view. On opening a compact city view such as Theramore, the addon requests every direction in the background. Larger multi-panel views prepare the two neighboring directions. The viewer releases its texture references after the map has been hidden for 15 seconds.

The gear button next to **Objects** opens the graphics options. They are saved with your other settings and apply at once:

- **Object amount** (Low, Medium, High, Ultra) scales how many objects the 3D view considers and its scenery face budget. High is the default. Ultra stays within the viewer's fixed face limits.
- **Building priority**: **By value** (default) favors buildings that show more of a city for each face and keeps buildings ahead of props while dragging. **By distance** ranks buildings mainly by size and distance from the camera.
- **Vegetation: cut (stumps only)**, off by default, draws every tree and bush as a short low-poly stump at the same place. It does not load the original models, which can make dense forests faster. Giant flat-crowned trees stay hidden. Packages built with this version tag vegetation by model name. Older packages fall back to models made mostly of cutout foliage, which can miss some plants or include other cutout props.

The navigation map covers outdoor scenery. Walkable interiors, separate dungeon floors, collision and underground corridors are outside its scope. Small ledges can fall between height samples, and overhead map art can show roof detail beneath the rendered building.

## 3D NPCs and observations

Under **Layers → 3D NPCs**, the client can render up to six creature models near recorded NPC positions. Up to two visible figures play their idle animation, with confirmed quest givers and objectives prioritized when they have a creature ID. If a creature cannot be resolved, a local build with verified display ID hints can try those hints. The ordinary marker remains available when the model cannot be shown or is obscured. The figures depict the associated creatures and the markers report the observed locations. Those positions can differ from the creature's current location or patrol.

## Build a local package

Run these commands from the repository root on Linux with Python 3.10 or newer, NumPy, Pillow, a C++ compiler, and the shared library from [CascLib](https://github.com/ladislav-zezula/CascLib). The `CLIENT` path is the installation root with `.build.info` and `Data`. Use a Linux-accessible copy of the target build. If a read-only mount fails to open through CascLib, use a writable copy of the archive because some CascLib builds try to open backing files read/write.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install numpy Pillow

CLIENT=/absolute/path/to/World-of-Warcraft
CASC_LIB=/absolute/path/to/libcasc.so
BUILD="$PWD/build"
ADDON="$BUILD/WorldTerrain"
mkdir -p "$ADDON"
find WorldTerrain -maxdepth 1 -type f -exec cp -t "$ADDON" {} +
cp -r WorldTerrain/Media "$ADDON/"

# The terrain export expects a fresh cache directory.
python tools/read_client.py "$CLIENT" "$CASC_LIB" "$BUILD/terrain" --with-materials
python tools/build_terrain.py "$BUILD/terrain" "$ADDON"
python tools/material_layers.py --raw "$BUILD/terrain" --addon "$ADDON" --sample-side 8
python tools/read_materials.py "$CLIENT" "$CASC_LIB" "$BUILD/ground-originals" --addon "$ADDON"
python tools/pack_materials.py "$BUILD/ground-originals" --addon "$ADDON"

# Generate the direct placements before exporting building attachments.
python tools/scene_source.py "$CLIENT" "$CASC_LIB" "$BUILD/terrain" "$BUILD/direct" "$BUILD/models" --index-only
python tools/scene_children.py "$CLIENT" "$CASC_LIB" "$BUILD/terrain" "$BUILD/children"
python tools/scene_children.py --merge-indexes "$BUILD/direct" "$BUILD/children" "$BUILD/placements"
bash tools/build_meshoptimizer.sh "$BUILD/meshopt"
export WORLD_TERRAIN_MESHOPT="$BUILD/meshopt/libmeshopt.so"
python tools/scene_source.py "$CLIENT" "$CASC_LIB" "$BUILD/terrain" "$BUILD/placements" "$BUILD/models" --near-models "$BUILD/near-models"

# Export every texture used by the meshes. The client does not keep most of
# them on disk, and faces without a texture are drawn in one flat color.
python tools/scene_materials.py catalog tools/scenery-materials-71139.csv "$BUILD/scenery-materials.csv" "$BUILD/models" "$BUILD/near-models" --ids "$BUILD/scenery-ids.txt"
python tools/read_materials.py "$CLIENT" "$CASC_LIB" "$BUILD/scenery-originals" --ids "$BUILD/scenery-ids.txt"
python tools/scene_materials.py pack "$BUILD/scenery-materials.csv" "$BUILD/scenery-originals" --addon "$ADDON" --skip-unsupported --models "$BUILD/models" "$BUILD/near-models"

# Reconvert with the fallback colors of those textures, then split the cities.
# The forced reconversion also tags vegetation props for the stump option.
python tools/scene_source.py "$CLIENT" "$CASC_LIB" "$BUILD/terrain" "$BUILD/placements" "$BUILD/models" --near-models "$BUILD/near-models" --textures "$BUILD/scenery-originals" --force
python tools/scene_source.py "$CLIENT" "$CASC_LIB" "$BUILD/terrain" "$BUILD/placements" "$BUILD/models" --near-models "$BUILD/near-models" --textures "$BUILD/scenery-originals" --split-cities
python tools/pack_objects.py --placements "$BUILD/placements" --models "$BUILD/models" --near-models "$BUILD/near-models" --addon "$ADDON"

# List every native zone map piece for the 2D view.
python tools/build_map_overlays.py "$CLIENT" "$CASC_LIB" "$ADDON/MapOverlays.lua"

# Optional: render detailed city views with Blender 4.5 (BLENDER is its executable).
# PLACES in tools/city_views.py lists every available city and town. Repeat the first
# two commands for each CITY you want.
# Without them, only the placeholder command below these comments is needed.
#   python tools/city_views.py export "$CLIENT" "$CASC_LIB" "$BUILD/terrain" "$BUILD/unsplit" "$BUILD/scenery-originals" "$CITY" "$BUILD/city-scenes/$CITY"
#   "$BLENDER" -b --factory-startup --python-exit-code 1 -P tools/render_city_views.py -- "$BUILD/city-scenes/$CITY" --samples 96
#   python tools/city_views.py pack "$BUILD"/city-scenes/* --addon "$ADDON"
# Packing replaces the whole catalog, so pass every rendered city in one command.
# In each direction, tall trees that cover part of a building are left out.
# Giant trees that rise above a city, and models with flat crowns, are left out of every image.
# Textures missing from the local client appear as a plain color, and the export lists them.
# To fetch them from Blizzard's server, put their IDs in a text file, one per line, run
# this command, and then export and render the city again:
#   python tools/read_materials.py "$CLIENT" "$CASC_LIB" "$BUILD/scenery-originals" --ids "$BUILD/missing-textures.txt"
# "$BUILD/unsplit" is the --merge-indexes output from before --split-cities.
test -f "$ADDON/CityViewData.lua" || printf '%s
' '-- No rendered city views.' > "$ADDON/CityViewData.lua"

# Supply a loadable placeholder when building without optional display ID hints.
test -f "$ADDON/NPCProfiles.lua" || printf '%s\n' '-- Use native creature models.' > "$ADDON/NPCProfiles.lua"
python tools/package_addon.py "$BUILD/WorldTerrain.zip" --addon "$ADDON"
```

If the client has legacy texture or model names, `material_layers.py` and `scene_children.py` accept a matching `--listfile` of `FileDataID;path` rows. The material export can retrieve missing files from Blizzard's archive using the content keys in your local client. Geometry conversion, material export and ZIP creation require room for temporary files. Keep the build directory and finished ZIP local.

To include optional display ID hints, run `tools/build_npc_appearances.py` with the **71139** Creature and CreatureDisplayInfo tables, the **71139 esMX** and **70862 enUS** creature query caches, and `--output "$ADDON/NPCProfiles.lua"` before packaging. The client's native creature-model lookup remains active in either build. To regenerate the bundled observation atlas from its pinned upstream revision, run `python tools/build_atlas.py --cache "$BUILD/atlas-input" --output "$ADDON/AtlasData.lua"`. To regenerate the original UI `.tga` icons, run `python tools/build_ui_assets.py`.

## Verify changes

After installing the Python dependencies and Lua 5.1, run the tests from the repository root. The Python tests create their own terrain and scenery fixtures. Install `fast-simplification==0.2.0` to exercise the prototype mesh simplifier. Export `WORLD_TERRAIN_MESHOPT` as shown in the build instructions to exercise the current mesh simplifier with the pinned build-time library.

```sh
python -m pip install 'fast-simplification==0.2.0'
export WORLD_TERRAIN_LUA="$(command -v lua5.1)"
python -m unittest discover -s tests -p 'test_*.py'
for test_name in atlas city_views guides npc_models painted_map pins questie scene_lod snet viewer zone_data; do
    "$WORLD_TERRAIN_LUA" "tests/test_${test_name}.lua"
done
```

`tests/test_snet.lua` also accepts the path to an `AddOns` folder containing SnetForever and its Routes and Missions modules. The `test_world_map.lua` and `test_atlas_integration.lua` scenarios require a Forever profile of `wow-ui-sim` with the locally built addon installed. Use the live game to check the map's native rendering and cross-addon behavior.

See the original [atlas attribution](WorldTerrain/ATLAS_NOTICE.txt), the [zone data attribution](WorldTerrain/ZONE_DATA_NOTICE.txt) and the [project licensing notice](LICENSE.md). The data tools use the build-specific [Map table](https://wago.tools/db2/Map?build=1.60.1.71139), client map metadata and the native World of Warcraft API.
