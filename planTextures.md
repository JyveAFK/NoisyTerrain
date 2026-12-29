# plan.md: detailed ground surfaces for NoisyTerrain (Godot 4.8)

**Decided by the owner, 25 Dec 2026: noise-made surfaces only.** Skip everything below about scanned surfaces, image slots and
`surface_scanned.tres`.

Revision 3, 25 Dec 2026. For the agent that builds it. Replaces revision 2, which was written
before anyone had looked at the current code.

**What changed from revision 2**

- It is an **option inside NoisyTerrain**, not a separate addon or a fork (section 2).
- Both **scanned and noise-made** surfaces are supported, and can be mixed (section 5).
- Tiles are baked with Godot 4.8's `DrawableTexture2D`, not SubViewports. Tested, see section 9.
- Revision 2 said to feed the shader "the same noise textures" as the CPU. That can't work:
  NoisyTerrain has no such textures (section 4.3).
- Page sizes are now powers of two, which makes the floating origin almost free (section 4.1).
- The performance target is a GTX 1070, not an RTX 4090.

## 1. What we are making

Reference: the video in https://x.com/TheRealEricHu/status/2120891781994934731. Nobody working on this
plan has seen the video play or read the post; it is based on five screenshots from the owner. They are
not in the repository, as they are someone else's: ask for them.

**What they show.** A low camera over bare hills. The ground goes from loose angular rocks, to
red sandy gravel with scattered stones, to grey stone slabs with dark cracks. Changes take several
metres, and stones appear to thin out over the sand rather than fade like a photo dissolve. Colour changes with
the surface. The outlines of hills are smooth, so the relief looks like shading, not geometry.

**How it appears to work.** Three debug pictures are on screen:

| On-screen label | Meaning |
| --- | --- |
| `Feedback buffer / 168 × 95` | A tiny render in which each pixel says which ground tile it needs, and how fine |
| `Terrain cache / Color / 256/256` | An atlas of 16 x 16 ready-made ground tiles, refilled as the camera moves |
| `Tileset 254 / lookup slot + mip` | A map from a place in the world to its tile in the atlas: fine near the camera, coarse further out |

This is a *runtime virtual texture*. Surfaces are mixed once, when a tile is made, and the terrain shader
only looks the result up. So a tile can afford many layers and careful blending.

**Goal.** Close-up ground in NoisyTerrain that reads as distinct surfaces flowing into each other,
with the bumps in the normals, at a cost per pixel that does not grow with the number of surfaces.

**Not in scope.** Real displacement, collision for small stones, a painting tool.

## 2. Option or fork: option

Reasons, from the code at commit `744785b`:

- `fields` is a precedent: an empty resource slot on `NoiseTerrain`, where empty leaves the cells byte
  for byte as before. This feature gets a slot of its own in the same style.
- `swap_style = FADE` is a precedent for compiling shader code in only when it is wanted
  (`#define SWAP_FADE` in `_make_materials()`).
- No change is needed to cells, trees, water, level of detail or swapping. Existing files that change:
  `noise_terrain.gd` (a slot and a few calls), `terrain.gdshader` (one guarded block),
  `noise_terrain_settings.gd` (one optional hook) and the docs.
- A fork would need every later terrain fix copied over by hand, as FloatingIslands does now.

**Rules that keep it an option**

1. Slot empty: no new textures, no per-frame work, and compiled terrain shader code without the new block.
2. New code lives in `addons/noise_terrain/surface/`.
3. `noise_terrain.gd` grows by about 60 lines at most. It is already over 2,200.

**Fork only if** stage 3 shows that rule 1 can't be kept, or that the cells themselves must change. Stop
and tell the owner why first. The fork would be a new project that uses the addon unchanged.

## 3. Ground rules for this repo

- Read `CLAUDE.md`, `CODEMAP.md` and `HANDOFF.md` first. Update CODEMAP.md in any PR that adds or changes a
  script's purpose, and add a section to HANDOFF.md on what was checked and what was not.
