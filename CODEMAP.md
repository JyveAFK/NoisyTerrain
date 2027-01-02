# Code map: NoisyTerrain (the NoiseTerrain addon)

Where things are. What the nodes do and their settings: [README.md](README.md). Why things are the
way they are, and what has been checked: [HANDOFF.md](HANDOFF.md).

## How it fits together

- `NoiseTerrain` (node) follows a target or the camera, picks cells by distance, builds them on
  worker threads, then shows, hides and caches them. It also places trees and moves the world
  back (floating origin).
- What is drawn is planned square by square (`_resolve()`, `_plan()`): `_cover` says which cell is drawn in each square. A big,
  bare cell is drawn only in the pieces where smaller ones are still missing (`_draw_pieces()`), so near land and its trees show
  early. Cells with trees are never cut. To see whether land is drawn somewhere, a cell's `visible` is not enough: see
  `tools/cover_check.gd`.
- Every height and moisture value comes from `NoiseTerrainSettings`, which blends in any
  `NoiseTerrainCellOverride` cells.
- `NoiseTerrainSky` sends the cloud values to your sky material and to the terrain material, so the
  shadows match the clouds. It never creates or changes the Environment.
- At start-up the tree model is baked into distant cards by `TreeImpostorBaker`, or loaded from `TreeBakeCache` if nothing has changed.

## `addons/noise_terrain/` (the addon)

| File | What it does | Connects to |
| --- | --- | --- |
| `noise_terrain.gd` | The terrain node, and by far the biggest file. In order: settings, start-up stages, public queries, per frame and floating origin, cell choice, cache and build order, `_resolve()` (what is shown), cell and tree building, materials, tree baking. | Settings, swapping, all shaders except the sky's, impostor baker |
| `noise_terrain_swap.gd` | How new cells take over from old (`swap_style`): easing shapes, fading, and holding a merge back until it has eased. | Used by the terrain; `terrain.gdshader` and `cell_ease.gdshaderinc` |
| `noise_terrain_pacer.gd` | Holds `target_fps`: times each frame and decides how many builders may run and how often finished cells are added. | Used by the terrain |
| `noise_terrain_warmup.gd` | Compatibility only: has every material drawn once during start-up, so that no shader is made in play. | Used by the terrain (`_warm_up()`) |
| `noise_terrain_kept_cells.gd` | Finished cells held outside the scene, so the same land loads quickly the next time (`kept_cells`). | Used by the terrain; the game holds it |
| `noise_terrain_settings.gd` | Terrain recipe: noises, curves, lakes, mesas, canyons, climate, overrides, and the `tree_moisture()` / `ground_extra()` / `ground_colour()` hooks. | Cell overrides; used by the terrain |
| `noise_terrain_cell_override.gd` | Data for one cell replaced by, or added to from, a height map. | Listed in the settings |
| `noise_terrain_fields.gd` | Farm fields: layout, border and colour settings, and building the hedges and walls (`build_edges()`). | Terrain (`fields`), `field_cover()` in the settings; mirrors `fields.gdshaderinc` |
| `noise_terrain_tree.gd` | One more kind of tree to mix in: model, share, height. | Listed in the terrain's `tree_mix` |
| `noise_terrain_sky.gd` | Cloud settings and cloud shadows. Tells the terrain how far the sun's shadows reach. | Terrain, sun, WorldEnvironment |

**`impostor/`** (distant trees)

- `impostor_test_trees.gd` (`ImpostorTestTrees`): palm, broadleaf, tall pine, tall broadleaf, small tree and shrub, and loading your
  own tree. It also reads a tree's colours for the ground (`ground_colours()`). The terrain uses it too, not only the lab. The conifer is in `noise_terrain.gd`.
- `tree_impostor_baker.gd` renders a tree from many views and fits the cards; it uses the
  `impostor_normal_bake*` shaders for the normal map.
  `_add_mipmaps()` makes the smaller copies of its atlases with `impostor_mips.gdshader`, averaging light and not sRGB.
