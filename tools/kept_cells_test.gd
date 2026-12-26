extends SceneTree
## Checks kept_cells: a second terrain with the same land takes its cells from memory instead of building them.
##  1. The second terrain builds nothing, and is ready much sooner.
##  2. Its ground and trees are the same as the first one's, and show the second one's own materials.
##  3. Cells that were drawn in part the first time are whole again (NoiseTerrain leaves out pieces of big cells).
##  4. With the sun in another place nothing is rebuilt before it shows, and the long shadows catch up.
##  5. The memory limit holds.
## Run: godot --headless --path . -s tools/kept_cells_test.gd

var failures: int = 0
var target: Node3D
var seconds: float = 0.0


func _init() -> void:
	_run()


func _check(what: String, ok: bool, detail: String) -> void:
	print("%s  %s  (%s)" % ["ok   " if ok else "FAIL ", what, detail])
	if not ok:
		failures += 1


func _run() -> void:
	target = Node3D.new()
	target.position = Vector3(600.0, 500.0, 1500.0)
	root.add_child(target)
	var kept: NoiseTerrainKeptCells = NoiseTerrainKeptCells.new()
	var sun: Vector3 = Vector3(0.6, 0.5, 0.2)

	var first: NoiseTerrain = await _start(kept, sun)
	var first_seconds: float = seconds
	var before: Dictionary = _land(first)
	var built: int = first.get_build_count()
	_check("first terrain: builds and keeps its cells", built > 0 and kept.get_count() > 0,
			"%d built in %.1f s, %d kept, %.0f MB" % [built, first_seconds, kept.get_count(), kept.get_mb()])
	# Leave a piece out of every kept cell, as if they had all been drawn in part.
	var part: PackedByteArray = first._all_pieces.duplicate()
	part[0] = 0
	for key: Vector3i in first._nodes:
		first._draw_pieces(first._nodes[key], part)
	first.free()

	var second: NoiseTerrain = await _start(kept, sun)
	_check("second terrain: builds nothing", second.get_build_count() == 0 and seconds < first_seconds * 0.5,
			"%d built, %.1f s" % [second.get_build_count(), seconds])
	var after: Dictionary = _land(second)
	_check("same ground and trees", before.size() > 0 and after == before, "%d and %d cells" % [before.size(), after.size()])
	var foreign: int = 0
	var cut: int = 0
	for key: Vector3i in second._nodes:
		var cell: MeshInstance3D = second._nodes[key]
		if cell.mesh.surface_get_material(0) != second.terrain_material:
			foreign += 1
		if cell.get_meta("pieces", second._all_pieces) == second._all_pieces:
			var data: Dictionary = RenderingServer.mesh_get_surface(cell.mesh.get_rid(), 0)
			if data.index_data != cell.get_meta("indices", second._all_indices):
				cut += 1
	_check("its own material on every cell", foreign == 0, "%d without" % foreign)
	if DisplayServer.get_name() == "headless":
		print("skip   cells whole again (needs a display)")
	else:
		_check("cells whole again", cut == 0, "%d with triangles missing" % cut)
	second.free()

	var third: NoiseTerrain = await _start(kept, Vector3(-0.6, 0.5, 0.2), false)
	_check("another sun: shows without building first", seconds < first_seconds * 0.5, "%.1f s" % seconds)
	while third.is_loading():
		await process_frame
	var late: int = 0
	for key: Vector3i in third._nodes:
		if kept.get_cell(key).cast_sun != third._cast_sun:
			late += 1
	_check("another sun: the long shadows catch up", late == 0 and third.get_build_count() > 0, "%d cells still old" % late)
	third.free()

	var small: NoiseTerrainKeptCells = NoiseTerrainKeptCells.new()
	small.max_mb = 5.0
	(await _start(small, sun)).free()
	_check("memory limit", small.get_count() > 0 and small.get_mb() <= 5.0, "%d cells, %.1f MB" % [small.get_count(), small.get_mb()])
	print("\n%s: %d failure(s)" % ["FAILED" if failures > 0 else "PASSED", failures])
	quit(1 if failures > 0 else 0)


## A terrain that has its land on screen (or, with all, has nothing left to build). Sets seconds.
func _start(kept: NoiseTerrainKeptCells, sun: Vector3, all: bool = true) -> NoiseTerrain:
	var t: int = Time.get_ticks_msec()
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = load("res://demo/terrain_settings.tres").duplicate(true)
	terrain.target = target
	terrain.target_fps = 0
	terrain.view_cells = 3
	terrain.tree_cast_strength = 0.9
	terrain.kept_cells = kept
	root.add_child(terrain)
	while terrain.start_stage < 3:
		await process_frame
	terrain.set_tree_sun(sun, 0.0, 0.0)
	while not terrain.is_ready_around(400.0) or (all and terrain.is_loading()):
		await process_frame
	seconds = float(Time.get_ticks_msec() - t) / 1000.0
	return terrain


## Each cell -> a hash of its points, colours, shade, long shadows and trees.
func _land(terrain: NoiseTerrain) -> Dictionary:
	var out: Dictionary = {}
	for key: Vector3i in terrain._nodes:
		var cell: MeshInstance3D = terrain._nodes[key]
		var arrays: Array = cell.mesh.surface_get_arrays(0)
		var parts: Array = [arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_COLOR], arrays[Mesh.ARRAY_TEX_UV], arrays[Mesh.ARRAY_TEX_UV2]]
		for child: Node in cell.get_children():
			if child is MultiMeshInstance3D:
				parts.append(child.multimesh.buffer)
		out[key] = hash(parts)
	return out
