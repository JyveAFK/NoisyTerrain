class_name NoiseTerrainSurfaceLayer
extends Resource
## One ground surface, such as loose rock or stone slabs: what it is made from, how big and bumpy it
## is, its colours, and where it goes. List some in NoiseTerrainSurface's `layers`.

enum Source { NOISE, SCANNED }
## What a noise-made surface looks like. The order matches the RECIPE_ numbers in surface_noise.gdshader.
enum Recipe { LOOSE_ROCK, GRAVEL, SLABS }

@export var layer_name: String = "Surface"
@export var source: Source = Source.NOISE
## Metres covered by one repeat of the texture.
@export_range(0.5, 32.0, 0.1) var size: float = 4.0
## How much of its own colour the surface keeps. 0 = it only makes the ground's own colour lighter and
## darker, 1 = it shows its own colour.
@export_range(0.0, 1.0) var own_colour: float = 1.0
@export var tint: Color = Color.WHITE

@export_group("Noise-made")
## Also used in place of a scanned surface whose files are missing.
@export var recipe: Recipe = Recipe.LOOSE_ROCK
## Metres from the lowest to the highest point of a noise-made surface.
@export_range(0.0, 1.0, 0.005) var bump_height: float = 0.14
@export var noise_seed: int = 1
## Colours from the bottom of the gaps (left) to the palest stones (right). Empty = the recipe's own.
@export var gradient: Gradient

@export_group("Scanned")
@export_file("*.png", "*.jpg", "*.jpeg", "*.webp") var colour_image: String = ""
@export_file("*.png", "*.jpg", "*.jpeg", "*.webp") var normal_image: String = ""
@export_file("*.png", "*.jpg", "*.jpeg", "*.webp") var height_image: String = ""
@export_file("*.png", "*.jpg", "*.jpeg", "*.webp") var roughness_image: String = ""
## Tick for DirectX normal maps (green points down). Leave off for OpenGL ones.
@export var flip_green: bool = false
## Strength of the scan's bumps. 1 = as scanned.
@export_range(0.0, 4.0, 0.05) var normal_strength: float = 1.0

@export_group("Where it goes")
## The surface shows where the patch noise (0 to 1) is between these two...
@export_range(-1.0, 2.0, 0.01) var patch_from: float = -1.0
@export_range(-1.0, 2.0, 0.01) var patch_to: float = 2.0
## ...and thins out over this much beyond them.
@export_range(0.001, 1.0, 0.001) var patch_soft: float = 0.1


## The recipe's own colours, used while `gradient` is empty.
func get_gradient() -> Gradient:
	if gradient != null:
		return gradient
	var objGradient: Gradient = Gradient.new()
	match recipe:
		Recipe.LOOSE_ROCK:
			objGradient.offsets = PackedFloat32Array([0.0, 0.3, 0.36, 0.7, 1.0])
			objGradient.colors = PackedColorArray([Color(0.17, 0.12, 0.10), Color(0.40, 0.29, 0.23),
				Color(0.31, 0.27, 0.24), Color(0.47, 0.42, 0.38), Color(0.64, 0.58, 0.52)])
		Recipe.GRAVEL:
			objGradient.offsets = PackedFloat32Array([0.0, 0.3, 0.36, 0.7, 1.0])
			objGradient.colors = PackedColorArray([Color(0.30, 0.19, 0.15), Color(0.52, 0.385, 0.315),
				Color(0.34, 0.26, 0.22), Color(0.50, 0.41, 0.35), Color(0.64, 0.56, 0.49)])
		Recipe.SLABS:
			objGradient.offsets = PackedFloat32Array([0.0, 0.3, 0.36, 0.7, 1.0])
			objGradient.colors = PackedColorArray([Color(0.15, 0.13, 0.11), Color(0.36, 0.31, 0.25),
				Color(0.34, 0.33, 0.29), Color(0.47, 0.45, 0.40), Color(0.60, 0.58, 0.52)])
	return objGradient
