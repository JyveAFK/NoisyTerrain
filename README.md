# NoiseTerrain (stage 1)

Endless noise terrain for Godot 4 with lakes, trees and a fast cloud ceiling.
Open the project and run `demo/demo.tscn`. Right mouse (or Tab) to look, WASD to fly,
Q/E down/up, Shift for speed, mouse wheel to change speed. L shows the licenses and credits.

Made for Godot 4.8 (Forward+). Everything is GDScript and shaders.

## The pieces

| Node / resource | What it does |
| --- | --- |
| `NoiseTerrain` | Streams the ground in cells around a target, on worker threads. Adds water and trees. |
| `NoiseTerrainSettings` | The terrain recipe: seed, noises, curves, lakes, climate, cell overrides. |
| `NoiseTerrainCellOverride` | Drops a height-map texture (or its own unique noise) into one cell. |
| `NoiseTerrainTree` | One more kind of tree to mix into the woods. Optional. |
| `NoiseTerrainFields` | Farm fields on the ground, with hedgerows and stone walls on some borders. Optional. |
| `NoiseTerrainSky` | Cloud controls (height, on/off, coverage...) and the cloud shadows on the ground. Points at your `WorldEnvironment`; it never creates or changes the Environment. |

## How the height is made (`NoiseTerrainSettings`)

1. **Biome noise** (very large) is read through two curves: `height_curve` gives the base
   land height (below 0 is sea), `roughness_curve` says how hilly that biome is.
2. **Detail noise** adds hills and ridged mountains, scaled by the roughness. Dunes appear in dry areas.
3. **Lake noise** is read through `lake_curve`, which sinks low ground under the water line.
   Edit that curve to make lakes rarer, commoner, or steeper-sided.
4. **Moisture noise** picks desert, grass or forest. Height picks the tree line and snow line.
5. **Mesas** (off by default) raise flat-topped hills with stepped cliffs, see below.
6. **Canyons** (off by default) wind through dry land, see below.
7. **Cell overrides** replace (or add to) chosen cells, blended at the edges so there is no seam.

Every height comes only from world position and the seed, so the same seed always gives the same world.

### Mesas

Set `mesa_strength` above 0 (1 = full height) for flat-topped hills with stepped cliffs in dry land. At 0 the land is
exactly as without them. In the demo, M turns them on and off.

- `mesa_scale` (2600 m): from one mesa to the next. `mesa_height` (260 m): how far the tallest rise.
- `mesa_step` (85 m): from one flat step to the next, on average. The layers are not all equally thick.
- They keep away from lakes, the sea, wet land and high mountains, and have no dunes on them.
- Cells also split their squares along the better diagonal then, so that far cliffs don't look like a saw. Cells take
  about 3 ms longer to build, the same for canyons (10 ms instead of 7 without trees, on a slow machine). Land of your own with long cliffs can ask for this with `has_cliffs()`.
- With `swap_style` EASE, ground near cliffs can still make a small jump (up to about 0.4 m) at the end of an ease.

### Canyons

Set `canyon_strength` above 0 (1 = full depth) for winding canyons in dry land, with or without mesas. In the demo, C turns
them on and off. Their walls have the same rock layers as the mesas (`mesa_step`), and their floors are dry.

- `canyon_scale` (5000 m): how wide the bends are, and with them how far apart the canyons.
- `canyon_width` (110 m): across the floor. The walls add to it, so deep canyons are wider at the top.
- `canyon_depth` (180 m): how far the floor lies below the general level of the land, but never below the water. So they are shallow
  on low plains, and much deeper where they cut through mesas and hills.