- `tree_sun_shade.gd` (`TreeSunShade`) works out with rays how a tree shades itself, as three numbers for each point; the baker draws them
  into an atlas with the `impostor_sun_bake*` shaders.
- `tree_noise.gdshaderinc`: Perlin noise for the patches of colour across the woods (`tree_patch()` in `tree_fade.gdshaderinc`).
- `tree_impostor.gd` is the baked result: it makes the card mesh and fills in the material.
- `tree_bake_cache.gd` (`TreeBakeCache`) keeps baked cards and impostors in `user://noise_terrain_cache`, filed under a hash of the tree and
  the bake settings. Raise its `VERSION` after changing how trees are baked.
- `tree_impostor.gdshaderinc` is the matching shader code, included by `shaders/tree_impostor.gdshader`
  and the lab shaders.
- Lab and benchmark only: `impostor_forest.gd` (test forest, fragment counts), `impostor_quality.gd`
  (compares with the real mesh) and the `impostor_lab*` shaders.

**`surface/`** (detailed ground surfaces; the plan is [planTextures.md](planTextures.md))

Used by `NoiseTerrain` when its `surface` is set (`_start_surface()`, `_update_surface()`, `set_surface()`), and by the test scene. In
`terrain.gdshader` it is the `SURFACE_DETAIL` parts, which `_ground_shader()` compiles in only then.

- `noise_terrain_surface.gd` (`NoiseTerrainSurface`): the settings: list of layers, how they mix, and the patch noise.
- `noise_terrain_surface_layer.gd` (`NoiseTerrainSurfaceLayer`): one surface: noise recipe, size, bumps, colours, where it goes.
- `surface_library.gd` (`SurfaceLibrary`): draws the noise-made layers into two texture arrays, and keeps them on disk
  through `TreeBakeCache`. Uses `surface_noise.gdshader` (the recipes) and `surface_pack.gdshader` (slopes, colours, gaps). Raise its
  `VERSION` after changing either shader.
- `surface_baker.gd` (`SurfaceBaker`): draws ground tiles into two atlases with `surface_bake.gdshader`, which mixes the layers, makes their edges ragged and hides
  the repeats of their textures (`break_up` on a layer).
- `surface_fields.gd` (`SurfaceFields`): what the ground is like under a tile (patch noise, height, steepness, moisture), from the
  terrain settings, on worker threads. For the coarsest pages also the shape of the land, which `surface_pages.gd` needs on hills.
- `surface_pages.gd` (`SurfacePages`): decides which tiles exist: what the camera needs, which slot each gets, which one is dropped, and the
  lookup. Plain logic without drawing.
- `surface_stream.gd` (`SurfaceStream`): runs all of the above round a camera, a few tiles a frame, and hands the result to materials. Start here.
- `surface_lookup.gdshaderinc`: what a ground shader includes to read the tiles (`surface_sample()`).
- `surface_debug.gd` (`SurfaceDebug`) with `surface_debug.gdshader`: three debug pictures: tiles from above, the atlas, the lookup.

**`shaders/`**

- `terrain` (ground colours, edge stitching, cloud shadows), `water`, `sky_clouds`.
- `tree` (models up close), `tree_billboard` (flat card), `tree_impostor` (impostor card).
- `colour.gdshaderinc`: makes colours come out the same in Compatibility as in Forward+. Every shader here that sets `ALBEDO` from a
  `source_color` goes through it.
- `wet.gdshaderinc`: ground that rain makes wet, for `terrain`: where it rains, drying trails, puddles. Fed by `NoiseTerrain.set_rain()`.
- `clouds.gdshaderinc`: cloud noise shared by `sky_clouds` and `terrain`.
- `tree_fade.gdshaderinc`: distance fades, shared by the trees and `terrain`, the shade on the ground under trees (`tree_shade()`), and the
  fake shadows past the real ones (`tree_cast_light()`, `tree_sun_light()`). Mirrored by
  `NoiseTerrain.tree_weights()`; keep the two in step.
