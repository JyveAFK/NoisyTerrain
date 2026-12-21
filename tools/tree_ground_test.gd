extends SceneTree
## Headless checks of trees and the ground under them:
##  - your own tree_moisture(): thin hedgerows on dry ground get their trees,
##  - ground colours read from the tree: green under green trees, brown under bare ones, also
##    when the colours come from a leaf texture with gaps.
## Run: godot --headless --path . -s tools/tree_ground_test.gd


class Hedgerows extends NoiseTerrainSettings:
	func moisture(_x: float, _z: float) -> float:
		return 0.2 # Too dry for forest everywhere...

	func tree_moisture(x: float, _z: float) -> float:
		return 0.9 if fposmod(x, 100.0) < 6.0 else 0.2 # ...but hedges 6 m wide, 100 m apart.


func _init() -> void:
	_run()


func _run() -> void:
	var failures: int = 0

	# 1. Hedgerows. With forest everywhere the same ground would hold all; hedges cover 6% of it.
	var hedges: int = await _count_trees(Hedgerows.new())
	print("hedgerows on dry ground: %d trees (at least 3000 wanted)" % hedges)
	if hedges < 3000:
		failures += 1

	# 2. Colours of the built-in trees, bare wood, and leaf cards.
	for i: int in ImpostorTestTrees.PRESETS.size():
		failures += _check(ImpostorTestTrees.PRESETS[i], ImpostorTestTrees.preset(i), true)
	failures += _check("bare tree", _plain(Color(0.45, 0.36, 0.28), null), false)
	var leaves: Image = Image.create(16, 16, false, Image.FORMAT_RGBA8)
	leaves.fill(Color(1.0, 0.0, 0.0, 0.0)) # The gaps are red, and must not count.
	leaves.fill_rect(Rect2i(0, 0, 8, 16), Color(0.25, 0.5, 0.15, 1.0))
	failures += _check("leaf texture", _plain(Color.WHITE, ImageTexture.create_from_image(leaves)), true)
	print("tree ground test: %s" % ("PASSED" if failures == 0 else "%d FAILED" % failures))
	quit(0 if failures == 0 else 1)


func _count_trees(settings: NoiseTerrainSettings) -> int:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	settings.dune_height = 0.0
	terrain.settings = settings
	await settings.prepare()
	terrain._indices = NoiseTerrain._make_indices(terrain.cell_resolution)
	terrain.terrain_material = ShaderMaterial.new()
	terrain._setup_tree_fades()
	var count: int = 0
	for z: int in 8:
		for x: int in 8:
			terrain._results.clear()
			terrain._build(Vector3i(5, x, 8 + z))
			count += terrain._results[0].tree_count
	terrain.free()
	return count


func _check(label: String, mesh: Mesh, want_green: bool) -> int:
	var ground: Dictionary = ImpostorTestTrees.ground_colours(mesh)
	if ground.is_empty():
		print("%s: no colours read, WRONG" % label)
		return 1
	var c: Color = ground.floor
	var ok: bool = c.g > c.r and c.g > c.b if want_green else c.r > c.g and c.g > c.b
	print("%s: ground (%.2f, %.2f, %.2f), %s" % [label, c.r, c.g, c.b, "ok" if ok else "WRONG"])
	return 0 if ok else 1


## A stand-in tree of one colour (and texture).
func _plain(colour: Color, texture: Texture2D) -> Mesh:
	var box: BoxMesh = BoxMesh.new()
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = colour
	m.albedo_texture = texture
	box.material = m
	return box
