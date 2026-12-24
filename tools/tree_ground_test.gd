extends SceneTree
## Headless checks of trees and the ground under them:
##  - your own tree_moisture(): thin hedgerows on dry ground get their trees,
##  - ground colours read from the tree: green under green trees, brown under bare ones, also
##    when the colours come from a leaf texture with gaps,
##  - shade under trees: dark at trunks, none far from trees, the same on both sides of a cell's edge,
##    and taking over where the sun's shadows end.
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
	failures += await _check_shade()
	print("tree ground test: %s" % ("PASSED" if failures == 0 else "%d FAILED" % failures))
	quit(0 if failures == 0 else 1)


func _count_trees(settings: NoiseTerrainSettings) -> int:
	var terrain: NoiseTerrain = await _make_terrain(settings)
	var count: int = 0
	for z: int in 8:
		for x: int in 8:
			terrain._results.clear()
			terrain._build(Vector3i(5, x, 8 + z))
			count += terrain._results[0].tree_count
	terrain.free()
	return count


func _make_terrain(settings: NoiseTerrainSettings) -> NoiseTerrain:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	settings.dune_height = 0.0
	terrain.settings = settings
	await settings.prepare()
	terrain._indices = NoiseTerrain._make_indices(terrain.cell_resolution)
	terrain.terrain_material = ShaderMaterial.new()
	terrain._tree_model = terrain._prepare_tree_model(ImpostorTestTrees.preset(0))
	terrain._setup_tree_fades()
	return terrain


func _check_shade() -> int:
	var terrain: NoiseTerrain = await _make_terrain(Hedgerows.new())
	var n: int = terrain.cell_resolution
	var step: float = terrain.settings.cell_size / float(1 << 5) / float(n)
	var cells: Array[PackedVector2Array] = []
	var trees: PackedFloat32Array = PackedFloat32Array()
	for x: int in [24, 25]: # Side by side, with a hedge on the edge between them (3,200 m).
		terrain._results.clear()
		terrain._build(Vector3i(5, x, 8))
		var result: Dictionary = terrain._results[0]
		cells.append((result.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_TEX_UV])
		if x == 24:
			trees = result.tree_buffer
	var least_under: float = 1.0
	var most_away: float = 0.0
	var worst_edge: float = 0.0
	var edge_shaded: float = 0.0
	for b: int in range(0, trees.size(), terrain._tree_stride): # The point nearest each trunk.
		var at: int = roundi(trees[b + 11] / step) * (n + 1) + roundi(trees[b + 3] / step)
		least_under = minf(least_under, cells[0][at].y)
	for j: int in n + 1:
		for i: int in n + 1:
			var from_hedge: float = fposmod(24.0 * step * float(n) + float(i) * step, 100.0)
			if from_hedge > 30.0 and from_hedge < 80.0:
				most_away = maxf(most_away, cells[0][j * (n + 1) + i].y)
		var here: float = cells[0][j * (n + 1) + n].y
		worst_edge = maxf(worst_edge, absf(here - cells[1][j * (n + 1)].y))
		edge_shaded = maxf(edge_shaded, here)
	print("shade: at least %.2f at trunks, at most %.2f away from trees, cells differ by %.4f along their edge" % [least_under, most_away, worst_edge])
	var ok: bool = trees.size() > 0 and least_under > 0.05 and most_away == 0.0 and edge_shaded > 0.1 and worst_edge < 0.001
	# Where the sun's shadows end: as they are, past the last tree model, and off.
	for wanted: Array in [[240.0, 300.0, Vector2(240.0, 300.0)], [0.0, 0.0, Vector2.ZERO]]:
		terrain.set_tree_shadow_range(wanted[0], wanted[1])
		ok = ok and (terrain.terrain_material.get_shader_parameter("tree_shade_from") as Vector2).is_equal_approx(wanted[2])
	terrain.set_tree_shadow_range(4000.0, 5000.0)
	ok = ok and is_equal_approx((terrain.terrain_material.get_shader_parameter("tree_shade_from") as Vector2).y, terrain._tree_fade.model_end)
	# With a distance of your own the sun no longer counts. 0 = always there.
	for own: Array in [[0.0, Vector2.ZERO], [100.0, Vector2(80.0, 100.0)]]:
		terrain.tree_shade_near = own[0]
		terrain.set_tree_shadow_range(240.0, 300.0)
		ok = ok and (terrain.terrain_material.get_shader_parameter("tree_shade_from") as Vector2).is_equal_approx(own[1])
	print("shade under trees: %s" % ("ok" if ok else "WRONG"))
	terrain.free()
	return 0 if ok else 1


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
