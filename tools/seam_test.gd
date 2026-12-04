extends SceneTree

var _verts := {} # Cell key -> its vertex positions (read once).
## Measures the cracks between terrain cells of different detail around a point: for every
## shown cell next to a coarser one, how far its edge points sit from the coarser cell's edge,
## before and after the edge stitching the terrain shader does (edge_drop + CUSTOM0).
## Run: godot --headless --path . -s tools/seam_test.gd


func _init() -> void:
	_run()


func _run() -> void:
	var terrain := NoiseTerrain.new()
	terrain.settings = NoiseTerrainSettings.new()
	terrain.trees = false
	terrain.water = false
	var target := Node3D.new()
	root.add_child(target)
	terrain.target = target
	root.add_child(terrain)
	while not terrain._started:
		await process_frame
	var p := Vector3(300.0, terrain.settings.height(300.0, 300.0) + 40.0, 300.0)
	var o := terrain.get_origin()
	target.global_position = Vector3(p.x - o.x, p.y, p.z - o.y)
	var start := Time.get_ticks_msec()
	while (terrain.is_loading() or not terrain.is_ready_around(600.0)) and Time.get_ticks_msec() - start < 90000:
		await process_frame
	for i in 30:
		await process_frame
	print("terrain ready after %.1f s" % ((Time.get_ticks_msec() - start) / 1000.0))
	var nodes: Dictionary = terrain._nodes
	var n := terrain.cell_resolution
	var edges := 0
	var worst_before := 0.0
	var worst_after := 0.0
	var worst_at := Vector3.ZERO
	var drop_count := [0, 0, 0, 0, 0]
	for key: Vector3i in nodes:
		var cell: MeshInstance3D = nodes[key]
		if not cell.visible:
			continue
		var drops: Vector4 = cell.get_meta("edge_drop", Vector4.ZERO)
		var arrays := cell.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		_verts[key] = verts
		var shift: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
		for e in 4:
			var d := int(drops[e])
			drop_count[d] += 1
			if d == 0:
				continue
			edges += 1
			for k in range(1, n):
				var v := NoiseTerrain._edge_vertex(e, k, n)
				var world := cell.position + verts[v]
				var coarse := _coarse_height(terrain, nodes, key, d, world)
				if absf(verts[v].y - coarse) > worst_before:
					worst_before = absf(verts[v].y - coarse)
					worst_at = world + Vector3(terrain.get_origin().x, 0.0, terrain.get_origin().y)
				worst_after = maxf(worst_after, absf(verts[v].y + shift[v * 4 + d - 1] - coarse))
	print("shown cells: %d, edges by levels coarser across them [0..4]: %s" % [nodes.values().filter(func(c: Node3D) -> bool: return c.visible).size(), str(drop_count)])
	print("edges next to coarser cells: %d" % edges)
	print("worst crack before stitching: %.2f m (at world %s), after: %.3f m" % [worst_before, worst_at.round(), worst_after])
	print("SEAM TEST %s" % ("PASSED" if edges > 0 and worst_after < 0.05 else "FAILED"))
	quit()


## Height of the coarser neighbour's drawn edge (straight between its points) at a scene point.
func _coarse_height(terrain: NoiseTerrain, nodes: Dictionary, key: Vector3i, d: int, at: Vector3) -> float:
	var size := terrain.settings.cell_size / float(1 << (key.x - d))
	var cx := floori((at.x + terrain.get_origin().x) / size)
	var cz := floori((at.z + terrain.get_origin().y) / size)
	# The point is on the shared edge: try the cells either side of it at that level.
	for k in [Vector3i(key.x - d, cx, cz), Vector3i(key.x - d, cx - 1, cz), Vector3i(key.x - d, cx, cz - 1)]:
		if nodes.has(k) and nodes[k].visible and k != key:
			var cell: MeshInstance3D = nodes[k]
			if not _verts.has(k):
				_verts[k] = cell.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var verts: PackedVector3Array = _verts[k]
			var n := terrain.cell_resolution
			var step := size / float(n)
			var u := (at.x - cell.position.x) / step
			var w := (at.z - cell.position.z) / step
			if u < -0.01 or w < -0.01 or u > n + 0.01 or w > n + 0.01:
				continue
			var i0 := clampi(floori(u), 0, n - 1)
			var j0 := clampi(floori(w), 0, n - 1)
			var tx := u - i0
			var tz := w - j0
			var vw := n + 1
			# On an edge one of tx/tz is 0 or 1, so this is the straight line along it.
			return lerpf(lerpf(verts[j0 * vw + i0].y, verts[j0 * vw + i0 + 1].y, tx), lerpf(verts[(j0 + 1) * vw + i0].y, verts[(j0 + 1) * vw + i0 + 1].y, tx), tz)
	return at.y