- **Never push to `main`.** One branch and pull request per stage; the owner reviews and merges.
- Godot 4.8 stable only.
- Naming in **new** scripts: camelCase with a type prefix (`intSlot`, `fltPageSize`, `bolReady`, `strName`,
  `vc2Corner`, `vc3Position`, `dicSlots`, `colTint`, `nodTerrain`, `resLayer`, `objBaker`; arrays end in
  `Array`: `intSlotArray`). Function and signal names stay in Godot style. **Do not rename anything
  in existing files**, and follow their style when editing them.
- Anything slow shows progress: stage, current item, count or per cent, and console lines starting `[NoiseTerrain]`.
- Never create or change the WorldEnvironment.

## 4. Design

```
NoiseTerrain (slot: surface)
   |  camera, origin, settings
   v
Page picker ----> Page cache ----> Field patches ----> Tile baker
which tiles       which slot,      11 x 11 samples     blit shader mixes the layers
are wanted        what to drop     (worker threads)    into two atlases at once
                      |                                     |
                      v                                     v
                Lookup texture ----------------> terrain.gdshader (guarded block)
```

New files in `addons/noise_terrain/surface/`:

| File | Job |
| --- | --- |
| `noise_terrain_surface.gd` (`NoiseTerrainSurface`, Resource) | The option: list of layers, quality, distances |
| `noise_terrain_surface_layer.gd` (`NoiseTerrainSurfaceLayer`, Resource) | One surface: source, size, height, tint, where it goes |
| `surface_library.gd` | Turns layers from either source into the same packed texture arrays, with a disk cache |
| `surface_pages.gd` | Picks pages, gives out slots, writes the lookup. Plain logic, no drawing, so it can be tested headless |
| `surface_baker.gd` | Field patches and blits |
| `surface_bake.gdshader`, `surface_noise.gdshader` | Mix layers into a tile; make noise layers |
| `surface_lookup.gdshaderinc` | Lookup code for `terrain.gdshader` or a project's own ground shader |
| `surface_debug.gd` | The three debug pictures |

### 4.1 Pages

- Level `k` has square pages `2^k` metres wide. Start with 8 levels: 1 m to 128 m.
- A tile is 256 px plus a 4 px border on each side (264 px), so the finest is about 4 mm per pixel.
- Each level keeps a 16 x 16 window of pages round the camera, addressed by `page mod 16`, so nothing
  shifts when the camera moves. Reach: about 1 km each way.
- Page identity on the CPU is `(level, x, z)` in whole numbers, in world coordinates.

**Floating origin.** The terrain moves by whole cells of 4096 m. The widest window is 128 x 16 = 2048 m, which
divides 4096, so a shift changes no `page mod 16` address and the lookup texture stays valid. `cell_size` is a setting,
so check at start-up that it is a multiple of 2048; if not, pass each level a wrapped offset from
`_push_origin()`, as `origin_wrap` does for the water.

### 4.2 Atlases and lookup

Two atlases drawn in one go. **Both must have the same size and format** (a rule of `blit_rect_multi`).

| | R | G | B | A |
| --- | --- | --- | --- | --- |
| Colour atlas | albedo r | albedo g | albedo b | share of own colour (4.5) |
| Relief atlas | slope x | slope z | roughness | cavity |

| Profile | Slots | Format | Memory for both |
| --- | --- | --- | --- |
| FULL | 16 x 16 | `RGBAH`, slopes stored signed | about 285 MB |
| LIGHT | 8 x 8, one level coarser | `RGBA8`, slopes packed as `s * 0.5 + 0.5` | about 36 MB |

Offer RGBA8 on FULL too (about 143 MB) and use it if no difference shows.

By estimate, a 1080p view at eye height wants roughly 100 tiles, so 256 slots leave room for turning round.
Measure this in stage 2.

The lookup is a 16 x 16 x 8 `Texture2DArray` (RGBA8, nearest) made with `ImageTextureLayered`: slot x, slot y, level
really stored, valid. The CPU always writes the best tile *available*, so while a fine tile is being made the
entry points to a coarser one. Nothing valid means today's ground is drawn.

### 4.3 Field patches: how a tile knows what ground it is on

Heights and moisture come from `NoiseTerrainSettings` in GDScript: FastNoiseLite, curves, overrides, and
**subclasses with their own shape**. A shader can't repeat that. So for each tile a worker thread samples
the settings on a coarse grid and hands the baker a tiny texture:

