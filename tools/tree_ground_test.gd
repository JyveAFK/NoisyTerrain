extends SceneTree
## Headless checks of trees and the ground under them:
##  - your own tree_moisture(): thin hedgerows on dry ground get their trees,
##  - ground colours read from the tree: green under green trees, brown under bare ones, also
##    when the colours come from a leaf texture with gaps,
##  - shade under trees: dark at trunks, none far from trees, the same on both sides of a cell's edge,
##    and taking over where the sun's shadows end,
##  - long shadows of trees: on the side away from the sun, as long as the sun is low, the same on both sides of
##    a cell's edge, also in a cell without trees, and worked out again when the sun moves,
##  - how trees shade themselves (TreeSunShade): the underside of a roof is dark, its top is not.
## Run: godot --headless --path . -s tools/tree_ground_test.gd


class Hedgerows extends NoiseTerrainSettings:
	func moisture(_x: float, _z: float) -> float:
		return 0.2 # Too dry for forest everywhere...

	func tree_moisture(x: float, _z: float) -> float:
		return 0.9 if fposmod(x, 100.0) < 6.0 else 0.2 # ...but hedges 6 m wide, 100 m apart.


class FlatHedgerows extends Hedgerows:
	func height(_x: float, _z: float) -> float:
		return 50.0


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
	failures += await _check_long_shadows()
	failures += _check_sun_shade()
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
	terrain._list_tree_kinds()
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


func _cast_of(terrain: NoiseTerrain, key: Vector3i) -> PackedVector2Array:
	terrain._results.clear()
	terrain._build(key)
	return (terrain._results[0].mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]


func _check_long_shadows() -> int:
	var terrain: NoiseTerrain = await _make_terrain(FlatHedgerows.new())
	terrain.tree_cast_strength = 1.0
	var n: int = terrain.cell_resolution
	var size: float = terrain.settings.cell_size / float(1 << 5)
	var step: float = size / float(n)
	var crown: Vector3 = terrain._tree_kinds[0].crown * terrain.tree_height
	# The sun 30 degrees up on the side of low x: shadows lie towards high x.
	terrain.set_tree_sun(Vector3(-cos(deg_to_rad(30.0)), sin(deg_to_rad(30.0)), 0.0), 0.0, 0.0)
	terrain._check_sun()
	var left: PackedVector2Array = _cast_of(terrain, Vector3i(5, 24, 8)) # A hedge on the edge between them (3,200 m).
	var right: PackedVector2Array = _cast_of(terrain, Vector3i(5, 25, 8))
	var worst_edge: float = 0.0
	var behind: float = 0.0
	var before: float = 0.0
	var beyond: float = 0.0
	for j: int in n + 1:
		worst_edge = maxf(worst_edge, absf(left[j * (n + 1) + n].x - right[j * (n + 1)].x))
		for i: int in n + 1:
			var from_hedge: float = float(i) * step # The hedge is 6 m wide.
			var here: float = right[j * (n + 1) + i].x
			if i == roundi((3.0 + crown.x / tan(deg_to_rad(30.0))) / step):
				behind += here / float(n + 1)
			if from_hedge > 90.0 and from_hedge < 98.0 - crown.z * 1.3:
				before = maxf(before, here)
			if from_hedge > 6.0 + 1.3 * terrain.tree_height * 2.2 and from_hedge < 90.0:
				beyond = maxf(beyond, here)
	print("long shadows: %.2f where they fall, %.2f before the hedge, %.2f past their end, cells differ by %.4f along their edge" % [behind, before, beyond, worst_edge])
	var ok: bool = behind > 0.4 and before == 0.0 and beyond == 0.0 and worst_edge < 0.001
	# A sun that has hardly moved changes nothing, one that has moved does.
	var cast_sun: Vector3 = terrain._cast_sun
	terrain.set_tree_sun(cast_sun.rotated(Vector3.UP, deg_to_rad(1.0)), 0.0, 0.0)
	terrain._check_sun()
	ok = ok and terrain._cast_sun == cast_sun
	terrain.set_tree_sun(cast_sun.rotated(Vector3.UP, deg_to_rad(10.0)), 0.0, 0.0)
	terrain._check_sun()
	ok = ok and terrain._cast_sun != cast_sun
	terrain.tree_cast_strength = 0.0
	terrain._check_sun()
	ok = ok and terrain._cast_sun == Vector3.ZERO
	print("long shadows of trees: %s" % ("ok" if ok else "WRONG"))
	terrain.free()
	return 0 if ok else 1


func _check_sun_shade() -> int:
	# A small floor under a wide roof that stands to one side of it.
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part: Array in [[Vector3(0.0, 0.0, 0.0), 0.05], [Vector3(0.6, 0.5, 0.0), 0.6]]:
		var at: Vector3 = part[0]
		var r: float = part[1]
		for corner: Vector3 in [Vector3(-r, 0, -r), Vector3(r, 0, -r), Vector3(r, 0, r), Vector3(-r, 0, -r), Vector3(r, 0, r), Vector3(-r, 0, r)]:
			st.add_vertex(at + corner)
	st.generate_normals()
	var shade: PackedFloat32Array = TreeSunShade.bake(st.commit())[0]
	var lit: Array[float] = []
	for v: int in [0, 6]: # A point of the floor, then one of the roof.
		for side: float in [1.0, -1.0]: # The sun over the roof, then opposite it.
			lit.append(shade[v * 3] + shade[v * 3 + 1] * side * 0.7)
	var ok: bool = lit[0] < 0.25 and lit[1] > 0.75 and lit[2] > 0.95 and lit[3] > 0.95
	print("sun shade: floor %.2f under the roof, %.2f from the open side, roof %.2f and %.2f, %s" % [lit[0], lit[1], lit[2], lit[3], "ok" if ok else "WRONG"])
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
