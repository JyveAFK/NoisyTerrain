class_name NoiseTerrainTree
extends Resource
## Another kind of tree to mix in with NoiseTerrain's own: put one or more in its `tree_mix`. They grow
## in the same woods, on the same spots; each spot is one kind or another. Every kind has its own
## model, height and distant cards (baked at start-up), and is one or two more things to draw in every
## cell with trees, so a few kinds are plenty.

## Which built-in tree to use when mesh is empty.
@export var preset: NoiseTerrain.TreePreset = NoiseTerrain.TreePreset.SMALL_TREE
## Your own model instead: about 1 unit tall, base at the origin, as for NoiseTerrain.tree_mesh.
@export var mesh: Mesh
## Part of all trees that are this kind. What the kinds in tree_mix leave over is the terrain's own tree.
@export_range(0.0, 1.0) var share: float = 0.25
## Metres. Each tree is up to 30% shorter or taller, as with tree_height.
@export_range(0.5, 60.0, 0.1, "or_greater") var height: float = 7.0
## Real shadows from the models, when tree_shadows is on too. Small ones are cheaper without: the shade
## painted on the ground is there anyway.
@export var shadows: bool = true