- 11 x 11 samples: 8 steps across the page plus one extra on each side. Samples sit on world-aligned
  positions, so neighbouring tiles of the same level agree along their edge.
- Channels: height, steepness, moisture, patch noise.
- Take steepness over a fixed 15 m, as tree placement does. Over the page's own step, each level would
  give a different answer and surfaces would change as you approach.
- Patch noise is a new FastNoiseLite, tens of metres across. It makes the bands of rock, gravel and slab
  within one biome.
- Use `settings.thread_copy()` in the worker; HANDOFF.md explains why.

Overrides, DownhillTerrain-style worlds and valley shapes then work with no extra code. Add one hook to the settings
for games that place a surface themselves (a road verge, a village square):

```gdscript
## Extra weight for surface layers here, by layer name. Empty = leave it to the layers' own rules.
func surface_override(_x: float, _z: float) -> Dictionary:
	return {}
```

Skip it unless the subclass overrides it, as `_has_own_tree_moisture()` does.

**Cost, measured:** 0.55 ms per tile for one height and one moisture per sample, on one thread of a slow cloud
machine. Steepness adds two more heights per sample, so expect about 1.5 ms. The tile workers compete with the
cell builders, so they must obey `NoiseTerrainPacer`, and cells come first.

### 4.4 Mixing layers in a tile

Each layer's weight `w` comes from its placement rules (soft ranges for height, steepness, moisture and patch noise).
Then the layers' own heights decide who wins, so stones stand out of sand and sand fills cracks:

```
b_i = w_i * mix(1.0, pow(h_i, sharpness), heightBlend)
w_i = b_i / sum(b)
```

A layer with weight 0 must add nothing, and a layer on its own must come through unchanged.

Mix **slopes**, not normals: slopes add up correctly, while mixed normals go flat. Each layer stores its slope; the tile
stores the sum of `w_i * slope_i * layerHeight / layerSize`. If transitions look flat, try the slope of the mixed
height instead (three times the samples, which a bake can afford) and note which was kept.

Also in the bake:

- Break up repetition in natural layers (random offset and turn per patch, blended). Never for slabs or tiles.
- Fade slopes on coarse levels and raise roughness to match, or distant ground will sparkle.
- Work out where each layer's texture starts on the CPU, in 64-bit, per tile
  (`fposmod(page_x * page_size, layer_size)`). Large world positions in a shader would shimmer.

### 4.5 In the terrain shader

One block under `#ifdef SURFACE_DETAIL`, replacing only the "fine bumps" and the plain ground colour:

1. Pick the level from the pixel's size on the ground (`dFdx` / `dFdy` of `world_pos.xz`). Take these before
   any branch.
2. One lookup, then one sample from each atlas with `textureLod(..., 0.0)`. On FULL, also blend to the next level.
3. Add the slope to the ground's own normal:
   `n = normalize(vec3(n.x / n.y - slope.x, 1.0, n.z / n.y - slope.y))`
4. Colour: the alpha channel says how much the surface keeps its own colour. At 0 it only varies the biome colour
   (grassland stays green); at 1 it shows its own (red gravel).
5. Fade to today's look over the last third of the reach.

**Keep everything after that as it is, on top:** farm fields, forest floor and canopy tint, beach, snow, tree shade, wet ground,
cloud shadows. The existing rock colour on steep slopes stays too, with rock detail bumps under it. Tiles are laid from above and
stretch on cliffs, so fade the detail out on very steep ground.

`_make_materials()` only prepares the shader when `terrain_material` is empty, and swaps in a copy for FADE. Turn that
into one helper that adds any mix of `SWAP_FADE` and `SURFACE_DETAIL`. A project with its own ground material includes
`surface_lookup.gdshaderinc` instead, as with fields.

### 4.6 Choosing pages

**First: on the CPU.** For each level, take the pages in view, in the distance band where that level's pixels match the screen's.
Distance includes camera height, so flying high asks only for coarse tiles. Order: coarsest missing
first, then nearest. Bake a few per frame (start with 4; 1 without threads). Keep a tile for a minimum time before it can be dropped,
so turning round does not empty the cache.

