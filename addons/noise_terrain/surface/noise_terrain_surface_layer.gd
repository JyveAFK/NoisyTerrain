class_name NoiseTerrainSurfaceLayer
extends Resource
## One ground surface, such as loose rock or stone slabs, made from noise: its recipe, how big and bumpy it
## is, its colours, and where it goes. List some in NoiseTerrainSurface's `layers`.

## What a noise-made surface looks like. The order matches the RECIPE_ numbers in surface_noise.gdshader.
enum Recipe { LOOSE_ROCK, GRAVEL, SLABS, FINE_ROCK, GRASS }

## How the repeats of the texture are hidden. The order matches the BREAK_ numbers in surface_bake.gdshader.
## MIX: patches are shifted, turned and mixed into each other. For loose ground.
## CUT: patches are only shifted, with a crack between them. For slabs, whose rows must keep their direction.
enum BreakUp { NONE, MIX, CUT }

@export var layer_name: String = "Surface"
## Metres covered by one repeat of the texture.
@export_range(0.5, 32.0, 0.1) var size: float = 4.0
@export var break_up: BreakUp = BreakUp.MIX
## Metres across one of those patches. Best at about half of `size` for MIX and all of it for CUT.
@export_range(0.25, 32.0, 0.05) var break_size: float = 2.0
## How much of its own colour the surface keeps. 0 = it only makes the ground's own colour lighter and
## darker, 1 = it shows its own colour.
@export_range(0.0, 1.0) var own_colour: float = 1.0
@export var tint: Color = Color.WHITE

@export_group("Shape and colours")
@export var recipe: Recipe = Recipe.LOOSE_ROCK
## Metres from the lowest to the highest point.
@export_range(0.0, 1.0, 0.005) var bump_height: float = 0.14
@export var noise_seed: int = 1
## Colours from the bottom of the gaps (left) to the palest stones (right). Empty = the recipe's own.
@export var gradient: Gradient

@export_group("Where it goes")
## The surface shows where the patch noise (0 to 1) is between these two...
@export_range(-1.0, 2.0, 0.01) var patch_from: float = -1.0
@export_range(-1.0, 2.0, 0.01) var patch_to: float = 2.0
## ...and thins out over this much beyond them.
@export_range(0.001, 1.0, 0.001) var patch_soft: float = 0.1
## The same for the ground's height (m)...
@export var height_from: float = -10000.0
@export var height_to: float = 10000.0
@export var height_soft: float = 20.0
## ...for how steep it is (degrees, 0 = level)...
@export_range(-10.0, 100.0, 0.5) var steep_from: float = -10.0
@export_range(-10.0, 100.0, 0.5) var steep_to: float = 100.0
@export_range(0.1, 45.0, 0.1) var steep_soft: float = 6.0
## ...and for moisture (0 = desert, 1 = forest; grass starts at about 0.4). Where no surface goes, the terrain's own ground shows.
@export_range(-1.0, 2.0, 0.01) var moist_from: float = -1.0
@export_range(-1.0, 2.0, 0.01) var moist_to: float = 2.0
@export_range(0.001, 1.0, 0.001) var moist_soft: float = 0.05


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
		Recipe.FINE_ROCK:
			objGradient.offsets = PackedFloat32Array([0.0, 0.3, 0.36, 0.7, 1.0])
			objGradient.colors = PackedColorArray([Color(0.17, 0.15, 0.13), Color(0.36, 0.32, 0.27),
				Color(0.29, 0.28, 0.26), Color(0.46, 0.45, 0.41), Color(0.61, 0.60, 0.56)])
		Recipe.GRASS:
			objGradient.offsets = PackedFloat32Array([0.0, 0.3, 0.36, 0.7, 1.0])
			objGradient.colors = PackedColorArray([Color(0.13, 0.11, 0.08), Color(0.30, 0.25, 0.17),
				Color(0.20, 0.25, 0.10), Color(0.40, 0.46, 0.20), Color(0.66, 0.64, 0.38)])
	return objGradient
