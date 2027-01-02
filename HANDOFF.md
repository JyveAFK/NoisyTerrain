# NoiseTerrain: handoff notes (updated 21 Dec 2026)

For whoever continues this project (person or AI). Read with `README.md`, which explains how
to use the nodes. This file covers the goal, how the code works, what has been checked, and
what is left.

## Goal

Endless terrain for Godot 4 in GDScript, inspired by a flying video from KanaWorks_AI
(https://x.com/KanaWorks_AI/status/2120098607382880627). That video's terrain comes from an
AI model (Terrain Diffusion). This project deliberately uses noise instead: the owner cares
about the look and likes noise-made data.

Requirements given so far:

- Large noise for biomes, a second noise for detail, and a curve ("gradient") to set lake areas.
- Cells of terrain around the player that add detail as you get close. Smooth, not voxel.
  Height only (no caves or overhangs).
- Drop a cell in at chosen coordinates with its own unique noise texture.
- Lakes. Trees using MultiMesh / billboards, whatever covers ground quickly.
- Wispy clouds that are cheaper than the owner's other cloud systems.
- The WorldEnvironment is a node in the scene that the owner sets up. Scripts point at it and
  must not create or change the Environment.
- Cloud height settable; clouds can be turned off.
- One project for Forward+ (full fidelity, threads, water) and Compatibility / web.
  Different brightness between renderers is acceptable.
- Long-running work must show progress: stage, counts or per cent, console log lines.

## Files

See [CODEMAP.md](CODEMAP.md) for what each script does and where to start for common jobs.

## How it works

**Height** (`NoiseTerrainSettings._noise_height`): biome noise -> `height_curve` (base height)
and `roughness_curve`; detail fbm plus ridged noise scaled by roughness; lake noise ->
`lake_curve` sinks ground below `lake_max_altitude` (faded by base height, never a hard
cut-off); dunes where moisture is low. Curves are baked into 256-entry tables in `prepare()`
so worker threads never touch a Curve. Overrides blend to zero weight at the cell edge.

**Cells** (`NoiseTerrain`): key is `Vector3i(lod, x, z)`, lod 0 = `cell_size` (4096 m), each
level halves it. `_select` walks the quadtree and splits when the target is nearer than
`size * lod_distance`. `_build` runs on a WorkerThreadPool thread and returns a mesh plus a
tree transform buffer. `_collect` adds finished cells on the main thread. `_resolve` decides
visibility:

- An old cell stays until every wanted cell replacing it is built; new cells stay hidden until then.
  Big, bare cells give way piece by piece (see "Trees sooner", 24 Dec 2026).
- Every big (lod 0) cell in range is always built first and kept as a safety net (`_base`). It fills in
  wherever nothing smaller is built.
- Skirts (edge strips hanging down) hide cracks between detail levels.

**Trees** (rewritten 11 Nov, to stop popping at detail changes): trees live on a fixed world
grid at the finest level (`cell_size / 2^max_lod / tree_grid` squares). A cell at level L walks
its own `tree_grid` squares and, for each, descends by hash (salt `1000 + level`) to one finest
square, so a coarse cell holds exactly a subset of its children's trees. Each tree gets a rank:
its coarsest level c sets the range `[4^-(max_lod-c+1), 4^-(max_lod-c))` (from 0 at the top
tree level). MultiMesh custom data: x = rank, y = tint. Forest cover uses the true ground
(`settings.height`, slope over 15 m), so every level agrees; the tree's y uses the cell's mesh
so it sits on the drawn ground.

The shaders (`tree_fade.gdshaderinc`, mirrored by `NoiseTerrain.tree_weights()`) keep a share
of ranks that falls by 4x per doubling of distance in ramped steps, finishing before the
matching coarser cell can show (fade distances from `_setup_tree_fades()`). Models and cards
cross-dissolve by distance; close cells carry both. Late cells: `_fresh_rank()` records which
trees a new cell adds over what it replaces; `_start_fresh_fades()` sets instance uniforms
`fresh_rank` / `fresh_time` when the cell first shows, and those trees fade in over 0.35 s on
`tree_clock`.

Later the same day: `tree_detail_boost` (cells hold the trees of level `cell level + boost`,
so `tree_grid << boost` squares, density distance doubled); a quick skip of squares whose
centre moisture is under 0.43 (forest needs over 0.46; moisture changes far less than 0.03
across a square); fades now start short and floor-coloured rather than shrinking from nothing;
the terrain shader includes `tree_fade.gdshaderinc` (instance uniforms moved to
`tree_fresh.gdshaderinc`) and tints the ground with the forest floor at every distance and
with canopy green as `tree_drawn_share()` falls.

**Clouds**: sky shader marches about 16 steps through a flat slab using 2D noise (two
slices blended by height stand in for 3D noise). The terrain shader samples the same noise
along the sun direction for shadows, inside a custom `light()`.

**Floating origin**: shifts by whole cells past `shift_distance`; emits `origin_shifted(offset)`.

**Renderers**: `profile` (AUTO / FULL / LIGHT) and `use_threads` fallback with
`main_thread_budget_ms`. Water shader has a `CURRENT_RENDERER` branch for depth.

## Things learned the hard way

- Godot 4.5's half-resolution sky pass (`AT_HALF_RES_PASS` / `HALF_RES_COLOR`) returned
  white in testing, so clouds are drawn in the full-resolution sky pass.
- In the Compatibility renderer `TIME` is only available inside `sky()`, so it is passed
  into the cloud function as an argument.
- Any hard `if` on a height value in the height function makes a cliff along that contour.
  Always fade. (This was the "jagged wall" bug along coasts.)
- `NoiseTexture2D` generates in the background: `await texture.changed` before `get_image()`.
- `is_loading()` must not report "done" before the first selection has run.
- Build priority must put big cells first, or fast flight starves them and holes appear.
- Tree popping came from placement, not missing fades: trees were seeded per level, sized per
  level and tinted by INSTANCE_ID, so every split swapped in a different forest. Fading over
  that would only cross-dissolve two forests. Fixed placement first, then fades.
- A smooth `(d0/d)^2` density curve is safe but loses about 3x the trees in mid range; the
  stepped, ramped curve keeps most of the old density without pops.
- Fades judged in GDScript tests need a steady clock: use `--fixed-fps 60`.
- The tree shader used to be a material_override, so a custom `tree_mesh` lost its material
  (white, since the shader read vertex colours). Now `_prepare_tree_model()` copies the mesh
  with a tree-shader material per surface, filled from each surface's StandardMaterial3D, and
  `_bake_tree_card()` renders the model in a SubViewport (ortho side view, white ambient only,
  linear tonemap) into the card texture. If no cell is small enough for models, cards cover
  everything (model fade set negative).
- Trees fading in by growing from nothing read as trees rising out of the ground at 1 km,
  and stood out on bright grass. Fading from floor colour on a floor-tinted ground hides them.

## What has been checked

Godot 4.5.1, software rendering (no real GPU), so no frame rates.

- Cell build: about 8 ms per cell on one thread.
- `stream_test.gd` at about 700 m/s and 4 km/s: no holes, no double draws, heights identical
  across origin shifts. Also passes with `--nothreads` and `--nothreads --light`.
- `tree_pop_test.gd`: old version 17,165 pops in 400 frames at 120 m/s (up to 2,155 trees in
  one frame); new version 6 small jumps. At 720 m/s: 11,546 before, 20 small jumps after
  (judged by drawn area, fixed 60 fps clock).
- `tree_subset_test.gd`: coarse trees are an exact subset of the finer cells' trees.
- Tree coverage (`tree_coverage.gd`) against the original version: about 120 to 140% out
  to 2 km (with `tree_detail_boost` 1 and grow 0.25); trees end at about 3.1 km (original cut
  off at about 3.5 km). About 32,000 trees drawn in the test view (original about 22,000).
- Pop test with the boost and the colour fade: 0 at 120 m/s and 0 at 720 m/s (drawn area,
  fixed 60 fps clock).
- Cell build about 12 ms (original 8 ms) in this sandbox.
- Renders checked by eye in Forward+ and Compatibility.
- The owner ran the first version on their own machine: 60 fps on the HUD in their screenshots, and happy with the speed and the mountains. Later versions have not been confirmed there yet.

Not checked: performance on web or low-end hardware.

## Known issues

- Ground cells swap in one step by default (visible on the ground; trees fade). `swap_style` can smooth it.
- Water is one level, so lakes only form on low ground.
- Some lake banks are very steep where a lake cuts into a dune or hill (smooth, not jagged).
- Compatibility lights the scene brighter and more saturated; pale sand can blow out. Solved on 27 Dec 2026, see "Web: colours and freezes".
- Clouds are a ceiling only: no flying through them.
- No collision (`get_height(x, z)` is available).

## Possible next steps (none agreed yet)

1. Terrain look: erosion-style noise, better rock/snow/grass shading, per-pixel normals for far cells.
2. Blend between detail levels.
3. Collision near the player.
4. Lakes at altitude; rivers.
5. Use the owner's PaintedClouds system over this terrain (turn `clouds_enabled` off).
6. Browser test and tuning of the LIGHT profile.

## Commands

```
godot --headless --path . --import
godot --headless --path . -s tools/build_demo.gd
godot --headless --path . -s tools/stream_test.gd -- --speed=10 [--nothreads] [--light]
godot --path . -s tools/screenshot.gd -- --quick --only=start,sky
godot --rendering-method gl_compatibility --path .
```

## Cell cache and merge margin (14 Nov 2026)

All in `noise_terrain.gd`. Unwanted cells go to `_cache` (hidden) via `_retire()` (called
where `_resolve()` used to free them) instead of being freed. `_reuse_cached()` (in
`_select()`, before the build queue) brings wanted ones back and arms their tree fade.
`_trim_cache()` (end of `_select()` and `_collect()`) drops cells beyond
`keep_distance_factor x 2 x size x lod_distance x merge_margin` (the parent's merge distance)
and then the furthest while over `cache_memory_mb` (bytes estimated per cell in
`_add_cell()`, meta "bytes"). Build results that arrive after the cell stopped being wanted
are kept. `_visit()` takes a `split_now` dict and keeps `_was_split`, so a split cell merges
back only past `merge_margin`. `_shift_origin()` moves cached cells too. New public:
`get_cached_count()`, `get_cache_mb()`, `get_build_count()`; new helpers `_cell_distance()`,
`_drop_cached()`.

Checked: 1 km round trip rebuilds 1 cell on the way back (was 139); far trip drops cells past
their keep distance; a 10 MB limit holds exactly; hovering +-55 m across a split boundary:
0 detail changes (was 7 in 8 swings); kept cells never visible; origin shifts keep live and
kept cells in place; stationary = no builds, no changes; cache accounting exact; stream tests
and tree pop tests (120 and 720 m/s) clean. Cost with ~300 kept cells: visibility update
~0.9 ms, trim ~0.3 ms (sandbox).

Known (pre-existing, not from the cache; solved on 24 Dec 2026, see "Trees sooner"): while finer cells build, `_resolve()` keeps the
coarse cell on screen until all of its wanted cells are built, even if some finer cells (on
screen or kept) could cover parts of it. Under heavy build lag this shows a coarse cell close
up for a moment (trees in it are cards, so models appear when the finer cells land). A
"finest built cover" rewrite of `_resolve()` was tried (kept outside the project); it was not
shown to help in deterministic tests, so it was left out.

Noticed, not investigated: distant trees (baked cards) look paler than before the card bake.

### For the FloatingIslands roll-forward

- Hidden cells still collide there (collision bodies on cells): disable on retire, re-enable
  on reuse.
- Its `_stop()` (rebuild) must clear `_cache` too.
- Its `_visit()` skips empty cells; nothing in the cache logic depends on four children, but
  check `_resolve()`'s keep rules still behave at island edges.


## Tree impostors (1 Dec 2026)

Octahedral impostors for distant trees, and a lab to compare card layouts, after the owner
asked whether GTA VI-style banded impostors beat a single card for forests, whether four
overlapping triangles beat eight bands, and whether hidden bands can be skipped.

Files: `addons/noise_terrain/impostor/` (`TreeImpostor` resource, `TreeImpostorBaker`,
`tree_impostor.gdshaderinc`, lab shaders, `ImpostorForest`, `ImpostorQuality`,
`ImpostorTestTrees`), `shaders/tree_impostor.gdshader` (the terrain version, same fades as the
billboard), `demo/impostor_lab.tscn`, `tools/impostor_bench.gd`, `tools/impostor_lab_shots.gd`.

How it works: the baker renders views x views directions (hemi-octahedral layout) with
`views` SubViewports per frame into one atlas (premultiplied, cleared to transparent black so
mips stay true). It then reads each view's silhouette at a reduced size and fits four layouts
per view: full quad, tight quad, N bands (slot 0 at the bottom; empty bands collapse to a
point) and K triangles (level-based triangles, point up or down, fitted to runs of rows by a
small dynamic programme that minimises total area). With blending on, each view's fit covers
its 3 x 3 neighbours' silhouettes. A layout texture (RGBAF, slots x 2 by views^2) holds the
corners; the vertex shader reads the nearest view's corners, so the card changes shape as the
tree turns. Cards must wind clockwise from the camera (Godot's front face) or they light from
behind.

`NoiseTerrain._bake_tree_impostor()` runs after the card bake and swaps `_tree_card` and
`_tree_card_material`, so cells, fades and fresh fades are untouched. The pop and coverage
tools now tell models from cards by `material_override` (cards have one), not vertex count.

Checked (software Vulkan, so fragment counts and shapes only, no real timings): Forward+ and
Compatibility render the impostors; the lab's outline and overdraw counter need Forward+.
`tree_subset_test` and `stream_test --speed=10` unchanged. Against the real mesh (flat colours,
12 views between the baked ones) colour error is 0.1 to 2%; silhouette match rises with views
per axis (conifer 72% at 4, 84% at 8, 94% at 16; palm 51%, 62%, 70%: fine leaflets).

Results of `tools/impostor_bench.gd` (2000 trees, 960x540, fragments vs the full quad):

| Tree | Tight quad | 8 bands | 8 bands, drop 2 interior | 4 triangles | 1 triangle (per tree, 64 px) |
| --- | --- | --- | --- | --- | --- |
| Palm | 71-81% | 47-67% | 45-57% | 72-104% | 100% |
| Conifer | 49-58% | 28-35% | 23-31% | 36-43% | 43% |
| Broadleaf | 64-67% | 46-51% | 43-47% | 74-80% | 78% |
| Tall pine | 34-44% | 20-30% | 15-25% | 25-34% | 28% |

Bands are cheapest for round and spread trees at every size. For cone shapes, 1 to 4 triangles
match bands at 32 to 64 px and beat them below that, where thin bands waste 2x2 quads (tall pine
at 16 px: triangles 33%, bands 43%; conifer 45% and 55%). A later step could switch layout by
distance.

A normal atlas was added later (`impostor_normal_map`, on by default). Not done: a depth atlas, per-distance
layout switching, real GPU timings on the owner's machine.

## Ground colours from the trees, and hedgerows (21 Dec 2026)

- **Ground colours**: `ImpostorTestTrees.ground_colours(mesh)` averages the tree's surface colours
  (material x texture x vertex colour, by area, in linear light) and turns them into a floor and
  a canopy colour. How green the tree is (green against red) picks between brown soil and a dark
  green. `NoiseTerrain` keeps them in `_tree_ground` and `_setup_tree_fades()` sends them to
  the shaders. `forest_floor_color` now defaults to transparent = "read from the tree"; a solid
  colour saved in a scene still wins. There is one tree type per terrain, so one floor colour.
- **Hedgerows**: the quick skip of dry tree squares tested `moisture()`, so trees placed by an
  overridden `tree_moisture()` on dry ground never appeared. It now uses `tree_moisture()`, and is
  off when that is overridden (`_has_own_tree_moisture()`), because testing only a square's centre
  still lost a third of the trees in hedges 6 m wide.
- **Godot 4.8**: project moved from 4.5 and a `.gitignore` added.

Checked on Godot 4.8: every headless test in `tools/`, and renders in Forward+ (software Vulkan) with
broadleaf, conifer and bare trees. Not checked: a real GPU. `tree_coverage.gd` logs errors at start
because it reads a height before the settings are ready (older than this change; its results
still print).

## Faster cell building (22 Dec 2026)

The cells themselves are unchanged, byte for byte (meshes and tree buffers of 240 cells compared).

- **Worker tasks are high priority.** Godot only runs low-priority `WorkerThreadPool` tasks on 30% of
  its threads (`threading/worker_pool/low_priority_thread_ratio`): one on 4 cores, two on 8. So
  `max_jobs` above that did nothing.
- **Each cell is built from its own `thread_copy()` of the settings.** Script calls on a shared
  object, and arrays passed to functions, change a shared use count, and threads fight over it: 3
  threads gave about 1.3x the cells of one, now about 2.1x. A subclass's variables are copied too
  (noises and float arrays duplicated, everything else shared).
- **Builders go straight on to the next cell** (`_build_waiting()`, `_handoff`) instead of idling until
  the next frame.
- **Tree placement does its cheap tests first**: the hash roll against wetness, then height, before
  the slope lookups. Whole cells that are dry, or wet all over, skip the per-square moisture test.
- Dunes are not looked up under water.

## Holding the frame rate (22 Dec 2026)

`target_fps` (off / 30 / 60, default 60). `NoiseTerrainPacer` gets the real length of each frame
(not `delta`, which Godot smooths) and keeps an `effort` from 0 to 1. A late frame (1.2x too long)
while building cuts it to 60%; on-time frames grow it back, quickly up to just below the effort that
last failed and slowly past it. `effort` sets the number of builders (`_builders_allowed`; extra ones
stop after their current cell) and how many frames apart finished cells are added (1 to 4).

- Main-thread cost of streaming, headless on 4 cores: `_select()` about 2 ms, `_resolve()` about
  1 ms, adding a cell 0.05 ms. So the visibility update matters, not `cells_per_frame`.
- `_select()` and `_collect()` each ran `_resolve()` when they fell in one frame. Finished cells are
  now added first and `_resolve()` runs once.
- Processor contention from the builders was the larger cause. `frame_rate_test.gd` on 4 cores, with
  8 ms of game work on 4 threads, late frames off / on: 6 builders 89-94% / 4-5%, automatic (2 builders)
  10-12% / 0.5%. Cells built in the same time: 1 to 25% fewer with 6 builders, 35% fewer with 2.
  With the game idle: no late frames, and the same number of cells either way.

Not checked: a real GPU (upload cost and shader compilation can also cause late frames).

## Smoother cell swaps (22 Dec 2026)

`swap_style` INSTANT (default, terrain identical byte for byte to before), FADE or EASE. The owner asked
for a comparison, then chose INSTANT as the default with the others as options. Code: `noise_terrain_swap.gd`.

- **EASE** is a geomorph done only by the finer cells. `CUSTOM0` already held each edge point's move onto
  1 to 4 levels coarser ground; `_coarser_shapes()` fills it for every point, and `CUSTOM1` holds the
  coarser normal and forest cover, packed. Without those the lighting and forest tint still pop.
- **Splits** show the new cells at once in the old shape. **Merges** are held back (`holds_merge()`)
  while the smaller cells ease into the big shape, then swapped. Turning back half way reverses the ease.
- **Edges** ease between the old and new `edge_drop` on both sides with the same clock, so no crack opens.
- **Trees** ride along: `INSTANCE_CUSTOM.z` / `.w` hold the move onto 1 and 2 levels coarser ground.
- **FADE** draws a copy of the old cell with the opposite dither. Its `discard` is compiled in only for that style.

Measured (demo world, software rendering, no real GPU): biggest one-frame ground jump 5.00 m
INSTANT, 0.25 m EASE at 120 m/s; no cracks, holes or double draws. Still camera on a mountain, trees off:
most pixels visibly changed in one frame 2.0% INSTANT, 0.2% FADE, 0.05% EASE. EASE cells take about 20%
longer to build, and their vertices 60 bytes instead of 44. Not checked: frame rates on a real GPU.

## Rainbow trees in Compatibility (23 Dec 2026)

Close-up trees came out in random bright colours in the Compatibility renderer, which web builds use.
It is a Godot 4.8 bug: `MeshStorage::_multimesh_set_buffer()` in the GLES3 driver does not fill in the
instance colour when a MultiMesh has custom data but no colours, so the raw bits of each tree's rank and
tint were read as a colour, and Godot multiplies vertex colours by it. Cards do not read `COLOR`, so
they were never affected.

In Compatibility the tree buffer now holds a white colour per tree (`_tree_stride` 20 instead of 16
floats). The driver reserves that space either way, so it takes no more GPU memory, and Forward+ and
Mobile are unchanged. Godot's master branch fills the colours in itself; once the project needs a
version with that fix, `_tree_stride` can go back to a fixed 16.

Checked on Godot 4.8 with software rendering: the same forest view before and after, in desktop
Compatibility and in a web export (no threads) running in Chromium. Forward+ renders are identical
pixel for pixel, and the tree tests give the same results. Not checked: a real graphics card.

## Trees sooner: big cells give way in pieces (24 Dec 2026)

From AWay PR 31, adapted. One big bare cell (level 0 or 1) stayed up until every cell inside it was built, so
finished cells with trees stayed hidden.

- **Pieces**: `_plan()` works out which cell is drawn in each square. A cell without trees is drawn only
  where smaller ones are missing, down to a sixteenth of its width (`_cuts`; needs `cell_resolution` to divide by 16).
  Its other triangles are turned into points in the mesh's index buffer (`_draw_pieces()`).
- **Order**: `_urgency()` puts cells with trees first; `_piece_of()` finishes one piece at a time.
- **Edges**: `edge_drop` is now an `ivec4` with 4 bits for every eighth of an edge, as one edge can meet pieces and
  smaller cells. Moves for 5 to 8 levels are in `CUSTOM2`. Corners move too: they do not lie on the points of
  cells 5 levels coarser. A terrain shader of your own that uses `edge_drop` has to follow.
- **EASE** keeps a start time for every eighth of an edge (`edge_start_0` to `_7`). To stay free of cracks:
  nothing replaces a cell that is still moving (`is_easing()`, `frozen` in `_plan()`), a merge also waits for
  edges its neighbours set off late, a merge over a partly covered square is eased as well, and an edge
  beside land that was not there before moves at once. A cell can only take the whole shape of one up
  to 4 levels coarser, so one that replaces something coarser still jumps a little.
- **FADE** needs the old pieces for a moment longer, so there the pieces are switched off in the shader (`pieces_low`,
  `pieces_high`), not in the mesh.

Measured headless on 2 builders, as cells still waiting when 90% of the places up to 2 km ahead could show trees,
before and after: start-up 204 of 410 / 266 of 411; jump to new land 113 of 376 / 239 of 376; stop after a dash 67 of 248 /
239 of 282. Flying at 916 m/s: 89% / 100% of the places ahead. Working out what to show, when it changes: 1.0 / 1.5 ms
(EASE 2.6 / 4.4 ms), and nearly nothing when it does not. A vertex takes 8 bytes more.

Checked: every test in CODEMAP.md that covers cells, and renders in Forward+ and Compatibility with software
rendering. Not checked: a real GPU, a web export.

## Fields, hedgerows and stone walls (24 Dec 2026)

`fields` on `NoiseTerrain` takes a `NoiseTerrainFields`; empty by default, and then cells are the same byte for byte
as before. The field pattern came from NoisyRacer's `island_terrain.gdshader`, where the owner saw two faults:

- **The thin dashed seam** in the middle of borders between rows: the border's edge was smoothed with `fwidth()` of a
  position that already had the row's stagger in it. The stagger jumps at that border, so the pixel size there
  came out as tens of metres and the border vanished. `field_look()` measures the pixel before the stagger.
- **Borders too obvious**: now thinner, partly see-through and with neighbouring colours blended, all settings.

How it works:

- The layout is worked out twice, in `fields.gdshaderinc` for the ground and in `noise_terrain_fields.gd` for what stands
  on it. The wander is made of sines, not a noise texture, so that both get the same answer. `field_test.gd` looks for the
  numbers in the shader, but it can't run it: after a change to the maths, look at `screenshot.gd -- --fields`.
- `build_edges()` runs in `_build()`. A border is cut into lengths of 2.5 m that belong to the cell their middle is in, so
  cells of any size hold the same hedges. One extra mesh per cell that has any.
- Cells down to `_field_lod` hold them; they dissolve before a coarser cell without them can show.
- They sit on their own cell's drawn ground, so they shift with it when detail changes, and `EASE` does not ease them.

Building cost, one thread, farmland everywhere, no trees: 128 m cells 5.7 / 7.0 ms, 256 m cells 6.5 / 10.2 ms (without / with
fields), and about 270 and 1,200 triangles. Checked on Godot 4.8 with software rendering, Forward+ (in a copy of NoisyRacer) and
Compatibility. Not checked: a real GPU. No collision, and no gates.

## Mixed kinds of tree (24 Dec 2026)

`tree_mix` on `NoiseTerrain` takes `NoiseTerrainTree` resources. `_tree_kinds` holds each kind's model, card and material (0 is
the terrain's own tree); this replaced `_tree_model`, `_tree_card`, `_tree_card_material` and `_tree_impostor`.

- A tree's kind is a dice roll on its spot of the finest grid, as its size and turn are, so it is the same at every level.
- `_build()` still fills one buffer; `_sort_by_kind()` splits it, and `_add_cell()` makes a card (and model) MultiMesh for each kind.
- With `tree_mix` empty, 120 cells at levels 2 to 5 (146,254 trees) are the same byte for byte as before.
- `plant_trees()` uses the same materials, so those trees get the same distances and dissolves.

Checked on Godot 4.8 with software rendering. Not checked: a real GPU, a web export.

## Baked trees kept on disk (25 Dec 2026)

`cache_tree_bakes` on `NoiseTerrain`. `TreeBakeCache` saves each kind's flat card and impostor in `user://noise_terrain_cache`.

- The file name is a hash of the mesh arrays, every saved property of its materials (texture pixels too), the bake settings,
  the renderer, the Godot version and `VERSION`. It can't see changes to the bake code: raise `VERSION` for those.
- All four layouts are in one bake, so changing only `impostor_layout` loads the same file.
- A tree with a `ShaderMaterial` is never kept: its includes and global values can't all be hashed.
- A bake with a blank view is not kept, or one failed render would come back at every start.
- The impostor lab and `impostor_bench.gd` still bake every time.

One conifer with software rendering: trees ready in about 2 s when baked, under 0.1 s when loaded. Checked with
`bake_cache_test.gd` on Godot 4.8 in Forward+ and Compatibility. Not checked: a real GPU, a web export.

## Ground surfaces, stage 1 (25 Dec 2026)

Stage 1 of `planTextures.md`: loose rock, gravel and slabs on a flat square, in `demo/surface_test.tscn`. No existing script or shader
was changed, so the terrain is as before.

- All three surfaces are noise-made. The owner wants noise-made materials only (25 Dec 2026), so support for scanned images was
  taken out again after stage 1. Skip the scanned parts of the plan.
- The test scene bakes 256 tiles once: four levels of 8 x 8 pages round the middle. The lookup is worked out in its shader; stage 2 replaces it.
- Placement is by patch noise only. Height, steepness and moisture wait for the terrain (stage 3).
- **Hiding the repeats** was moved up from stage 4, as the owner saw them at once. `read_layer()` in `surface_bake.gdshader` cuts the ground into
  patches on a slanted grid and gives each its own piece of the texture. `BreakUp.MIX` also turns them and mixes the three nearest,
  letting stones win over soil. `CUT`, for slabs, keeps the direction, shifts by whole rows and puts a crack on the edge, so a slab
  cut in two looks broken. The patches are numbered in whole numbers on the CPU side, so this holds far from the origin. It happens
  only while baking: drawing the ground costs the same. Baking a tile took about 4 to 5 ms with software rendering, against 1.5 before.

Different from the plan:

- Colours are kept as square roots, or 8 bits would show steps in the dark ones.
- In RGBA8, slopes are packed as `s / (1 + |s|)`. Plain `s * 0.5 + 0.5` can't hold anything steeper than 45 degrees.
- Each pixel takes four samples along the direction the ground recedes in, so that low views stay sharp. That is up to 16 texture reads.
  If it is too slow on the GTX 1070, lower it first.

Traps found, besides those in the plan:

- **Compatibility: a plain `blit_rect()` is cut off at the size of whatever extra target `blit_rect_multi()` used last.** Give it an extra
  target of its own size, as `_make()` in `surface_library.gd` does.
- **Compatibility: `Texture2DArray.get_layer_data()` cuts negative numbers off** in half-float textures. Only reading back does; shaders get them.
- `%` of a negative whole number in a shader differs between renderers. Add a multiple first.

Checked on Godot 4.8 with software rendering, Forward+ and desktop Compatibility: `surface_bake_test.gd`, and renders by eye. RGBA8 atlases (136 MB, against 272 MB) looked the same in the start view: under 1 step of 255
apart on average. Compatibility drew the scene darker (a mistake, corrected in stage 2). Not checked: a real GPU, a web export, speed.

## Ground surfaces, stage 2 (25 Dec 2026)

Stage 2 of `planTextures.md`: tiles that follow the camera, still only in `demo/surface_test.tscn`. No terrain script or shader was changed.

- `SurfaceStream` is what stage 3 should use: `await start(surface)`, `add_material()` for each ground material, `update(camera, origin)` each frame.
- Ten times a second, `SurfacePages.pick()` walks from the coarsest pages in view down to the level the pixels need. Up to `tiles_per_frame` (4)
  missing tiles are baked a frame, coarsest first, so a coarser tile always stands in until the fine one is there.
- When more is needed than fits, `fltCoarser` rises by small steps and everything gets a little coarser. The shader gets the same number.
- The shader and the picker each work out the level, one from the pixel's size and the other from distances. Keep the two sums alike.
  `surface_shots.gd -- --missing` paints the ground red where they disagree or a tile is missing.

Different from the plan:

- **Nine levels, up to 256 m pages,** not eight. With 128 m as the coarsest, about 70 of the 256 slots went to the far ground.
- A 1080p view needs about 230 tiles, not 100: four samples along the slant ask for finer levels. Turning right round therefore bakes most
  of them again (about 180). Fewer `slant_samples` need fewer tiles.
- `atlas_slots` starts at 10 x 10. The plan's 8 x 8 for LIGHT has not been tried, and would need a shorter `reach`.
- Pages of 128 m and up take 16 or 32 field steps, so that their patches match the finer levels. In stage 3 those steps sample the terrain too: measure it.
- The picker knows only a flat ground at height 0. Stage 3 has to give it the height above the terrain, and hills in view.

Trap found: **Compatibility takes `ALBEDO` in sRGB** (`OUTPUT_IS_SRGB` is true) and leaves `source_color` uniforms in sRGB. Linear colours,
as the atlas gives, must go through `surface_to_srgb()`, or the ground comes out much too dark. Stage 1 had that fault.

Checked on Godot 4.8 with software rendering: `surface_pages_test.gd` (headless; no holes at 120 and 916 m/s, 2 to 400 m up, at 60 frames a second and
4 tiles a frame), `surface_bake_test.gd` and shots by eye in Forward+ and desktop Compatibility, flights past an origin shift, and
a jump to 400 km. Choosing tiles took about 0.6 ms ten times a second in the scene. Not checked: a real GPU, so neither the
cost of drawing nor of baking 4 tiles a frame is known; a web export.

## Detailed ground, stage 3 (26 Dec 2026)

Stage 3 of `planTextures.md`: the detailed ground in the real terrain, as an option: `surface` on `NoiseTerrain`, empty by default.

- With the slot empty, the plain `terrain.gdshader` is loaded as before and the new parts are not compiled. Two views with trees came out with
  exactly the same pixels as before the change.
- **Order of work:** `SurfacePages` says which pages are missing, `SurfaceFields` looks at the land there on at most two worker threads (one while
  cells are being built), then `SurfaceBaker` draws up to `tiles_per_frame`, fewer while the pacer eases off.
- **Hills:** each 256 m page comes with a small pyramid of heights and slopes in squares of 8 m and up. The picker uses it for
  distances, for what is in view, and for how much a slope faces the camera. Land hidden behind hills still gets tiles.
- `NEAR_SPREAD` in `surface_pages.gd` trades tiles for exactness. At 0.03, 0 to 5% of what is seen in the tested views is drawn a
  level coarser than it should be. At 1 almost nothing is, but twice the tiles are asked for.
- Steepness is always taken over 8 m each way, or surfaces would change as you come closer.
- Where a layer thins out, its stones stand out of the terrain's own ground (`bare` in `surface_bake.gdshader`). A tile stores grey 0.18 and
  own colour 0 there, which leaves the ground as it is.
- On cliffs the detail fades out between about 52 and 63 degrees, as tiles are laid from above.
- The surfaces in `demo/terrain_surfaces.tres` are a first guess at where things go. Grassland has none of its own yet.

Left for later: `surface_override()` (a game placing surfaces itself), not asking for tiles behind hills, and LIGHT limits.

Checked on Godot 4.8 with software rendering: `surface_terrain_test.gd`, `surface_pages_test.gd`, `surface_bake_test.gd` (both renderers), and views by eye: hills, FADE with trees and farm fields, desktop Compatibility, switching with T, an origin shift
(same picture, no tile made again), and without worker threads. Not checked: a real GPU, so no speeds are known; a web export;
`frame_rate_test.gd` with the detail on, as it runs without a display.

The terrain's own tests, with the slot empty: `stream`, `seam`, `view_priority`, `tree_wait`, `tree_ground`, `tree_mix`, `field` and `frame_rate` pass.
`swap_test.gd` fails on this slow machine (EASE jumps 1.9 m in one frame, more than a tenth of INSTANT's 5 m), and does so with the code from before stage 3
too. `cache_test.gd` was stopped after two minutes, with the same numbers as before up to there.

## Detailed ground, stage 4 (26 Dec 2026)

All from noise, as the owner wants no scanned materials. That replaces the plan's two ready-made sets.

- **Two new recipes** in `surface_noise.gdshader`: `FINE_ROCK` (broken faces in three sizes, cracks, earth in the hollows) and `GRASS`
  (tufts of blades over earth). Grass was not in the plan; the owner asked for it. It keeps little colour of its own, so the terrain's
  grass colours still show. The old recipes draw exactly as before, so `VERSION` stayed 1.
- **Ragged edges** (`edge_wander`): noise in the bake shader moves every limit of a layer by a part of its softness, with bumps
  of 4 m, 1.3 m and 0.4 m. Bumps too small for a level's pixels are left out.
- **Placement in the demo:** gravel, then fine rock, then slabs as the patch noise rises, as in the reference pictures. Fine rock goes on dry
  slopes too, and grass where moisture is above about 0.39.
- **Choosing tiles** took 3.20 ms in one frame on the owner's computer. It is now spread over frames, 0.5 ms each
  (`begin_pick()`, `continue_pick()`). After more than 32 m of flight since the last look, or an origin shift, it is still done in one go.
- T turns the detail on and off in the flat test scene too.

Owner's measurement of stage 3, in the demo in a window of 1152 x 648: drawing 3.56 ms with the detail, 2.63 ms without.
The plan's goal is at most 1 ms more at 1080p, which has 2.8 times the pixels, so that is still open. `slant_samples` 2 or 1 costs less.

Left for later: `surface_override()`, not asking for tiles behind hills, and LIGHT limits.

Checked on Godot 4.8 with software rendering: `surface_bake_test.gd` in both renderers, `surface_pages_test.gd` (now also a pick in shares),
`surface_terrain_test.gd`, views of the demo and the test scene, the test scene in Compatibility. The terrain's own tests were not run
again: nothing outside `surface/`, `demo/` and `tools/` changed. Not checked: the new speeds on a real GPU, a web export.

## Detailed ground, speed and turning (26 Dec 2026)

- **Turning round** made tiles again: a full turn needs about 850 to 900 in the demo's hills, and the atlas held 256. It now holds 1024, in
  8 bit (545 MB; before 272 MB in half float). `MOST_WANTED` keeps a view at 256 at most, so the rest is for what was seen before.
  An atlas just short of a full turn hardly helps, as the oldest tile goes first: with 28 x 28, 660 of 940 tiles were still made again.
- **Drawing:** a pixel takes only as many samples as it is longer than wide, levels blend over the middle half only, and nothing is
  read beyond the reach. In software rendering the detail's share went from 34 to 17.5 ms at 960 x 540. The pictures are 0.4 to 2 of 255 apart.
- **Choosing tiles** stops while the camera is still, and beginning a look has a frame to itself.
- **B in the flat test scene** measures with vertical sync off. Owner's numbers at 1080p, held at 60 fps: 2.43 ms without the detail;
  with it 4.92, 5.83 and 4.80 ms for 1, 2 and 4 samples. As these don't follow the samples, the card probably slowed itself down.

Checked with software rendering: the three surface tests (`surface_terrain_test.gd` now turns round three times), and the flat test
scene before and after. Not checked: the speed on a real GPU, a web export.

## Detailed ground, stage 5: LIGHT and web (26 Dec 2026)

- **LIGHT** uses a copy of the surface with lower limits (`get_light()`): 15 x 15 slots, 120 MB, in textures of 3960 pixels, as some phones stop at
  4096. 12 x 12 (77 MB) was tried and looked clearly blurred on slopes, 1.4 to 2.4 levels coarser. `light_surface` off = plain ground there.
- **Bumps were wrong on OpenGL ES**, and so in browsers: images are read back in 8 bits there, which cut all downhill slopes to 0. `SurfaceLibrary` now
  draws the relief as the bytes of half floats. `VERSION` is 2. The result is the same as before to within rounding, on Forward+, OpenGL and OpenGL ES.
- `surface_pack.gdshader` no longer smooths a full float texture, which not every browser can.
- To test near to a browser on Linux: `--rendering-driver opengl3_es --rendering-method gl_compatibility` (needs libEGL and libGLESv2).
- Owner's numbers at 1920 x 1080, at full speed (key B): 1.16 ms without the detail, 1.65, 1.89 and 2.18 ms with up to 1, 2 and 4 samples.
  So 1.02 ms more, at the plan's goal of 1 ms.

Checked with software rendering: `surface_bake_test.gd` on Forward+, OpenGL and OpenGL ES; the demo in LIGHT on Forward+, and on OpenGL ES without
worker threads; `stream_test.gd --light`, `seam`, `field`, `tree_mix`, `tree_wait`, `tree_ground`, `view_priority`, and the other two surface tests.
Also in a real browser: one web build without threads (with the owner's yes), run in Chromium with software WebGL. The slopes and colours of
the surfaces match the desktop, and the demo looks right with the detail on and off. Without threads one tile is made per frame, so a new
view takes about 3 s at 60 fps. Low over the ground, the demo camera cut off the nearest 3 m in Compatibility (its near plane), detail or not.

Fixed since: in Compatibility the near plane is now 0.35 of the height above the ground, at most 3 m (`demo/fly_camera.gd`). Over
4000 random views 3 m up, the ground was cut in 74% before and 1% now (steep cliffs). Two low views of distant hills came out the same
before and after. Not checked: flicker while moving, distant water seen from 3 m up, and a browser (OpenGL on the desktop was used).
Not checked: LIGHT on a real GPU, the web speed, phones, Firefox and Safari.

## Fake shadows of far trees

Asked for by the owner for NoisyRacer, where real shadows end at 100 m: fakes past there, real ones up close. Off by default here.

- **On the ground** (`tree_cast_strength`): each tree's crown is an oval, laid on the cell's points away from the sun (UV2.x) while the cell is
  built. The ground's slope at the tree counts for its length. It takes away sunlight instead of darkening the colour, so it has the
  same colour as a real shadow and the two meet without a line. In cells of 128 m the points are 2.7 m apart, so shadows are soft.
- Trees outside a cell throw shadows into it, so the build looks further on the side towards the sun, and `_trees_beside()` keeps dry
  cells beside a wood from being skipped.
- **On the trees** (`tree_sun_shade`): an impostor turns with its tree, so light baked for one time of day would come from another side on
  every tree. `TreeSunShade` keeps three numbers a point instead, a fit that is good for any side, so one bake does for all hours. Adding
  the sun's height as a fourth hardly helped (error 0.14 against 0.15 on the broadleaf). Trees do not shade each other in it.
- The tree shaders now have their own `light()`: Godot's Burley diffuse, without the faint highlight.

## No line between tree models and impostors (26 Dec 2026)

The owner saw an arc where models turn into impostors. It was two things:

- **Light from the wrong side.** In `fragment()`, a MultiMesh's `MODEL_MATRIX` is the node's only (seen in Forward+), without each tree's own
  turn, so every impostor was lit from another side. `vertex()` now hands over the tree's axes (`imp_view_normal()`). With that, a wood of only
  models and one of only impostors look the same. FloatingIslands has a copy of these shaders and so probably the same fault.
- **Thinning all at once.** Trees of the finest level faded together, over the same distances as the change from model to impostor. Now
  each has its own part of that ramp (`tree_thin()`, mirrored in `tree_weights()`). They are still all gone by the same distance.

The owner liked the variety that the wrong light gave, so `tree_variety` gives every tree its own shade, near and far (`tree_tint()`). 0 is as before.
It looks stronger in Compatibility, where the demo's colours are harsher anyway.

Checked: `tree_pop_test` (0 pops, as before), the other tree tests, `field_test`, `bake_cache_test`, and renders in Forward+ and Compatibility
with software drawing. Not checked: a real GPU, or how it looks in motion.

### Dark rims, and wrong light in Compatibility (29 Dec 2026)

Two more reasons why far trees did not match the models:

- **Dark rims.** `Image.generate_mipmaps()` averages sRGB values. The atlases are premultiplied in light, so wherever leaves meet gaps the smaller copies
  came out too dark, with bent normals. `_add_mipmaps()` in the baker draws them with `impostor_mips.gdshader` instead. In Compatibility, which smooths edges
  on sRGB values, the full-size atlas had the same fault and is drawn again too.
- **Flat light in Compatibility.** Textures stay in sRGB there, but the impostor shader read the normals and the sun shade as if they were light, so
  impostors were too bright and flat. `imp_light()` turns every texel into light as it is read, before views are blended: `imp_sample()` now gives light.

Mean difference from the real tree, before and after (128 px tiles, at 300 and 22 pixels tall):

| Tree | Forward+, 300 px | Forward+, 22 px | Compatibility, 300 px | Compatibility, 22 px |
| --- | --- | --- | --- | --- |
| Conifer | 0.46%, same | 1.93% to 0.57% | 11.1% to 0.8% | 10.7% to 1.1% |
| Broadleaf | 2.06%, same | 3.71% to 2.56% | 15.1% to 2.3% | 15.4% to 2.8% |
| Textured shrub (Poly Haven) | 9.57%, same | 8.34% to 8.22% | 11.2% to 11.0% | 13.5% to 7.0% |
| Textured jacaranda (Poly Haven, cut down) | 9.86%, same | 7.74% to 7.71% | not measured | not measured |

What is left on textured trees comes from fine leaves that a 128 px view cannot hold. `VERSION` of the bake cache went up, so trees are baked again once.
FloatingIslands has copies of these files, so probably both faults. Checked with software rendering only.

### The same line from high up, and shadows without trees (26 Dec 2026)

- **Shadows without trees.** The shade and long shadows on the ground are built into a cell for all its trees, but trees thin out by distance to a
  quarter before the next coarser cell takes over. So a band of ground kept the shadows of trees that had gone. A cell now also stores the shadows
  of only the quarter that stays (UV2.y: level, shade and shadow packed as whole numbers), and `tree_shade_left()` goes from one to the other as the
  trees thin. A ground shader of your own that reads UV.y and UV2.x still works, but needs `tree_shade_left()` to lose the band.
- **Rings.** `tree_keep()` held still for a third of each doubling of distance and then dropped fast. It now falls evenly, as 1 / distance squared
  (mirrored in `tree_weights()`). Trees still are all gone by the same distances, but start to go at `density_distance` instead of 1.27 x that.
- Every cell with shade now has UV2 (8 bytes a point). Building cells took the same time (`tree_subset_test`).
- `swap_test` fails, and did before this change too (run headless on 4 slow cores). Not looked into.

## Mesas (26 Dec 2026)

Asked for by the owner as the first new landform, with dry canyons to be cut through them next. Off by default (`mesa_strength` 0).

- **Shape:** a large noise says where mesas are and lifts the ground, then the height is snapped to steps: level, a slope of fallen rock, a
  cliff. A second noise wobbles the outline before the snapping, so the tops stay level.
- **Near lakes, wet land, the sea and mountains** the place noise is lowered instead of the lift, so mesas get smaller there and still end in
  cliffs. It has to start well before a lake's shore: with a short fade all steps piled up into one wall.
- **Saw teeth:** past 2 km the points of a cell are 43 m apart, more than a cliff is wide, and cliffs running aslant across the squares looked like a saw.
  `_turned()` splits each square along the flatter diagonal. The rule only needs the four corners, so a finer cell can work out how a coarser one is drawn.
  Only on when `has_cliffs()`, so other land keeps its exact triangles; a cell then has indices of its own (`indices`).
- **Strata** lie at the same heights everywhere, so canyons can use `_step_height()` for their walls too.
- **For FloatingIslands**, which has its own copies: `_raise_mesa()`, `_step_height()`, `_layer_floor()`, the four settings and the two noises
  stand alone; it needs its own rule for where there is room. The turned squares touch its copy of the cell building.

Checked with software rendering: `mesa_test.gd`; `seam`, `swap` (all styles) and `kept_cells` with and without mesas; `field`; `stream` over mesas; the pictures.
Heights at 250,000 places are the same as before with mesas off. Not checked: a real GPU, LIGHT and the web with mesas.
Known: detailed ground is laid from above, so it fades out on the cliffs themselves, which show the plain rock colour.

## Canyons (26 Dec 2026)

The second landform the owner asked for, cut through the mesas. Off by default (`canyon_strength` 0); works without mesas too.

- **Path:** the line where a large noise is 0. The distance to it is the noise divided by how fast it changes, which keeps the floor about equally
  wide everywhere. That costs four more lookups, only near a canyon. Little small detail in this noise (`fractal_gain` 0.4): more gave closed
  loops, which became round pits.
- **Walls** rise from the floor at a set slope and go through `_step_height()`, so their layers line up with the mesas'. The lower of wall and land
  counts, so a canyon is as wide as its depth needs.
- **Floor:** `canyon_depth` below the base height (without hills and mesas), at least 7 m above the water. Lakes and the sea are left alone.
- **Ends:** at the edge of dry land, and in high mountains, the floor climbs until it meets the ground.
- **For FloatingIslands:** `_cut_canyon()` stands alone like the mesas; it needs a base level and a rule for where there is room.

Checked with software rendering: `canyon_test.gd`; `seam` and `swap` (INSTANT, FADE and EASE) with canyons, some with mesas as well; `mesa_test.gd`; the pictures. Heights at 250,000
places are the same as before with both off. Not checked: a real GPU, LIGHT and the web with canyons.

## Web: colours and freezes (27 Dec 2026)

What the owner's BubbleCity and AWay (TunnelAway) had learned about web builds, as far as it fits here.

- **Too bright and harsh in Compatibility**, two causes. (1) A sun with shadows is drawn there in a second pass, which is tonemapped, turned into sRGB and
  only then added to the picture (`scene.glsl`, `USE_ADDITIVE_LIGHTING`), so sunny land blows out. Without shadows the sun is part of the first pass
  and comes out right, so `NoiseTerrainSky` turns them off there. Lamps with shadows have the same trouble. (2) The shaders did their sums
  on sRGB values there. `colour.gdshaderinc` (from BubbleCity) turns colours into light first and back at the end. Baked trees needed it too: `_bake_model()`.
- **Freezes as land comes in** were shaders being made at first drawing. `NoiseTerrainWarmup` (after BubbleCity's `city_warmup.gd`) draws each material
  once during start-up. Longest frame once land shows, software rendering without a shader cache: 2.2 s before, 0.4 s after. Start-up takes as much longer.
- **Tree baking** fits its layouts 10 ms a frame (from AWay).
- **Without threads** `_build()` pauses (`_pause_build()`) when the frame's time is up. On a worker thread it never does. Until the big cells are in it gets 40 ms (AWay).
- **Not taken:** BubbleCity's lower picture size and no anti-aliasing on the web, timing lines in the console; AWay's far lakes
  painted on the ground (no stripes seen here).

- **Demo:** touch controls (after BubbleCity's) and a loading screen in Compatibility. The owner prefers a longer start to stutter, so it waits for all land in
  view, gives building 30 ms a frame and draws no 3D meanwhile, then waits for 1.5 s of steady frames (8 s at most). Tested with made-up touches at 844 x 390, not on a phone.
- **One web export** (without threads, with the owner's yes) in Chromium with software WebGL: colours as on the desktop, no errors, loaded in about 21 s, half of it
  baking the trees, which are kept for the next start. Dragging did nothing: Godot turns a browser's `pointermove` into real mouse motion for fingers too,
  and that put the touch controls away. Fixed, and seen working in a second export.
- **Two fingers in a browser** (from BubbleCity): a drag event's `relative` may be measured from the other finger there (Godot 4.8), which spun the view when
  flying and looking round together. The touch controls keep each finger's last place themselves. Don't use `relative` of touch drags.

Checked with software rendering: Forward+ pictures the same as before but for the moving water; all 317 cells of a view the same built in steps as in one go; the
same views in Forward+ and Compatibility side by side, with detailed ground and fields; `no_threads`, `stream` (`--light`, `--nothreads`), `swap`, `frame_rate`,
`tree_wait`, `view_priority`, `tree_mix`, `tree_ground`, `field`, `kept_cells`, and `bake_cache` in both renderers.
Not checked: a real GPU, phones, a web export with threads.

## Colour patches in the woods, and noise in the impostor bake (28 Dec 2026)

The owner asked whether Perlin noise in the bake helps. Tried, and taken out again: it did not, and the owner did not want it on their own trees.
The code is in commit 877ac3b.

Mean difference from the real tree (128 px tiles, colour noise 0.35, normal noise 0.6):

| Tree | Height | Plain | Colour | Normals | Both |
| --- | --- | --- | --- | --- | --- |
| Broadleaf | 300 px | 2.06% | 2.37% | 2.70% | 2.93% |
| Broadleaf | 22 px | 3.71% | 3.73% | 3.86% | 3.87% |
| Jacaranda (Poly Haven, cut to 88,000 triangles) | 300 px | 9.86% | 9.86% | 9.90% | 9.91% |
| Jacaranda | 22 px | 7.74% | 7.69% | 7.74% | 7.70% |

- The built-in trees are smooth, so noise only takes their impostors further from the models. On textured models it can hardly be seen.
- Impostors take over at about 500 m, where a 16 m tree is some 22 px tall: the noise is averaged away.
- `tree_patches` (noise by where a tree stands, on models and impostors alike) does show in the woods, and stays put when the origin moves.
  Off by default. On three textured models from Poly Haven, model and impostor changed by the same amount in four places.
- **Found on the way, not changed here:** small impostors have dark rims. `generate_mipmaps()` averages the premultiplied atlas in sRGB, which darkens it
  wherever leaves meet gaps. Averaging in light instead, as a rough test, took the broadleaf at 22 px from 3.71% to 2.68%, and slightly worsened 100 px and up,
  because that test rounded to 8 bits on the way. A proper fix needs more precision, and a higher `VERSION` in `tree_bake_cache.gd`.

Checked on Godot 4.8 with software rendering: `bake_cache_test`, `tree_mix_test`, `tree_ground_test`. Not checked: a real GPU, motion, a web export.

## Sunshine atmosphere in the demo (30 Dec 2026)

`addons/SunshineAtmosphere` is an unchanged copy from SDFSunshine (commit f542edb). H turns it on; it is off at first, because it takes the clouds away and
changes the light. While it is on, `demo/atmosphere.gd` turns off the fog (or land is hazed twice) and the clouds with their shadows (its sky covers them).

Checked on Godot 4.8 with software rendering: two views off, on, at a low sun and off again; H kept over a restart with M; Compatibility says it needs Forward+
and changes nothing; `about_test`. No warnings from the addon. Not checked: speed on a real GPU, an export.

- **Look:** set on the demo's `Atmosphere` node, not as an effect saved in the scene: that would also be made, and complain, in Compatibility.
- **Known limits:** it draws before see-through things, so water gets no haze: far water stands out dark at sunset. No clouds with it: for those, see the next section.

## SDF clouds in the demo (31 Dec 2026)

`addons/SunshineSDF` comes from SDFSunshine (commit f542edb). V turns it on, off at first, to compare. The painted clouds and their shadows are off while it is on.

**V and H together** (Jyve, 31 Dec 2026: each key only its own effect). Both addons have the same air built in, so the two effects never draw at once. V alone runs the clouds
with `atmosphere_enabled` off, in the painted sky with its fog and sunlight. With both on, SunshineAtmosphere stops (`carried`) and the clouds draw the air, with the settings
of the `Atmosphere` node. The addon's ambient colours are meant for the air's blue light and look brown without it, so V alone has its own on the `SdfClouds` node.

**Changes to the copy** (put them in SDFSunshine too, or they are lost when it is copied again), both in `SunshineSDF.gd`:

- `_render_callback()` runs the versions without MSAA when `effect_callback_type` is "post transparent", as Godot has resolved the picture by then. `demo/sdf_clouds.tscn`
  uses that type, because water is see-through: drawn before it, as the addon does by itself, lakes and sea show right through clouds you look down on.
  Water also gets haze this way, by the distance of the ground below it.
- Whole-number divisions that drop the remainder on purpose are marked, so they give no warnings. The addon still uses `:=`.

**How it is put together**

- Nothing of the addon is loaded until V is first pressed: it is 6 MB, and makes 3D noise textures as it loads. So `demo/sdf_clouds.gd` does not name its classes as types.
- In `demo/sdf_clouds.tscn`, `effect_callback_type` must stand after `script`: the script sets it as it starts.
- `coverage` is 0.4 where the addon has 0.611, which over this land is a solid grey ceiling. The rest is as in the addon.
- Shadows are the screen space kind. The other needs a Godot build with directional light projectors.
- An exported game holds the addon even on the web, where it is never used. An export filter can leave `addons/SunshineSDF` and `demo/sdf_clouds.tscn` out there.

Checked on Godot 4.8 with software rendering: views from the ground, from above and at a low sun; all four combinations of V and H, with the light, fog and painted clouds
back as they were; the origin moving; a restart with the clouds on; Compatibility, where V does nothing and the addon is not loaded; `about_test`. Not checked: speed and
the pause at the first V on a real GPU, the clouds in motion, an export. The demo's text shows the graphics card's time per frame, to compare off, H and V.

## NoisyWater in the demo (31 Dec 2026)

`addons/noisy_water` is an unchanged copy from NoisyWater (commit e5c0bcb). It takes the place of the terrain's own water in the demo, on every renderer; N changes back.
`water.gdshader` and the terrain's `water` setting stay, for games without NoisyWater and for slow devices.

- **Preset:** LAKE, as most water in the demo is lakes. SEA has 0.5 m swells and waves that roll up the beach.
- **With the SDF clouds (V):** it writes depth, so clouds and haze go by the distance of the water, not of the ground below it.
- **With the atmosphere (H):** drawn after it, so it gets no haze, as the simple water. Far water is darker than before at sunset, as no hazed ground shows through.
- **Underwater view:** not seen in the demo, because its camera stays 3 m above the water.

Checked on Godot 4.8 with software rendering, NoisyWater against the simple water: a shore and the start view in Forward+ and desktop Compatibility, with H at a low sun and with V;
`water_test`, `about_test`. Not checked: speed on a real GPU, a browser or phone, an export.

## Web clouds in the demo (31 Dec 2026)

`web_clouds` and `web_shared` come from WebSDFCloud (commit 74e7ceb). B turns them on, off at first, to compare with the painted clouds and the SDF clouds (V). They run on every renderer.

- **Changes to the copy** (put them in WebSDFCloud too, or they are lost when it is copied again): in `web_cloud_composite.gdshader`, Forward+ and Mobile turn the clouds' colours into light, and
  shadows likewise. Without it the clouds are washed out there; Compatibility is as it was.
- **Shadows, haze and water** (also changes to the copy, in the same shader and `WebCloudRenderer.gd`): the shadows darken the finished picture, haze and all. So they fade with `fltShadowHaze`, which
  `demo/web_clouds.gd` sets from the atmosphere (H) or the fog: without it, shadows punched dark holes in the haze on far mountains. Water is not in the depth texture, so with `bolWater` they lie on
  the water at `fltWaterHeight`; without it they drew the shape of the ground below. The share is an estimate (haze 3 times as bright as land), checked at the demo's midday sun only.
- **Set for this land** (`demo/web_clouds.tscn`, `demo/web_clouds.gd`): raised 1000 m, so their bases are at 2000 m as with the SDF clouds; full daylight at the demo sun's 1.3; shadows on, at 0.4.
- **Web and phones:** `bolSpread` at half the screen's size (`web_resolution` on the `WebClouds` node); phones also LOW quality. See "Faster web clouds" below.
- **With H at a low sun** the clouds stay brighter than the land, as they work out their own sunset.
- Nothing is loaded until B is first pressed, and Compatibility makes the shaders then: expect a pause there. The folders add 4.9 MB to an export; the dust walls and other cloud types in `baked/` can be left out.

Checked on Godot 4.8 with software rendering: Forward+ against Compatibility from the ground and at a low sun; from above in Compatibility; with H; V and B taking turns; after the origin moved;
`web_clouds_test`, `water_test`, `about_test`. Not checked: speed on a real GPU, the clouds in motion, a browser or phone, an export.

## Atmosphere for web builds (31 Dec 2026)

SunshineAtmosphere needs compute shaders, which Compatibility lacks. `addons/web_atmosphere` gives web builds its look, on the same key (H) and with the same settings.

- **How:** the same air, but added up along each ray in the shader (24 steps for the sky, 8 for the haze), with two small tables for sunlight and for light that bounces more than once, after
  Hillaire's 2020 paper. GDScript works them out in about 0.1 s on this machine when H is first pressed or the air changes. His short cut for the bounces (each loses the same share) was too yellow
  here, with air 3 times Earth's and white ground, so `_trace_round()` and `_bounce()` follow the light between heights instead, for 8 bounces as in SunshineAtmosphere.
- **Compatibility's colours:** the screen texture is already tonemapped, so the haze undoes that, adds its light and lets it be done again. Godot's two sRGB curves there are not each other's
  inverse in the dark: with the usual formula, dusk went black. `as_colour()` undoes the exact curve. Depth is 0 far away in Compatibility too.
- **Edges:** anti-aliasing mixes land and sky in one pixel with one depth. `web_haze.gdshader` tells the shares from the colours; without it ridges had dark outlines. A few dark pixels are left on far coasts.
- **Reflections:** they can't hold more than white there, so the sun's glow is spread wider in them.
- **Differences from the desktop:** far water gets haze (it gets none there), the glow round a low sun is a little more orange, and there are no sun shadows, as before.
- **With the web clouds (B)** at a low sun the clouds stay brighter than the land, as on the desktop.

Checked on Godot 4.8 with software rendering: Compatibility against SunshineAtmosphere in Forward+ at 38, 12 and 5 degrees of sun (sky and land within about 15 of 255 where measured), fewer steps for phones,
with the web clouds and both waters; under OpenGL ES, whose shader rules are close to a browser's; `web_atmosphere_test`, `web_clouds_test`, `water_test`, `about_test`.
Not checked: speed on a real GPU or phone.

**In a browser** (one web export, Chromium without a graphics card, midday sun, the demo's start view): H, the web clouds (B) and NoisyWater all work. With H the sky and most of the land
are within 3 of 255 of Compatibility on the desktop, and within about 10 of SunshineAtmosphere in Forward+ (snow up to 11 brighter). Lakes are clearly brighter and bluer than in Forward+, whose
water gets no haze. Fewer trees there come from the web's lighter terrain settings. Not tried in a browser: a low sun, which the export had no way to set.

- **Classes web builds lack:** they have no `RenderingDevice`, `RDUniform` and so on. `demo/atmosphere.gd` named `SunshineAtmosphere` as a type, which put about 80 script errors in the browser's
  console at start-up. It loads the script by path in Forward+ only now, and `web_atmosphere_test` fails if a script of a web build names such a class. That fix is newer than the export.

## Faster web clouds (31 Dec 2026)

Jyve's browser, about 1920 x 965: 60 fps without the web clouds, 12 to 13 with them, atmosphere (H) on or off. What costs is the number of rays, each of which works out sunlight at every step inside a cloud.

- **`bolSpread`** (new in the copy of WebSDFCloud, off by default): `web_cloud_march` draws a quarter of the picture each frame, a different one of each 2 x 2 pixels, into a small viewport.
  `web_cloud_resolve` puts it into the whole picture and keeps the rest from last frame, moved to where it is now. The rough depth for mountains in cloud is still drawn whole. The renderer goes back to
  whole frames by itself while a dust wall, fog lights or pushers are there, as those change too fast for it.
- **Web builds** use it at 0.5 of the screen's size instead of 0.75, so a frame has a ninth as many lit rays as before. The desktop is as it was. `-- --as-web` gives the desktop the web's clouds.
- **`textureLod`** instead of `texture` in the clouds' loops: the same picture (no mipmaps), and browsers on Windows need not work out slopes inside loops.
- **Measured** with software rendering, clouds alone at 960 x 540, less an all but empty frame: 47 to 70 ms before; 21 to 30 with `bolSpread` at 0.75; 10 to 15 at 0.5.
- **Look:** at 0.75 hardly different; at 0.5 the edges are softer, a little more so while turning.
- **Tried and left out:** a shorter draw distance (30 km for 45: no gain); LOW quality (little gain, and different shapes); sunlight at every second step (no gain, blotchy).
- **The flat grey-green patches with H on** are the atmosphere's own sky between the clouds. Far clouds fade to a fixed light blue, not to that sky's colour, which makes it stand out.

Not checked: a browser, a real GPU, a phone, an export.

## Rain, wet ground and storms (2 Jan 2027)

`web_clouds` and `web_shared` are WebSDFCloud's again, from commit de61038 there, which takes in all the changes listed above for the copy. Nothing is changed here any more.

- **R** goes through dry, drizzle, steady rain, a downpour and thunderstorms; **K** through one thunderstorm, a wall of them, a cold front (clear air before it) and none. Both turn the web clouds on.
  A storm starts 15 to 22 km ahead and grows for 40 s. Flying into rain or cloud leaves drops on the camera (`WebCloudLens` in `demo/web_clouds.tscn`).
- **Wet ground:** the clouds' rain map is handed to `NoiseTerrain.set_rain()` each frame. The addon needs nothing of the clouds: any map in that form will do. Without rain it is one comparison in the shader.
  The ground gets darker and smoother, has puddles where it is flat, and shines toward the sun where sunlight gets through the clouds. `light()` in `terrain.gdshader` has no highlights otherwise.
- **Drying trail:** nothing is remembered. The shader looks where the weather was over the last 10 minutes (6 km at most) from how fast it moves. So a storm that turns leaves its trail on the wrong side.
- **Reflections** are dimmed by how much sky the clouds hide. Without that, wet ground under a storm came out paler than dry ground.
- **Steady 30 fps** in web builds and on phones while the web clouds are on (`web_fps` on the `WebClouds` node): a cap, and coarser clouds while frames run late.
- **The quarter picture** of web builds carries the rain too. It pauses while a storm of K is there.
- Trees are darkened under cloud like everything else, but they don't look wet.

Checked on Godot 4.8 with software rendering: Compatibility and Forward+, with and without the atmosphere; the detailed ground only for errors; `web_clouds_test`, `water_test`, `about_test`, `web_atmosphere_test`; a web export
in Chrome, where the shaders compile. Not checked: speed on a real graphics card, a phone.

## Steadier web clouds (2 Jan 2027)

`web_clouds` and `web_shared` copied again from WebSDFCloud's `steady-work` branch. Nothing is changed in the copy.

- **Less at once:** the rain's picture is worked out a quarter a frame, its map in strips, and storms (K) keep the quarter picture on the web.
- **Clouds behind mountains** are skipped: `demo/web_clouds.gd` gives the clouds `terrain.settings.height`. Measured 20 m above the ground at 18 random places: 12% less for the clouds on average, 31% at best, nothing from high up.
  Pictures with and without it showed no holes at the mountains' outlines.
- **The 30 fps hold** lowers the clouds' resolution only, never their quality, and the 3D view's (down to 60%) when the land is what is slow.
- **Leaving a cloud** no longer leaves its inside on screen for a second in web builds, and wisps at the camera (`WebCloudVeil` in `demo/web_clouds.tscn`) hide the last rough frames.
- **The desktop** draws the clouds at half the screen's size now, as it was 0.75.

Checked with software rendering only: Compatibility, and Chrome with a web export. Not checked: speed on a real graphics card, a phone.
