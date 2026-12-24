extends SceneTree
## Checks mixed kinds of tree (NoiseTerrain.tree_mix): each kind gets its share, a cell's trees are split
## between the kinds with none lost, a coarse cell shows the same kind on a spot as the finer ones,
## and trees placed by hand with plant_trees() keep their place. Fails with an exit code.
## Run: godot --headless --path . -s tools/tree_mix_test.gd

var _failures: int = 0


func _init() -> void:
	_run()


func _expect(good: bool, what: String) -> void:
	print("%s: %s" % ["ok" if good else "WRONG", what])
	if not good:
		_failures += 1


func _make(shares: Array[float], settings: NoiseTerrainSettings) -> NoiseTerrain:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = settings
	terrain._indices = NoiseTerrain._make_indices(terrain.cell_resolution)
	terrain.terrain_material = ShaderMaterial.new()
	for i: int in shares.size():
		var kind: NoiseTerrainTree = NoiseTerrainTree.new()
		kind.preset = (NoiseTerrain.TreePreset.TALL_BROADLEAF + i) as NoiseTerrain.TreePreset
		kind.share = shares[i]
		kind.height = 20.0 - 7.0 * float(i)
		terrain.tree_mix.append(kind)
	terrain._list_tree_kinds()
	terrain._setup_tree_fades()
	return terrain


func _build(terrain: NoiseTerrain, key: Vector3i) -> Dictionary:
	terrain._results.clear()
	terrain._build(key)
	return terrain._results[0]


## Where each tree of a cell stands (cm) -> its kind and size.
func _spots(terrain: NoiseTerrain, key: Vector3i) -> Dictionary:
	var out: Dictionary = {}
	var r: Dictionary = _build(terrain, key)
	for kind: int in terrain.get_tree_kinds():
		var b: PackedFloat32Array = r.tree_buffers[kind]
		for o: int in range(0, b.size(), terrain._tree_stride):
			out[Vector2i(roundi((r.x + b[o + 3]) * 10.0), roundi((r.z + b[o + 11]) * 10.0))] = [kind, b[o + 5]]
	return out


func _run() -> void:
	var settings: NoiseTerrainSettings = load("res://demo/terrain_settings.tres")
	await settings.prepare()
	var one: NoiseTerrain = _make([], settings)
	var mixed: NoiseTerrain = _make([0.2, 0.3, 0.1], settings)
	var counts: PackedInt32Array = [0, 0, 0, 0]
	var total: int = 0
	var before: int = 0
	var bounds_right: bool = true
	for i: int in 24:
		var key: Vector3i = Vector3i(3, (i % 6) - 3, floori(float(i) / 6.0) - 2)
		var r: Dictionary = _build(mixed, key)
		before += int(_build(one, key).tree_count)
		total += int(r.tree_count)
		for kind: int in 4:
			var b: PackedFloat32Array = r.tree_buffers[kind]
			counts[kind] += roundi(float(b.size()) / float(mixed._tree_stride))
			var height: float = mixed._tree_kinds[kind].height
			for o: int in range(0, b.size(), mixed._tree_stride):
				bounds_right = bounds_right and b[o + 5] > height * 0.69 and b[o + 5] < height * 1.31
	_expect(total > 2000 and total == before, "%d trees, as many as with one kind" % total)
	_expect(counts[0] + counts[1] + counts[2] + counts[3] == total, "each is in one kind's list")
	var fair: bool = true
	for kind: int in 4:
		fair = fair and absf(float(counts[kind]) / float(total) - [0.4, 0.2, 0.3, 0.1][kind]) < 0.03
	_expect(fair, "shares of 40, 20, 30 and 10%%: %s" % [counts])
	_expect(bounds_right, "each kind has its own height")
	var coarse: Dictionary = _spots(mixed, Vector3i(2, 0, 1))
	var fine: Dictionary = {}
	for j: int in 8:
		for i: int in 8:
			fine.merge(_spots(mixed, Vector3i(5, i, 8 + j)))
	var same: int = 0
	for spot: Vector2i in coarse:
		for near: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN, Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1)]:
			if fine.has(spot + near) and fine[spot + near][0] == coarse[spot][0] and is_equal_approx(fine[spot + near][1], coarse[spot][1]):
				same += 1
				break
	_expect(coarse.size() > 50 and same == coarse.size(), "%d of %d trees of a coarse cell are the same kind in the finest" % [same, coarse.size()])
	var over: NoiseTerrain = _make([1.0, 1.0], settings)
	_expect(is_equal_approx(over._tree_kinds[1].until, 0.5) and is_equal_approx(over._tree_kinds[2].until, 1.0), "shares over 1 keep their proportions")
	var lean: Transform3D = Transform3D(Basis(Vector3.FORWARD, 0.2).scaled(Vector3.ONE * 9.0), Vector3(3.0, 1.0, -40.0))
	var planted: Node3D = mixed.plant_trees(1, [Transform3D(Basis().scaled(Vector3.ONE * 20.0), Vector3.ZERO), lean], [0.02, 0.5])
	var good: bool = planted.get_child_count() == 2
	for child: Node in planted.get_children():
		var multi: MultiMesh = (child as MultiMeshInstance3D).multimesh
		good = good and multi.instance_count == 2 and multi.custom_aabb.has_point(lean * Vector3.UP)
		var b: PackedFloat32Array = multi.buffer
		good = good and is_equal_approx(b[16 + 3], 3.0) and is_equal_approx(b[16 + 1], lean.basis.y.x) and is_equal_approx(b[16 + 4], lean.basis.x.y) and is_equal_approx(b[16 + 12], 0.5)
	_expect(good, "trees placed by hand, one leaning, as models and cards")
	_expect(mixed.plant_trees(1, [], []) == null and mixed.plant_trees(9, [lean], [0.1]) == null, "nothing for no places or an unknown kind")
	planted.free()
	for terrain: NoiseTerrain in [one, mixed, over]:
		terrain.free()
	print("tree mix test: %s" % ("PASSED" if _failures == 0 else "%d FAILED" % _failures))
	quit(0 if _failures == 0 else 1)
