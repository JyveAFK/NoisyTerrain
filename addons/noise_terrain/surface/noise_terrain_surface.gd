class_name NoiseTerrainSurface
extends Resource
## Detailed ground surfaces: the list of layers and how they are mixed. The plan is in planTextures.md.
## Put one in the `surface` slot of a NoiseTerrain to turn the detailed ground on.

## The most layers the bake shader takes. The same number is in surface_bake.gdshader.
const MAX_LAYERS: int = 8

## What get_light() caps the settings at: 120 MB of tiles, in textures of 3960 pixels: some phones take no more than 4096.
## 512-pixel layers, few tiles and samples.
const LIGHT_SLOTS: int = 15
const LIGHT_TEXTURE: int = 512
const LIGHT_TILES: int = 2
const LIGHT_SAMPLES: int = 2

## The order matches surface_debug in terrain.gdshader.
enum DebugView { OFF, LEVELS, STAND_INS }

@export var layers: Array[NoiseTerrainSurfaceLayer] = []
## Pixels across one layer's texture.
@export_enum("512:512", "1024:1024", "2048:2048") var texture_size: int = 1024
## Finer steps in the baked tiles, for twice the memory. The difference is hard to see.
@export var half_float: bool = false

@export_group("Tiles")
## How far the detail reaches (m). It fades to plain ground over the last third.
@export_range(100.0, 900.0) var reach: float = 900.0
## Tiles made per frame at most. More catches up sooner after a turn, fewer keeps the frame rate steadier.
@export_range(1, 32) var tiles_per_frame: int = 4
## Tiles kept, each way. A view needs up to 256, and a full turn about 900: with 32 x 32 (545 MB, or twice that with half_float)
## nothing is made again when you turn back. 24 x 24 takes 306 MB, 16 x 16 136 MB. With fewer than the view needs, the ground gets a
## little coarser. 10 is the least for the full reach.
@export_enum("10 x 10:10", "12 x 12:12", "15 x 15:15", "16 x 16:16", "24 x 24:24", "32 x 32:32") var atlas_slots: int = 32
## Most samples along the ground per pixel, taken where it is seen at a slant. More keeps low views sharper, and costs drawing time.
@export_enum("1:1", "2:2", "4:4") var slant_samples: int = 4
## For finding faults. LEVELS: each level of detail in its own colour. STAND_INS: red where a coarser tile stands in for one
## that is still missing.
@export var debug_view: DebugView = DebugView.OFF

@export_group("Mixing")
## How much the layers' own heights decide which one shows where they meet: 0 = a plain fade,
## 1 = stones stand out of the sand.
@export_range(0.0, 1.0) var height_blend: float = 1.0
## How sharp the edges between two layers are.
@export_range(1.0, 16.0) var sharpness: float = 5.0
## How ragged the edges of a surface are, in parts of the width it thins out over. 0 = smooth outlines.
@export_range(0.0, 1.5, 0.05) var edge_wander: float = 0.8
## Strength of all bumps.
@export_range(0.0, 3.0) var bump_strength: float = 1.0

@export_group("Patches")
## Decides which surface is where. Empty = a default made from the next two.
@export var patch_noise: FastNoiseLite
@export var patch_seed: int = 1
## Metres across one patch, roughly.
@export var patch_size: float = 40.0


## A copy with the caps above, for the LIGHT profile. It shares the layers. Changes made to this one later don't reach it.
func get_light() -> NoiseTerrainSurface:
	var resLight: NoiseTerrainSurface = duplicate()
	resLight.texture_size = mini(texture_size, LIGHT_TEXTURE)
	resLight.half_float = false
	resLight.atlas_slots = mini(atlas_slots, LIGHT_SLOTS)
	resLight.tiles_per_frame = mini(tiles_per_frame, LIGHT_TILES)
	resLight.slant_samples = mini(slant_samples, LIGHT_SAMPLES)
	return resLight


## The patch noise to use. Get it once and keep it: it is made anew each time if the slot is empty.
func make_patch_noise() -> FastNoiseLite:
	if patch_noise != null:
		return patch_noise
	var objNoise: FastNoiseLite = FastNoiseLite.new()
	objNoise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	objNoise.seed = patch_seed
	objNoise.frequency = 1.0 / maxf(patch_size, 0.1)
	objNoise.fractal_octaves = 4
	return objNoise