**Later, only if needed: the feedback buffer** from the video. It asks for exactly what is visible, but needs a second small
render of the terrain and reading it back from the GPU. Reading back stalls unless
`RenderingDevice.texture_get_data_async` is used, which Compatibility and the web do not have.

## 5. Surfaces: scanned and noise-made

Each layer picks its own source, and one list can mix them. Both end up as the same packed arrays, so
nothing after `surface_library.gd` knows the difference.

| | Noise-made (default) | Scanned |
| --- | --- | --- |
| From | `surface_noise.gdshader`, drawn on the GPU at start-up | Image files: colour, normal, height, roughness |
| Look | More stylised, any colour, endless variety | Closest to the video |
| Size on disk | None | Several MB per layer |
| Repo | In the addon, always works | In `demo/` or the game, never in the addon |

Packed arrays, all slices the same size (1024 px on FULL, 512 px on LIGHT, with mipmaps):

- Array A: albedo rgb, height.
- Array B: slope x, slope z, roughness, cavity.

**Noise recipes to start with** (each must tile exactly):

| Layer | Recipe |
| --- | --- |
| Loose rock | Voronoi cells as tilted, flat-topped lumps in 2 or 3 sizes |
| Gravel | Small Voronoi domes over fine noise, thinned out by a second noise |
| Slabs | Warped Voronoi or offset rows; distance to the edge makes cracks; each slab slightly tilted |
| Fine rock and soil | Ridged noise at low strength; the fallback everywhere |

Colour comes from height and cavity through a gradient the owner can edit.

**Scanned sets.** ambientCG and Poly Haven publish theirs as CC0; check each item's page and list what was used in a
`CREDITS.md`. Needed: loose angular rock, red gravel, slabs or cracked bedrock, fine grey rock.

- Accept OpenGL normal maps, with a "flip green" tick box for DirectX ones.
- Slope from a normal map is `-n.xy / n.z`. Check the direction with a light from one side: bumps must not look like dents.
- Resize to the array size. A missing map gets a sensible stand-in and a warning.
- Missing files: use the noise layer of the same kind and say so in the console. Never fail.
- If downloads are blocked where you work, finish with noise layers and ask the owner to supply files. Do not hold up a stage for it.

Packing results go in a cache under `user://`, filed by a hash of the settings and a version number, as `TreeBakeCache` does.
Show progress per layer.

Ship two ready-made sets, `surface_noise.tres` and `surface_scanned.tres`, with the same four surfaces and placement
rules, and a demo key that switches between them.

## 6. Settings the owner sees

On `NoiseTerrain`: **Surface detail > `surface`** (`NoiseTerrainSurface`, empty = off).

On `NoiseTerrainSurface`: `layers`, `reach` (m), `sharpness`, `bump_strength`, `tiles_per_frame`, `atlas_slots`,
`half_float`, `anti_tiling`, `debug_view`.

On each layer: name, source (noise or scanned), noise recipe or image slots, size (m), bump height (m), tint, own-colour share,
and a soft range for each of height, steepness, moisture and patch noise.

LIGHT caps the values, as it does for cells.

## 7. Stages

One pull request each, and each ends with something to look at.

1. **Surfaces on a flat square.** The library with two noise layers and one scanned layer (or a stand-in), the bake shader, one fixed
   set of tiles in a test scene with a low sun. *Shows: the look, before any streaming work.* Get the owner's opinion here.
2. **Pages.** Levels, cache, lookup, CPU picker, the three debug pictures, still in the test scene. Fly around: no holes.
3. **Into NoisyTerrain.** The `surface` slot, field patches, shader block, floating origin, pacer. Confirm "option, not fork".
4. **All four surfaces from both sources.** Placement rules, anti-tiling, the two ready-made sets, side-by-side shots against the reference.
5. **LIGHT and web.** Compatibility, a real browser, memory. Decide with the owner whether it is on or off by default there.
6. **If wanted.** Feedback buffer, parallax close to the camera, real stone meshes on loose rock.

## 8. Checks

