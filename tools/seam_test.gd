extends SceneTree

var _verts: Dictionary = {} # Cell key -> its vertex positions (read once).
## Measures the cracks between terrain cells of different detail around a point: for every
## shown cell next to a coarser one, how far its edge points sit from the coarser cell's edge,
## before and after the edge stitching the terrain shader does (edge_drop + CUSTOM0 and CUSTOM2).
## swap_test.gd does it while cells are being built.
## Run: godot --headless --path . -s tools/seam_test.gd (add "-- --mesas", "-- --canyons" or both for land with cliffs)


func _init() -> void:
	_run()


func _run() -> void:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = NoiseTerrainSettings.new()
	var at: Vector2 = Vector2(300.0, 300.0)
	if OS.get_cmdline_user_args().has("--mesas"):
		terrain.settings.mesa_strength = 1.0
		at = Vector2(11300.0, 11700.0)
	if OS.get_cmdline_user_args().has("--canyons"):
		terrain.settings.canyon_strength = 1.0
		at = Vector2(11300.0, 11700.0)
	terrain.trees = false
	terrain.water = false
	var target: Node3D = Node3D.new()
	root.add_child(target)
	terrain.target = target
	root.add_child(terrain)
	while not terrain._started:
		await process_frame
	var p: Vector3 = Vector3(at.x, terrain.settings.height(at.x, at.y) + 40.0, at.y)
	var o: Vector2 = terrain.get_origin()
	target.global_position = Vector3(p.x - o.x, p.y, p.z - o.y)
	var start: int = Time.get_ticks_msec()
	while (terrain.is_loading() or not terrain.is_ready_around(600.0)) and Time.get_ticks_msec() - start < 90000:
		await process_frame
	for i: int in 30:
		await process_frame
	print("terrain ready after %.1f s" % ((Time.get_ticks_msec() - start) / 1000.0))
	var nodes: Dictionary = terrain._nodes
	var n: int = terrain.cell_resolution
	var edges: int = 0
	var worst_before: float = 0.0
	var worst_after: float = 0.0
	var worst_at: Vector3 = Vector3.ZERO
	var drop_count: Array = [0, 0, 0, 0, 0, 0, 0, 0, 0]
	for key: Vector3i in nodes:
		var cell: MeshInstance3D = nodes[key]
		if not cell.visible:
			continue
		var drops: Vector4i = cell.get_meta("edge_drop", Vector4i.ZERO)
		var arrays: Array = cell.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		_verts[key] = verts
		var shift: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
		var far_shift: PackedByteArray = arrays[Mesh.ARRAY_CUSTOM2]
		for e: int in 4:
			var d: int = drops[e] & 15 # Everything is built, so the same all along the edge.
			drop_count[d] += 1
			if d == 0:
				continue
			edges += 1
			for k: int in range(1, n):
				var v: int = NoiseTerrain._edge_vertex(e, k, n)
				var world: Vector3 = cell.position + verts[v]
				var coarse: float = _coarse_height(terrain, nodes, key, d, world)
				if absf(verts[v].y - coarse) > worst_before:
					worst_before = absf(verts[v].y - coarse)
					worst_at = world + Vector3(terrain.get_origin().x, 0.0, terrain.get_origin().y)
				worst_after = maxf(worst_after, absf(verts[v].y + (shift[v * 4 + d - 1] if d <= 4 else far_shift.decode_half(v * 8 + (d - 5) * 2)) - coarse))
	print("shown cells: %d, edges by levels coarser across them [0..8]: %s" % [nodes.values().filter(func(c: Node3D) -> bool: return c.visible).size(), str(drop_count)])
	print("edges next to coarser cells: %d" % edges)
	print("worst crack before stitching: %.2f m (at world %s), after: %.3f m" % [worst_before, worst_at.round(), worst_after])
	print("SEAM TEST %s" % ("PASSED" if edges > 0 and worst_after < 0.05 else "FAILED"))
	quit()


## Height of the coarser neighbour's drawn edge (straight between its points) at a scene point.
func _coarse_height(terrain: NoiseTerrain, nodes: Dictionary, key: Vector3i, d: int, at: Vector3) -> float:
	var size: float = terrain.settings.cell_size / float(1 << (key.x - d))
	var cx: int = floori((at.x + terrain.get_origin().x) / size)
	var cz: int = floori((at.z + terrain.get_origin().y) / size)
	# The point is on the shared edge: try the cells either side of it at that level.
	for k: Vector3i in [Vector3i(key.x - d, cx, cz), Vector3i(key.x - d, cx - 1, cz), Vector3i(key.x - d, cx, cz - 1)]:
		if nodes.has(k) and nodes[k].visible and k != key:
			var cell: MeshInstance3D = nodes[k]
			if not _verts.has(k):
				_verts[k] = cell.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var verts: PackedVector3Array = _verts[k]
			var n: int = terrain.cell_resolution
			var step: float = size / float(n)
			var u: float = (at.x - cell.position.x) / step
			var w: float = (at.z - cell.position.z) / step
			if u < -0.01 or w < -0.01 or u > n + 0.01 or w > n + 0.01:
				continue
			var i0: int = clampi(floori(u), 0, n - 1)
			var j0: int = clampi(floori(w), 0, n - 1)
			var tx: float = u - i0
			var tz: float = w - j0
			var vw: int = n + 1
			# On an edge one of tx/tz is 0 or 1, so this is the straight line along it.
			return lerpf(lerpf(verts[j0 * vw + i0].y, verts[j0 * vw + i0 + 1].y, tx), lerpf(verts[(j0 + 1) * vw + i0].y, verts[(j0 + 1) * vw + i0 + 1].y, tx), tz)
	return at.y