Hooks for a subclass of `NoiseTerrainSettings` (a game's own world shape), besides
`_noise_height()` and `moisture()`:

- **`tree_moisture(x, z)`**: the moisture trees are placed with (same as `moisture()` unless
  overridden). Lets trees grow where the ground colour should not say forest, such as
  hedgerows a custom terrain shader draws itself. Overriding it makes cells slower to build
  (about 3 to 5 ms each), because dry squares can no longer be skipped early.
- **`field_cover(x, z, h, normal_y)`**: where farm fields are, see [Fields](#fields-hedgerows-and-stone-walls).
- **`ground_extra(x, z)`**: a spare 0 to 1 value stored per terrain vertex in `COLOR.b` (0 by
  default) for a custom terrain shader to read.
- **`ground_colour(x, z, h, normal_y, with_fields)`**: all that `COLOR` holds at once. It calls the ones above, so there is
  no need to override it. But if yours work out the same things (how far it is to a road, say), a version that does each
  only once builds cells quicker. It must give the same numbers as they do.

## How the cells work (`NoiseTerrain`)

- The world is a grid of big cells (`cell_size`, 4096 m). A cell splits into four as you get
  near, up to `max_lod` times (smallest 128 m). Every cell has the same triangle count.
- Old cells stay until their replacements are built, so there are no holes or double draws. A big
  cell without trees gives way piece by piece, down to a sixteenth of its width, so what is ready near
  you shows at once. A cell with trees goes all at once.
- Big cells are always built first as a safety net. If you outrun the builders you see
  coarse ground, never a gap.
- Edges are stitched: where a cell meets a coarser one, the terrain shader bends its edge points onto the coarser cell's edge (per-cell `edge_drop`, up to 8 levels, for each eighth of an edge), so no cracks open. Skirts stay underneath as a safety net. `tools/seam_test.gd` measures it.
- A floating origin re-centres the world every `shift_distance` metres. Connect to
  `origin_shifted(offset)` to move your own nodes. `get_height(x, z)` gives ground height.
- Progress is printed to the console (stage, cells done / total, per cent) and sent on the
  `progress(done, total)` signal, which the demo HUD shows.
- `stage_started(step, total, title)` is sent as each start-up stage begins (preparing the
  terrain, preparing the trees, building the world), and a frame is drawn after each, so a
  loading screen can say what it is doing. `start_stage` / `start_stage_title` hold the
  current one for a screen that connects late.
- `is_ready_around(radius, ahead_radius)` says when a loading screen can come down: no
  holes anywhere in view, full detail within `radius` metres of the target, and within
  `ahead_radius` metres in front of the camera, all of it actually shown (not only built).
  It doesn't wait for far cells or the ones behind.

## Swapping cells smoothly

`swap_style` picks how new ground takes over when a cell splits or merges, and `swap_seconds` (0.5)
how long it takes. Set them before the terrain starts.

- `INSTANT` (default): in one step.
- `EASE`: the old shape moves into the new one, and shading, forest tint and trees move with it. The
  ground stays solid and each piece is drawn once. Cells take longer to build and hold more data.
- `FADE`: the old ground dissolves into the new pixel by pixel. Both are drawn while it lasts,
  and the terrain shader can discard pixels, which slows all ground drawing a little.

`EASE` needs `cell_resolution` to divide by 16 to ease from up to 4 levels away (48 and 32 do).
`tools/swap_test.gd` checks it.

## What gets built first

The big cells are always built first, as a safety net. After that, cells are built in order
of distance measured in cell widths, with the camera's view counted in: a cell straight ahead
counts as `view_priority` times closer (3 by default), one beside the view at its true
distance, and one behind as `view_priority` times further. The waiting cells are re-ordered
when you move, and when the camera turns more than `view_resort_degrees` (15) even if it stands
still. Set `view_priority` to 1 for distance only. `tools/view_priority_test.gd` checks it: in
the demo world, the ground 500 m ahead now has its finest cell after 164 of 373 cells instead
of 293.

Cells that bring trees come before bare ones, and before cells that only sharpen land where trees
show already. The pieces of a big cell are finished one at a time, as each can only give way once
everything in it is ready.

**Stand-in cells (the area around you first).** Where only much coarser land shows, a layer of
middle-sized stand-ins is built first, `stand_in_levels` levels above the finest (1 by default, 0
turns them off). The ground under and ahead of you then sharpens stand-in by stand-in, nearest
first, and works outwards. `tools/tree_wait_test.gd` checks it: after a jump to new land, all
the land up to 2 km ahead can show its trees with 239 of 376 cells still waiting (it was 113).

## Holding the frame rate

`target_fps` on `NoiseTerrain` (Streaming group: Off, 30 or 60, default 60) keeps building from
causing judder. When frames come late while cells are building, fewer cells are built at once and
finished ones are added less often. When frames are on time again it speeds back up, stopping just
short of the level that caused trouble. At least one builder always runs, so detail keeps coming,
only later. The first big cells are always built at full speed, so the rough outline is not delayed.

- It protects the frame rate, it does not cap it. For a steady 30, set `target_fps` to 30 and
  `Engine.max_fps` to 30.
- If your game misses the target even with no cells building, only frames worse than that count.
- Behind a loading screen, set `target_fps` to 0 to load as fast as possible, then set it back.
- `max_jobs` is still the most cells built at once. The HUD shows the current number and the late
  frames so far (`get_builder_count()`, `get_late_frame_count()`).
- `tools/frame_rate_test.gd` compares late frames with it off and on, beside a pretend busy game.

## Keeping cells (the cache)

Cells you move away from are not thrown away: they are hidden and kept, so coming back shows
them at once instead of rebuilding. Settings on `NoiseTerrain` (Streaming group):

- `keep_distance_factor` (default 3): a kept cell is dropped once you are this many times
  further than where it stops being shown (where its bigger parent takes over). It is a
  multiple, so it scales with every cell size: a 128 m cell is kept to about 1.5 km, a 1 km
  cell to about 12 km.
- `cache_memory_mb` (default 100): limit on kept cells (an estimate of their mesh and tree
  memory). Past it, the furthest are dropped first. Most cells are 0.1-0.2 MB, forested 256 m
  cells up to about 0.5 MB. With the default keep distance the cache settles around
  300 cells / 30 MB on its own, so the limit is a safety net.
- `kept_cells` (from code, off by default): keeps finished cells when the terrain itself goes away, so loading the same
  land again is quick. Make a `NoiseTerrainKeptCells`, hold on to it (in a static variable, say) and give it to each new
  `NoiseTerrain` before it starts. Use a new one when the settings, trees, fields or detail change: that is not checked.
  The first cells built are the ones kept, up to its `max_mb` (100). In memory only.
- `merge_margin` (default 1.15): a cell merges back into its parent only 15% further out
  than it split, so hovering near a boundary does not flicker. Only merging moves (a coarse
  cell is never shown closer than its split distance, which the tree fades rely on).

Kept cells that are wanted again come back without a rebuild, and cells that finish building
after you have moved on are kept rather than thrown away. The HUD shows kept cells, their
memory and cells built so far; `get_cached_count()`, `get_cache_mb()` and `get_build_count()`
give the same.

## Trees

Every tree is a fixed thing in the world. Trees sit on one fine world grid, and a coarser
cell holds a subset of exactly the same trees (same spot, size, turn and tint) as the smaller
cells beneath it, so nothing moves when cells split or merge. Forest cover is tested on the
true ground (moisture, height, slope over about 15 m), not on each cell's mesh, so every
level agrees about where forest is.

All the thinning and swapping happens smoothly in the tree shaders, by distance from the
detail centre, ahead of the cell changes:

- **Density:** all trees close in (about 370 m with the default `tree_detail_boost` of 1);
  each doubling of distance keeps a quarter of them, ramped, and finished before the coarser
  cell that lacks those trees can appear.
- **Fading in and out:** a fading tree starts a little short and in the forest-floor colour,
  so it sits into the ground tint, then darkens to its own colour as it reaches full height.
  A screen-door dissolve covers the first part, while it is still floor-coloured.
- **Models and cards:** close cells hold both; the model dissolves into the card at about
  480 to 650 m.
- **Far edge:** trees fade out by about 3.1 km.
- **Late cells:** if a cell arrives late (very fast flight, slow machine), the trees it adds
  fade in over about 0.35 s instead of appearing at once.

**The ground under the forest.** The terrain shader tints the ground wherever the forest data
puts trees, using the same weighting the trees are placed with: a darker forest floor at every
distance (`forest_floor_color` on `NoiseTerrain`, `forest_floor_strength` on the terrain
material), turning to canopy colour (`forest_color`) as the trees thin out with distance. Far
forest is mostly painted on the ground, and trees fading in appear on matching ground.

**Shade under trees.** Real tree shadows are the biggest cost of a forest, so keep the sun's
`directional_shadow_max_distance` short (the demo uses 300 m). Beyond it the ground itself is
darkened round each tree, under models and cards alike. That is worked out as a cell is built, so it
adds no triangles, only a little building time. `NoiseTerrainSky` reads its `sun` every frame, so the
shade fades in exactly where the real shadows fade out, also if you change the distance or turn
shadows off while playing. Without that node, call `set_tree_shadow_range()`. A terrain shader of your
own needs `UV.y` passed to `tree_shade()` from `tree_fade.gdshaderinc`, as `terrain.gdshader` does.

- `tree_shade_strength` (default 0.8; 0 = off), `tree_shade_size` (1.5 = half as wide again as the crown) and
  `tree_shade_distance` (1500 m: faded out by there; further costs more building time).
- `tree_shade_near` (default -1: starts where the sun's shadows end). 0 keeps the shade everywhere, with real
  shadows on top, so it is darker close by; any other number is the metres from which it shows. It changes the
  look, not the speed.
- `tree_shadows` (default on): whether tree models cast real shadows at all.

**Fake shadows far away.** Real shadows are costly, so they end after 100 m or so. Two cheap stand-ins take over there, both
off by default. They need a `NoiseTerrainSky` with its `sun` set (or call `set_tree_sun()` yourself), and with the sun's
shadows switched off they show from right up close.

- `tree_cast_strength` (0 = off, 1 = as dark as a real shadow): long shadows on the ground, away from the sun and longer as it
  sinks, at most `tree_cast_longest` tree heights (5). They are part of the ground, so nothing more is drawn; building a cell takes
  about 3% (sun high) to 12% (sun low) longer. When the sun has moved 3 degrees, the cells are built again in the background.
  They fall on the terrain only, not on your own roads or houses, and trees from `plant_trees()` have none.
- `tree_sun_shade` (set before the start): how each tree shades itself, baked once for every place of the sun (`TreeSunShade`), for
  models past the real shadows and for impostors. `tree_sun_shade_strength` can change while running. Costs a third atlas and
  three more texture reads on impostors.

A terrain shader of your own needs `UV2.x` passed to `tree_cast_light()` from `tree_fade.gdshaderinc`, and the answer
multiplied into its sunlight, as `terrain.gdshader` does.

Settings on `NoiseTerrain`:

- `tree_grid` (default 32): base density. Lower it to build cells faster.
- `tree_detail_boost` (default 1): mid-distance cells hold the trees of the next finer level,
  so thinning happens twice as far out. About 4x the trees in mid-range cells; 0 is cheaper.
  The LIGHT profile uses 0.
- `tree_grow_rate` (default 0.25): how much distant trees grow to make up for being fewer.
- `tree_variety` (default 1): how much trees differ in colour, near and far alike. 0 = only a little lighter or
  darker; 1 = from dark to light and from yellowish to bluish green.
- **Trial:** `tree_patches` (default 0 = off) and `tree_patch_size` (default 250 m): broad patches of darker, lighter, yellower and bluer
  trees across the woods, the same on models and impostors, your own `tree_mesh` included. Try 0.3 to 0.5 for a slight shift. A tree shader
  of your own has to multiply its colour by `tree_patch()` too (see `tint` in `shaders/tree.gdshader`), or only its impostors change.
- `forest_floor_color`: ground under trees, and the colour fading trees start from. Left fully
  transparent (the default), it is read from the tree in use, your own `tree_mesh` included:
  darker green under green trees, brown soil under bare or brown ones. The distant canopy colour
  follows too, unless your terrain material sets `forest_color`. A tree with its own fading
  shader can't be read and gets a plain dark green. Set a solid colour to choose your own.

The console prints the fade distances at start-up. They are worked out from `cell_size`,
`max_lod`, `lod_distance` and `tree_detail_boost`, so they stay in step if you change those.
**Which tree, and how it is drawn.** `tree_preset` picks the built-in tree (conifer, palm,
broadleaf, tall pine) when `tree_mesh` is empty. `tree_draw` picks how trees are drawn:
`MODELS_THEN_CARDS` (default: models up close, cards further out, where the cards are the
impostors set in the Tree impostors group, or the flat card when that is `OFF`), `MODELS_ONLY`
(models at every distance; costly far out) or `CARDS_ONLY` (cards everywhere, even up close).
With the default distances the cards only take over beyond about 500 m, so to see the
impostors close up, use `CARDS_ONLY`.

**Your own tree model.** Set `tree_mesh` (about 1 unit tall, base at the origin; any mesh,
including a PrimitiveMesh such as a few-sided SphereMesh hemisphere). Its materials are kept:
each surface's StandardMaterial3D colour, texture, vertex-colour setting, roughness, UV scale
and alpha scissor are copied into the fading tree shader, so it fades like the built-in tree.
A surface with your own ShaderMaterial is used as it is if that shader includes
`tree_fade.gdshaderinc` and `tree_fresh.gdshaderinc` (see `shaders/tree.gdshader`); other
shader materials fall back to vertex colours, with a warning.

**Distant cards are baked from the model** at start-up (`bake_tree_cards`, on by default): a
side view with flat lighting, so the cards carry its plain colours and get lit in the scene.
Without a display (headless) the drawn conifer shape is used. The console says which.

## Mixed kinds of tree

Put `NoiseTerrainTree` resources in `tree_mix` on `NoiseTerrain` to grow more than one kind in the same woods, such as
tall trees, small trees and shrubs. Empty (the default) = one kind, and nothing changes. Set it before the terrain starts.

- Each has a `preset` or a `mesh` of your own, a `height`, and a `share` of all trees. The terrain's own tree is the rest.
- There are as many trees as before, on the same spots, so small kinds make a wood look lighter.
- New built-in trees: `TALL_BROADLEAF` (long bare trunk, about 300 triangles), `SMALL_TREE` (200) and `SHRUB` (140).
- **Cost:** each kind bakes its own cards at start-up, and adds one or two draws to every cell with trees. Turn off a small
  kind's `shadows` to save some.
- Ground colours under the trees come from the terrain's own tree.

**Trees you place yourself**, such as an avenue along a road: `plant_trees(kind, places, ranks)` gives a node with them, drawn
and thinned out like the rest. They may lean. Kind 0 is the terrain's own tree, then those in `tree_mix`. Move the node
when `origin_shifted` fires. No shade is painted under them.

## Detailed ground

Put a `NoiseTerrainSurface` resource in `surface` on `NoiseTerrain` for loose rock, gravel, stone slabs, fine rock and grass close by, with bumps
that catch the sun. Empty (the default) = off: the ground is as before, and it costs nothing. To try it, press T in the demo, or
put `demo/terrain_surfaces.tres` in the slot. While running, change it with `set_surface()`.

- **`layers`**: the surfaces, up to 8. Each has its recipe, size, bumps and colours, `own_colour` (0 = the grass or sand under it
  shows through, 1 = its own colour only), and where it goes: limits for patch noise, height (m), steepness (degrees) and moisture.
  Where no layer goes, you see the terrain's own ground.
- **`edge_wander`**: how ragged the edges of a surface are (0 = smooth outlines).
- **`reach`**: how far it goes before it has faded out (m).
- **`atlas_slots`** and **`half_float`**: memory. 32 x 32 tiles (the default) take 545 MB and hold a full turn on the spot, so nothing is
  made again when you turn back. 24 x 24 takes 306 MB and 16 x 16 136 MB. The LIGHT profile uses 15 x 15 at most. `half_float` doubles that for finer steps.
- **`tiles_per_frame`** and **`slant_samples`**: work per frame, for making tiles and for drawing.
- **`debug_view`**: colours for the levels of detail, or red where a coarser tile stands in.

The surfaces are made of noise when the game starts, and kept on disk after that. Tiles are made as the camera needs them, after the cells,
and fewer at a time while frames come late (`target_fps`). Farm fields, beaches, snow and the shade under trees go on top. With a
`terrain_material` of your own, include `surface_lookup.gdshaderinc` and call `surface_sample()`, as `terrain.gdshader` does.
It needs a display.

## Fields, hedgerows and stone walls

Put a `NoiseTerrainFields` resource in `fields` on `NoiseTerrain` for a patchwork of farm fields. Empty (the
default) = no fields, and nothing else changes. Set it before the terrain starts.

- **Plain borders:** `border_width` (1.5 m) and `border_strength` (0.35; 0 = no line, 1 = fully `border_color`).
- **Colours:** `color_a` to `color_b`, `crop_color` on `crop_share` of the fields. `color_blend` (3 m) is how gently
  one field's colour runs into the next.
- **Hedgerows and walls:** `hedge_chance` (0.2) and `wall_chance` (0.1) are the shares of borders that have one; 0
  turns them off. Each has a height, width and colour. They are models out to `model_distance` (750 m), then a line
  on the ground. They have no collision.
- **Layout:** `size`, `turn_degrees` and `wander` (how far borders stray from straight).

**Where fields are** is up to `field_cover()` in the settings: by default low, gentle grassland. Override it to keep
hedges off your roads. Hedges and walls stand where it is over 0.5.

**With a terrain shader of your own**, include `fields.gdshaderinc` and mix in what `field_look(world_xz)` returns, as
`terrain.gdshader` does. World position is `world_pos.xz + world_origin`. `COLOR.a` holds `field_cover()`. If your shader
has a field pattern of its own, take it out, or the hedges will not stand on its borders.

`tools/field_test.gd` checks them, and `tools/screenshot.gd -- --fields` shows them in the demo world.

## Tree impostors

Distant trees can be octahedral impostors instead of one flat side-view card. At start-up the
tree model is rendered from `impostor_views` x `impostor_views` directions over the upper
hemisphere into one atlas (8 x 8 = 64 views about 18 degrees apart by default). Each tree turns
with its own rotation and shows the nearest views, blended, so it looks right from above as
well as from the side. The card is cut to the silhouette of the view being shown, which is where
the speed comes from: most of a plain card is empty, and empty pixels still run the shader.

Settings on `NoiseTerrain` (Tree impostors group):

- `impostor_layout`: `OFF` (the old flat card), `FULL_QUAD`, `TIGHT_QUAD`, `BANDS` (default) or
  `TRIANGLES`.
- `impostor_views` (4 to 16), `impostor_tile_size` (pixels per view).
- `impostor_slices` for bands, `impostor_triangles` for triangles (1 suits cone-shaped trees).
- `impostor_collapse_empty`: bands with nothing in them in a view take no space. They become
  zero-area triangles, which the GPU drops before shading.
- `impostor_blend`: blend the three nearest views (smooth turning, three texture reads).
- `impostor_normal_map`: bake a normal map with the impostor so distant trees are lit leaf by leaf like the models, not as one flat card (on by default; doubles the atlas memory and adds three texture reads). The lab has the same toggle.

The bake needs a display (about 1 to 3 s); headless runs keep the flat card.

**Bakes are kept on disk** (`cache_tree_bakes`, on by default) in `user://noise_terrain_cache`, so the next start loads them
instead. A tree is baked again by itself when its model, materials, textures or bake settings change, or the renderer or
Godot version does. The oldest files go once they pass 100 MB, and the folder is safe to delete. A tree with a shader of
your own is baked at every start, because changes to it can't all be seen.

`get_tree_impostor()` returns the baked `TreeImpostor`.

**Impostor lab** (`demo/impostor_lab.tscn`): load a tree (presets, a mesh resource, or any
.glb / .gltf), bake it with different settings and compare. It shows the real mesh beside the
impostor with its card outline, the atlas with every view's card, and the shading cost of each
layout by tree size on screen. It also compares against the real tree, sweeps views per axis
from 4 to 16, and has a forest tab with an overdraw heat map, fragment counts and GPU time per
layout, and an option to drop the bottom bands of trees inside the forest. Outlines and overdraw
counts need Forward+.

## Clouds

One flat layer drawn in the sky shader: about 16 steps through 2D noise, no 3D textures,
no compositor pass, no baking. The same noise is read by the terrain shader for cloud shadows.
It is a ceiling: you cannot fly through it (it fades out as you reach the base).

The demo's `WorldEnvironment` node sits at the scene root with its Environment saved in the
scene: edit fog, tonemap, glow and so on there. The sky colours are on its sky material
(Environment > Sky > Sky Material). `NoiseTerrainSky.world_environment` points at that node
and only sets the cloud values on the sky material. `cloud_height` sets the height of the
cloud bases; untick `clouds_enabled` to remove the clouds and their shadows. To use the
clouds in your own scene, give your Sky a ShaderMaterial with `shaders/sky_clouds.gdshader`.

## Sunshine atmosphere (optional)

`addons/SunshineAtmosphere` is a sky, sun and distance haze worked out from the air, from [SDFSunshine](https://github.com/JyveAFK/SDFSunshine).
Press H in the demo to turn it on or off (`demo/atmosphere.gd`; "Air" on a touch screen). Its look is set on the demo's `Atmosphere` node. It needs Forward+: elsewhere the demo uses the web atmosphere below, with the same look. The terrain does not need it.

- In your own scene: add a `Compositor` to the `WorldEnvironment` and a `SunshineAtmosphere` to its effects. It finds the `DirectionalLight3D` itself;
  rotate that to change the time of day. It also colours the light: set `colSunlight` on the effect, not the light's own colour.
- Turn the Environment's fog off with it, or distant land is hazed twice.
- It draws its sky over the cloud ceiling, so the painted clouds do not show (the SDF clouds below do). Untick `clouds_enabled`, or their shadows stay on the ground.
- Water gets no haze, as it is drawn after it. This shows most on far water at sunset.
- Keep its `LICENSE.txt` with it, and show that text in your game.

## Rain and wet ground

`NoiseTerrain.set_rain(map, wetness)` makes the ground wet where it rains: darker, with puddles on the flat, a shine toward the sun, and a drying trail behind weather
that moves on. Call it every frame with a map of the weather; `WebCloudRenderer.get_wet_map()` of [WebSDFCloud](https://github.com/JyveAFK/WebSDFCloud) gives one in the
right form, as `_wet_land()` in `demo/web_clouds.gd` shows. An empty map means dry, and costs nothing.

- **In the demo:** R goes through kinds of rain, K through storms, both with the web clouds.
- **The look:** `wet_darkness` and `puddle_share` on the terrain's material.

## Web atmosphere (optional)

`addons/web_atmosphere` is the same sky, sun and haze for every renderer, made for the web and phones (Compatibility). In the demo H turns it on where SunshineAtmosphere can't run.

- In your own scene: add a `WebAtmosphere` node and set its `sun` and `world_environment`. It has the settings of SunshineAtmosphere. Hide it to turn it off. Never show both at once.
- Turn the Environment's fog off with it, and the painted clouds (`clouds_enabled`), which its sky replaces. The web clouds (B) go with it.
- Level water gets haze too: set `water` and `water_height`. Other see-through things get none.
- The Environment's tonemapper has to be Linear, Reinhard or Filmic in Compatibility, as the haze must undo it there. With ACES or AgX its colours are off.
- On phones, fewer `sky_steps` and `haze_steps` are faster (12 and 5 in the demo).
- Keep its `LICENSE.txt` with it, and show that text in your game.

## SDF clouds (optional)

`addons/SunshineSDF` draws clouds with real depth, which you can fly into and look down on, and can draw their own sky, sun and haze. It is also from
[SDFSunshine](https://github.com/JyveAFK/SDFSunshine). Press V in the demo to turn them on or off (`demo/sdf_clouds.gd`; there is no touch button).
They need Forward+: web builds keep the painted sky and clouds. The terrain does not need them.

- V and H work alone or together. V alone puts the clouds in the painted sky. With both on, the clouds draw the atmosphere themselves (`atmosphere_enabled`), with the look
  set on the `Atmosphere` node: never run both effects at once, or distant land is hazed twice.
- **Look and speed:** open `demo/sdf_clouds.tscn` and click its Clouds Resource. `coverage` is how much cloud there is, the layer's `cloud_floor` and `cloud_ceiling` are
  the heights, and the Quality group (`raymarch_resolution`, `max_steps`, `interlace`) trades looks for speed.
- Their shadows darken the land on screen (`screen_space_shadow_strength`). The sharper kind needs a Godot build with light projectors.
- In your own scene, turn `clouds_enabled` off with them, and the Environment's fog too if they draw the atmosphere. Send `origin_offset` on the driver when the terrain moves the world
  (`origin_shifted`), as the demo does.
- Keep their `LICENSE.txt` files with them, and show that text in your game.

## Web clouds (optional)

`web_clouds/` and `web_shared/` draw clouds with real depth on every renderer, the web and phones included, from
[WebSDFCloud](https://github.com/JyveAFK/WebSDFCloud), where all their settings are explained. Press B in the demo, or Clouds on a touch screen (`demo/web_clouds.gd`).

- B and V take turns, as both are clouds. B works with the atmosphere (H) too, but at sunset the clouds are then brighter than the land.
- **Look and speed:** open `demo/web_clouds.tscn`: `intQuality` and `fltResolutionScale` trade looks for speed, `intStyle` has an anime and a dusty style, and
  `resCloudData` takes the other cloud types in `web_clouds/baked/`. On the demo's `WebClouds` node, `raised` lifts them above the mountains, and web builds and phones have their own size and quality:
  there `bolSpread` works out a quarter of the picture each frame, which is much faster and a little softer.
  They also hold 30 fps there: if frames run late, the clouds get coarser, or the whole 3D view when the land is what is slow.
- **Behind mountains** the clouds are not worked out: the demo gives them the land's heights with `set_land(terrain.settings.height)`.
- In your own scene: copy both folders to the same paths, set `fltShadowHaze` to your fog density and `bolWater` and `fltWaterHeight` if there is water, turn `clouds_enabled` off, and call `shift_origin()` when the terrain moves the world, as the demo does.

## NoisyWater (optional)

`addons/noisy_water` is water with rolling waves, clear shallows, light on the lake bed and foam along the shore, from
[NoisyWater](https://github.com/JyveAFK/NoisyWater), where all its settings are explained. The demo uses it, in every renderer. Press N to compare it with the
terrain's own simple water (there is no touch button).

- In your own scene: copy the folder and add a `NoisyWater` node. It finds the terrain, hides the terrain's own water and fills at `sea_level` plus `tide`.
  Hide or remove the node and the simple water is back. Without the folder the terrain works as before.
- The demo uses the LAKE preset. For a coast with rollers, choose SEA.
- It costs more than the simple water, which stays the choice for slow devices: it copies the screen once a frame and, except on the web and phones, mirrors
  the scene (`reflections`).
- With the Sunshine atmosphere (H), far water stands out darker than the simple water does: see above.

## Renderers and web

One project runs on Forward+, Mobile and Compatibility (OpenGL / WebGL). Nothing is reduced on
Forward+: the options below only act on web builds, or when you pick them.

- `profile` (on `NoiseTerrain`): `AUTO` = full detail everywhere except web builds, which get
  the light values. `FULL` = always exactly what is set on the node. `LIGHT` = always the
  `light_view_cells`, `light_cell_resolution` and `light_tree_grid` limits.
- `light_surface`: whether LIGHT keeps the detailed ground, if there is a `surface`. It then takes 120 MB instead of 545 MB, with
  up to 2 samples per pixel, 2 new tiles a frame and layers of 512 pixels (`NoiseTerrainSurface.get_light()`). Off = plain ground.
- `use_threads`: cells build on worker threads. Where threads are missing (a web export
  without thread support) it switches itself off and builds on the main thread instead,
  spending about `main_thread_budget_ms` per frame, a few rows of a cell at a time. (Until the first big cells are in, 40 ms.)
- On a touch screen the demo has buttons (`demo/touch_controls.gd`): a stick to fly, Up, Down and Fast, a drag to look round, and buttons for T, M, C,
  B, F3 and L. They come up when the screen is touched and go when a key or a mouse button is pressed.
- In Compatibility the demo has a loading screen (`demo/loading_cover.gd`), which stays until all land in view is built and frames are steady: a
  longer start, for smooth flying after it.
- **Exporting for the web:** turn on Thread Support in the export options if your host sends the cross-origin isolation headers it needs;
  land then arrives much sooner. Leave `Image*.png` and `tools/*` out with the exclude filter: they are not part of the game.
- The water shader picks the right depth maths for the renderer by itself.
- The demo camera pulls its near and far planes in on Compatibility, whose depth buffer is
  less precise. Do the same on your own camera (near about 3 m, far about 40 km or less).
  Low over the ground, 3 m cuts off the ground in front of the camera: `demo/fly_camera.gd` brings the
  near plane in to about a third of the height above the ground.
- Colours come out nearly the same in Compatibility as in Forward+. For that, `NoiseTerrainSky` turns the real shadows of its
  `sun` off there: Compatibility adds the light of a sun with shadows on top of the finished colours, which makes sunny land
  far too bright, and draws everything twice. `compatibility_shadows` keeps them. A sun that no `NoiseTerrainSky` knows about needs
  its shadows turned off by you. The soft shade under trees stays.
- A shader of your own that uses `fields.gdshaderinc` or `tree_fade.gdshaderinc` gets its colours in light from them. In Compatibility, put
  `source_light()` round your own `source_color` uniforms and textures and `scene_colour()` round what goes into `ALBEDO`
  (`colour.gdshaderinc`, which both include). In Forward+ they change nothing.
- `warm_up_shaders`: Compatibility makes each shader when it is first drawn, which freezes the picture. So every material is drawn once
  before the world shows, at the end of stage 2 of the start-up.
- The console prints which renderer, profile and build mode are in use at start-up.

To try it on desktop: `godot --rendering-method gl_compatibility --path .`

## Tools

- `tools/build_demo.gd` rebuilds the demo scene and settings.
- `tools/stream_test.gd` flies the world headless and checks for holes and double draws.
- `tools/frame_rate_test.gd` checks `target_fps` and compares late frames with it off and on.
- `tools/tree_pop_test.gd` flies low over forest and counts trees that pop (appear, vanish or
  swap model/card in one frame). Add `--fixed-fps 60` before `-s` for a 1/60 s game clock.
- `tools/swap_test.gd` measures how far the ground jumps in one frame as cells swap, and checks for
  cracks and holes while it eases (run with `--fixed-fps 60`).
- `tools/tree_subset_test.gd` checks coarse cells hold exactly a subset of the finer cells' trees.
- `tools/tree_ground_test.gd` checks hedgerows from `tree_moisture()`, the ground colours read from trees, the shade under them, their long shadows and how they shade themselves.
- `tools/tree_mix_test.gd` checks mixed kinds of tree and `plant_trees()`.
- `tools/field_test.gd` checks fields, hedges and walls.
- `tools/no_threads_test.gd` checks that cells built in steps without threads are the same, and keep to their time.
- `tools/bake_cache_test.gd` checks the baked trees kept on disk (needs a display).
- `tools/tree_coverage.gd` measures tree coverage by distance, to compare density settings.
- `tools/kept_cells_test.gd` checks `kept_cells`: the same land from memory, whole and with its own materials (one check needs a display).
- `tools/cache_test.gd`: round trip reuse, keep distance and memory limit (`-- --cache-mb=10`),
  hover flicker at a split boundary, floating origin with kept cells.
- `tools/standin_test.gd`: coarse cells shown although finer ones are built, view cover (no
  overlaps, no gaps), settling when stopped, cache accounting. `--lag` = one cell built per frame.
- `tools/tree_pop_test.gd -- --back` flies out and back along the same line; `--lag` as above.
- `tools/screenshot.gd` renders test shots (`--impostor=0..4` picks the distant tree cards).
- `tools/impostor_bench.gd` bakes a tree and prints the shading cost per layout, fragment counts
  in a test forest and a views-per-axis sweep (needs a display; options in the file).
- `tools/impostor_lab_shots.gd` takes screenshots of the impostor lab.

## Not done yet

- Collision (use `get_height` for now).
- Water is one level everywhere, so lakes only form on low ground.

## License and credits

MIT, see [LICENSE](LICENSE). What was made by others is in [CREDITS.md](CREDITS.md); add to it whatever you bring in from elsewhere, and copy it into
`demo/about_text.gd`, which the demo's about page shows (`tools/about_test.gd` checks that they match). A game made with this terrain needs
its own such page: `demo/about_page.gd` shows how to list Godot's licenses.