- [ ] `surface` empty: cells byte for byte the same, the same pixels in `screenshot.gd`, and every existing test gives the same result.
- [ ] Loose rock, gravel and slabs can be told apart in plain grey under a low sun, from either source.
- [ ] No lines at tile, level or cell edges, with INSTANT, FADE and EASE.
- [ ] No holes at 120 m/s and 916 m/s (the speeds used in HANDOFF.md). Coarser for a moment is fine.
- [ ] Nothing jumps when the origin shifts.
- [ ] Trees, farm fields, snow, beaches and cloud shadows look right on top.
- [ ] A subclass of the settings and a cell override both get matching surfaces.
- [ ] Turning round and back does not re-bake what was just seen.
- [ ] `frame_rate_test.gd` shows no more late frames than before.

New tests: `tools/surface_pages_test.gd` (headless: slots, dropping, lookup, origin shift; fails with an exit code) and
`tools/surface_bake_test.gd` (needs a display: known values in, the same values out, in both renderers).

**Speed goals on a GTX 1070 at 1080p:** at most 1 ms more for drawing the ground, and at most 1 ms of baking in a frame. These are
targets, not predictions. A cloud sandbox has no graphics card, so put timings on the HUD and ask the owner to read them.

## 9. Already tested

Godot 4.8 stable, software rendering, Forward+ and desktop Compatibility, 25 Dec 2026:

| Question | Result |
| --- | --- |
| Can one blit fill two atlases? | Yes, both renderers |
| Do other tiles survive later blits? | Yes, both renderers |
| Can the bake shader read a `sampler2DArray` and a small float texture? | Yes, both renderers |
| Several tiles in one frame from one material, changing its uniforms between blits? | Works, both renderers |
| Negative values in `RGBAH`? | Kept, both renderers |
| Does a spatial shader get the values back unchanged? | Yes for `RGBAH` and `RGBA8` |

**Traps found**

- **Always write `render_mode blend_disabled;` in blit shaders.** The docs call it the default, but Compatibility
  blended by alpha without it: values came out multiplied by alpha, and a target with alpha 0 was not written at all. With the line,
  both renderers were exact.
- `RGBA8_SRGB` textures come back still sRGB-encoded in a spatial shader. Use `RGBAH` or `RGBA8`, or
  give the sampler `source_color`.
- `RGBA8` can't hold negative numbers, so slopes must be packed.
- `blit_rect` and `blit_rect_multi` are marked experimental in 4.8. Keep every call inside `surface_baker.gd`, so that a
  SubViewport version could replace it.

**Not tested:** a real graphics card, a browser, `RGBAH` as a drawing target on the web, blits at full atlas size, blit speed.

The core that worked:

```glsl
shader_type texture_blit;
render_mode blend_disabled; // Needed: see the traps above.
uniform sampler2DArray layers : repeat_enable, filter_linear_mipmap;
uniform sampler2D fields : filter_linear; // The field patch.

void blit() { // UV runs 0 to 1 across the tile, border included.
	COLOR0 = vec4(texture(layers, vec3(UV * 3.0, 1.0)).rgb, 1.0); // Colour atlas.
	COLOR1 = vec4(-0.75, 0.2, 0.9, texture(fields, UV).r); // Relief atlas.
}
```

```gdscript
var texColour: DrawableTexture2D = DrawableTexture2D.new()
texColour.setup(4224, 4224, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH, Color(0, 0, 0, 0))
# texRelief is set up in the same way. The sources array needs at least one texture.
texColour.blit_rect_multi(Rect2i(vc2Slot * 264, Vector2i(264, 264)), [texWhite] as Array[Texture2D],
		[texRelief] as Array[DrawableTexture2D], Color.WHITE, 0, matBake)
```

## 10. Still unknown

1. Whether the video's surfaces are scans, what places them, and which engine it uses.
2. Whether 1 m pages are fine enough on foot, or finer than a flying camera needs. Easy to change.
3. How much the tile workers slow cell building on the owner's machine.

## 11. Further reading

- Drawing into textures: `DrawableTexture2D` and "Texture blit shaders" in the Godot 4.8 docs
- Mixing layers by height: https://www.gamedeveloper.com/programming/advanced-terrain-texture-splatting
- Virtual textures: search for "Sparse Virtual Textures" by Sean Barrett, and "Adaptive Virtual Texture Rendering in Far Cry 4"