- `tree_fresh.gdshaderinc`: fade-in of late trees, from instance uniforms, and trees riding on ground that is easing.
- `fields.gdshaderinc`: colours of farm fields and their borders, for `terrain` or a shader of your own. The same layout as
  `noise_terrain_fields.gd`; keep the two in step. `field_edge`: the hedges and walls.
- `cell_ease.gdshaderinc`: how far a cell has eased from one shape to another, shared by `terrain` and the trees.

## `addons/SunshineAtmosphere/` (optional sky, Forward+ only)

A copy of the folder in [SDFSunshine](https://github.com/JyveAFK/SDFSunshine): make changes there, then copy it again. The terrain does not use it, only the demo (`demo/atmosphere.gd`).

- `SunshineAtmosphere.gd`: a `CompositorEffect` that draws a sky, sun and distance haze, colours the sun's light and replaces the environment's sky.
- `SunshineAtmosphere.glsl`: all its shaders. `LICENSE.txt` must stay with them.

## `addons/web_atmosphere/` (optional sky, any renderer)

The look of SunshineAtmosphere without compute shaders, for the web and phones. The terrain does not use it, only the demo (`demo/atmosphere.gd`).

- `web_atmosphere.gd` (`WebAtmosphere`): the node: settings, the two small tables of the air (worked out in GDScript when the air changes), the sunlight's colour, and its sky in place of the Environment's.
- `web_air.gdshaderinc`: the air along a ray, shared by the rest. `web_sky.gdshader`: sky and sun, also for reflections.
- `web_haze.gdshaderinc`: the haze up to a distance, the glow's shadows, and undoing the tonemapper. `web_haze.gdshader` lays it over solid things (with care at anti-aliased edges), `web_haze_water.gdshader` over level water.

## `addons/SunshineSDF/` (optional clouds, Forward+ only)

A copy of the folder in [SDFSunshine](https://github.com/JyveAFK/SDFSunshine), whose CODEMAP.md explains its files, with two small changes listed in HANDOFF.md ("SDF clouds in the demo").
Only the demo uses it (`demo/sdf_clouds.gd`), and loads it when first turned on. `SunshineSDF.gd` is the effect, `SunshineSDFDriver.gd` the node that feeds it.

## `addons/noisy_water/` (optional water, any renderer)

An unchanged copy of the folder in [NoisyWater](https://github.com/JyveAFK/NoisyWater), whose CODEMAP.md explains its files: make changes there, then copy it again.
The terrain does not need it. `noisy_water.gd` (`NoisyWater`) finds the terrain, hides its own water while it is visible, and reads `settings.sea_level`, `settings.tide`,
`get_height()`, `get_origin()`, `origin_shifted`, `start_stage` and `_water_node`: keep those names.

## `web_clouds/` and `web_shared/` (optional clouds, any renderer)

A copy of the two folders in [WebSDFCloud](https://github.com/JyveAFK/WebSDFCloud), whose CODEMAP.md explains their files, with a few changes listed in HANDOFF.md ("Web clouds in the demo").
They stand at the top of the project because their shaders are loaded by that path. Only the demo uses them (`demo/web_clouds.gd`). `WebCloudRenderer.gd` is the node. `shaders/web_cloud_resolve.gdshader` is only here: it puts the picture together when a quarter is drawn each frame (`bolSpread`, web builds and phones).

## `demo/`

- `demo.tscn` (the main scene) and `terrain_settings.tres` are generated by `tools/build_demo.gd`:
  edit that, not the files. The scene uses `fly_camera.gd` and `hud.gd` (T: detailed ground, M: mesas, C: canyons, H: atmosphere, V: SDF clouds, B: web clouds, R: rain, K: storms, N: NoisyWater or the terrain's own water, F3: hide the text, L: about page).
- `touch_controls.gd` (`DemoTouchControls`): stick and buttons for phones and tablets; it moves `fly_camera.gd` and calls `press()` in `hud.gd`.
- `about_page.gd` (`DemoAboutPage`): the about page: license, credits, and the licenses of Godot and its parts, which Godot lists itself.
  `about_text.gd` (`DemoAboutText`) holds copies of `LICENSE`, `CREDITS.md` and SunshineAtmosphere's license for it, as an exported game has none of these files: change both together.
- `atmosphere.gd` (`DemoAtmosphere`): H: puts the atmosphere in place of the painted sky, fog and clouds, and back: SunshineAtmosphere in Forward+, WebAtmosphere elsewhere. Its look is set on the node; `build_demo.gd` keeps those values.
- `sdf_clouds.gd` (`DemoSdfClouds`) and `sdf_clouds.tscn`: V: puts the SDF clouds in place of the painted ones, and back. With H on too they draw the atmosphere themselves, with the look of its node. Their look and quality are in the scene.
- `web_clouds.gd` (`DemoWebClouds`) and `web_clouds.tscn`: B: puts the web clouds in place of the painted ones, and back. Also their rain (R) and storms (K), which make the land wet. Their look and quality are in the scene. `hud.gd` sees to it that only one of V and B is on.
- `loading_cover.gd` (`DemoLoadingCover`): Compatibility only: hides the scene until the land is built and frames are steady.
- `terrain_surfaces.tres`: the detailed ground that T turns on in the demo: which surfaces there are and where they go.
- `impostor_lab.tscn` with `impostor_lab.gd` and `impostor_heat.gdshader`: compare impostor settings.
- `surface_test.tscn` with `surface_test.gd`, `surface_test.gdshader` and `surface_test_layers.tres`: the ground surfaces on endless flat
  ground under a low sun, with tiles that follow the camera. Its keys, timings and debug pictures are on screen (F3).

## `tools/` (run with `godot --path . -s`; options are at the top of each file)

| File | Checks |
| --- | --- |
| `stream_test.gd` | Holes, double draws, floating origin |
| `frame_rate_test.gd` | `target_fps`: the pacer's rules, and late frames with it off and on |
| `cache_test.gd` | Cells kept and reused, memory limit |
| `kept_cells_test.gd` | The same land loaded again from `kept_cells`: nothing built, same ground, no pieces missing, shadows of another sun |
| `standin_test.gd` | Coarse cells shown while finer ones build |
| `view_priority_test.gd` | Cells ahead are built first |
| `tree_wait_test.gd` | Trees near you show early while new land is built, with none missing or drawn twice meanwhile |
| `about_test.gd` | The about page: same texts as `LICENSE` and `CREDITS.md`, every part of Godot listed, keys and touch (headless) |
| `cover_check.gd` | Not a test: finds land drawn twice or not at all, for the tests that need it |
| `seam_test.gd` | Cracks between detail levels, once all is built |
| `swap_test.gd` | Ground jumps, cracks and holes while cells swap, INSTANT against EASE, then all three styles with cells arriving late. `--only=EASE` for one part |
| `tree_pop_test.gd`, `tree_subset_test.gd`, `tree_coverage.gd` | Popping, same trees at every level, density |
| `tree_ground_test.gd` | Hedgerows from `tree_moisture()`, ground colours read from trees, shade under trees, long shadows, how trees shade themselves |
| `tree_mix_test.gd` | Mixed kinds of tree: shares, heights, the same kind at every level, and trees placed by hand |
| `bake_cache_test.gd` | Baked trees kept on disk: loaded exactly as baked, baked again after any change (needs a display) |
| `impostor_mips_test.gd` | Small impostors keep the tree's colour and normals up to their edges (needs a display; run it in Compatibility too) |
| `no_threads_test.gd` | Building without threads: cells made in steps are the same, and keep to their time (headless) |
| `field_test.gd` | Fields: hedges and walls neither lost nor doubled between cells, on the ground, only where wanted |
| `mesa_test.gd` | Mesas: off means no change, only in dry land, steps without breaks, squares split the other way (headless) |
| `water_test.gd` | NoisyWater on the demo's terrain: which water shows, N, sea level and tide, depths, origin shifts (headless) |
| `web_clouds_test.gd` | The web clouds: B, a restart, origin shifts; rain (R), wet ground and drying, storms (K) (headless) |
| `web_atmosphere_test.gd` | The web's atmosphere: H, sky, fog and sunlight given back, a restart, sound tables, and no script of a web build naming a class it lacks (headless, with `--rendering-method gl_compatibility`) |
| `canyon_test.gd` | Canyons: off means no change, only lower dry land, dry floors, no breaks, long enough to follow (headless) |
| `surface_pages_test.gd` | Ground tiles: no holes in flight, right lookup, nothing baked twice or moved by an origin shift (headless) |
| `surface_terrain_test.gd` | Detailed ground on hills: tiles know the land, the tiles that are seen get asked for, no holes in flight (headless) |
| `surface_bake_test.gd` | Ground surfaces: values baked unchanged, tiles meeting, recipes repeating, bumps the right way up (needs a display) |
| `impostor_bench.gd`, `impostor_lab_shots.gd`, `surface_shots.gd`, `screenshot.gd` | Shading cost, lab shots, surface shots, demo shots (need a display) |

Only `about_test.gd`, `water_test.gd`, `web_clouds_test.gd`, `web_atmosphere_test.gd`, `no_threads_test.gd`, `mesa_test.gd`, `canyon_test.gd`, `kept_cells_test.gd`, `bake_cache_test.gd`, `impostor_mips_test.gd`, `surface_bake_test.gd`, `surface_pages_test.gd`, `surface_terrain_test.gd`, `field_test.gd`, `tree_mix_test.gd`, `tree_wait_test.gd`, `view_priority_test.gd`, `tree_ground_test.gd`, `swap_test.gd` and `frame_rate_test.gd` fail with an exit code; for the rest, read the printed result.

## Using it in another project

Copy `addons/noise_terrain/` to the same path (shaders are loaded by full `res://` path). There is
no plugin to enable. Add a `NoiseTerrain` node; settings and materials get defaults if empty. For
clouds, also add `NoiseTerrainSky` and give your Sky a material using `sky_clouds.gdshader`.
Not every global class carries the addon's name (`TreeImpostor`, `ImpostorForest` and so on), so
check for clashes.

[FloatingIslands](https://github.com/JyveAFK/FloatingIslands) holds renamed copies of the impostor
files and tree shaders, and an adapted copy of the streaming code, so a fix here often belongs
there too.

## Where to start for common jobs

- **Hills, lakes, climate, your own world shape:** `noise_terrain_settings.gd` (subclass it).
- **Mesas and canyons:** `_raise_mesa()`, `_cut_canyon()` and `_step_height()` in `noise_terrain_settings.gd`; how cells split their squares on cliffs: `_turned()` and
  `_turn_squares()` in `noise_terrain.gd`; then `mesa_test.gd`, `canyon_test.gd`, and `seam_test.gd` and `swap_test.gd` with `-- --mesas --canyons`.
- **Holes, pop-in, build order, memory:** `_select()`, `_resolve()`, `_plan()`, `_sort_queue()` and
  `_trim_cache()` in `noise_terrain.gd`, then `stream_test.gd`, `tree_wait_test.gd` and `cache_test.gd`.
- **Judder while cells load:** `noise_terrain_pacer.gd`, `_pace()`, `_start_jobs()` and `_collect()` in
  `noise_terrain.gd`, then `frame_rate_test.gd`.
- **Web and Compatibility:** colours in `colour.gdshaderinc` and `noise_terrain_sky.gd` (sun shadows), freezes in `noise_terrain_warmup.gd`, no threads in
  `_start_jobs()` and `_pause_build()`, then `no_threads_test.gd`.
- **Cracks between cells:** `_build()`, `_update_edge_drops()` and `terrain.gdshader`, then `seam_test.gd` and `swap_test.gd`.
- **Ground popping when detail changes:** `noise_terrain_swap.gd` and `_coarser_shapes()` in `noise_terrain.gd`, then `swap_test.gd`.
- **Tree placement:** `_build()`. **Kinds of tree:** `_list_tree_kinds()` and `_tree_kind_at()`; `plant_trees()` for trees a game places
  itself; then `tree_mix_test.gd`. **Tree fades:** `_setup_tree_fades()` and `tree_fade.gdshaderinc`, then
  the tree tests.
- **How trees are baked:** `tree_impostor_baker.gd`, `_render_tree_card()`; raise `VERSION` in `tree_bake_cache.gd`, then `bake_cache_test.gd` and `impostor_mips_test.gd`.
- **Ground colour under trees:** `ground_colours()` in `impostor_test_trees.gd`. **Shade under trees:** `_shade_ground()` and
  `set_tree_shadow_range()` in `noise_terrain.gd`, `tree_shade()` in `tree_fade.gdshaderinc`, then `tree_ground_test.gd`.
- **Fake shadows of far trees:** on the ground `_cast_shadow()`, `set_tree_sun()` and `_check_sun()` in `noise_terrain.gd`; on the trees
  `tree_sun_shade.gd`; how both show in `tree_fade.gdshaderinc`. Then `tree_ground_test.gd` and `bake_cache_test.gd`.
- **Ground look, and the terrain's own water:** `terrain.gdshader`, `water.gdshader`, `_make_materials()`.
- **The demo's water:** the settings on its `NoisyWater` node, set in `tools/build_demo.gd`; the water itself in the NoisyWater repo. Then `water_test.gd`.
- **Fields, hedgerows, stone walls:** the `fields` resource (`noise_terrain_fields.gd`), `field_cover()` in
  `noise_terrain_settings.gd` for where they are, `fields.gdshaderinc` for the ground, then `field_test.gd`.
- **Look of rock, gravel, slabs, fine rock and grass:** the recipes in `surface_noise.gdshader` (raise `VERSION` in `surface_library.gd`), the colours in
  `get_gradient()`, sizes and placement in `demo/terrain_surfaces.tres` (the demo) and `demo/surface_test_layers.tres` (the test scene); then `surface_shots.gd` and `surface_bake_test.gd`.
- **Something made by others comes in (texture, model, font, code):** `CREDITS.md` and `demo/about_text.gd`, then `about_test.gd`.
- **The atmosphere:** `demo/atmosphere.gd`; pictures with `screenshot.gd -- --atmosphere --sun=5`, and with `--rendering-method gl_compatibility` for the web's. Then `web_atmosphere_test.gd`.
- **The SDF clouds:** `demo/sdf_clouds.tscn` for the look, `demo/sdf_clouds.gd` for turning them on; pictures with `screenshot.gd -- --sdf-clouds`.
- **The web clouds:** `demo/web_clouds.tscn` for the look, `demo/web_clouds.gd` for height, phones and turning them on; pictures with `screenshot.gd -- --web-clouds`. Then `web_clouds_test.gd`.
- **Rain, wet ground, storms:** `next_rain()`, `next_storm()` and `_wet_land()` in `demo/web_clouds.gd`, the look of wet ground in `wet.gdshaderinc` and `terrain.gdshader`, `set_rain()` in
  `noise_terrain.gd`; pictures with `screenshot.gd -- --rain=3`. The rain itself is in WebSDFCloud. Then `web_clouds_test.gd`.
- **Clouds:** `noise_terrain_sky.gd` and `clouds.gdshaderinc`.
- **Loading screens:** `stage_started` and `is_ready_around()` in `noise_terrain.gd`.
