extends SceneTree
## Checks how ground cells replace each other (NoiseTerrain.swap_style): flies a target about and
## works out the drawn ground height at fixed points every frame, as the terrain shader does.
## Prints the biggest one-frame jump, the widest crack along cell edges, holes and double draws.
## Fails (exit code 1) if EASE jumps by more than a tenth of the INSTANT jump, cracks or leaves holes.
## Run: godot --headless --fixed-fps 60 --path . -s tools/swap_test.gd [-- --speed=120]

const POINTS: int = 1500
const FRAMES: int = 500

var _arrays: Dictionary = {} # Mesh -> [vertices, moves], read once.
var _speed: float = 120.0


func _init() -> void:
	_run()


func _run() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--speed="):
			_speed = float(a.trim_prefix("--speed="))
	var instant: Dictionary = await _fly(NoiseTerrain.SwapStyle.INSTANT)
	var eased: Dictionary = await _fly(NoiseTerrain.SwapStyle.EASE)
	var ok: bool = eased.jump < instant.jump * 0.1 and eased.crack < 0.05 and eased.holes == 0 and eased.doubles == 0 and eased.swaps > 0
	print("SWAP TEST %s" % ("PASSED" if ok else "FAILED"))
	quit(0 if ok else 1)


func _fly(style: NoiseTerrain.SwapStyle) -> Dictionary:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = load("res://demo/terrain_settings.tres")
	terrain.swap_style = style
	terrain.trees = false
	terrain.water = false
	terrain.view_cells = 1
	terrain.use_threads = false # Everything wanted is built at once, so both runs are alike.
	terrain.main_thread_budget_ms = 100000.0
	terrain.cells_per_frame = 1000
	terrain.shift_distance = 0.0
	var target: Node3D = Node3D.new()
	target.position = Vector3(600.0, 420.0, 1500.0)
	root.add_child(target)
	terrain.target = target
	root.add_child(terrain)
	while not terrain._started or terrain.is_loading():
		await process_frame
	for i: int in 90:
		await process_frame
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 5
	var points: Array[Vector2] = []
	for i: int in POINTS:
		points.append(Vector2(random.randf_range(-1400.0, 2600.0), random.randf_range(-1400.0, 2600.0)))
	var last: PackedFloat32Array = PackedFloat32Array()
	var out: Dictionary = {"jump": 0.0, "crack": 0.0, "holes": 0, "doubles": 0, "swaps": 0}
	var shown: Dictionary = {}
	for frame: int in FRAMES:
		# Out and back again, turning round at an odd moment to catch eases half way.
		var way: float = -1.0 if (frame > 230 and frame < 245) or frame > 300 else 1.0
		target.position += Vector3(0.6, 0.0, -0.8) * way * _speed / 60.0
		await process_frame
		var now: PackedFloat32Array = PackedFloat32Array()
		for p: Vector2 in points:
			var found: Array[float] = _heights(terrain, p)
			if found.is_empty():
				out.holes += 1
				now.append(NAN)
				continue
			if found.size() > 1:
				out.doubles += 1
			now.append(found[0])
		for i: int in last.size():
			if not is_nan(now[i]) and not is_nan(last[i]):
				out.jump = maxf(out.jump, absf(now[i] - last[i]))
		last = now
		var was: Dictionary = shown
		shown = {}
		for key: Vector3i in terrain._nodes:
			if terrain._nodes[key].visible:
				shown[key] = true
				if not was.is_empty() and not was.has(key):
					out.swaps += 1
		if frame % 5 == 0:
			out.crack = maxf(out.crack, _worst_crack(terrain, shown))
	print("%s: biggest one-frame jump %.2f m, widest crack %.3f m, holes %d, double draws %d, cells swapped in %d" % [
		NoiseTerrain.SwapStyle.keys()[style], out.jump, out.crack, out.holes, out.doubles, out.swaps])
	terrain.queue_free()
	target.queue_free()
	_arrays.clear()
	await process_frame
	return out


## Drawn height at a point, from every shown cell that covers it (there should be one).
func _heights(terrain: NoiseTerrain, p: Vector2) -> Array[float]:
	var out: Array[float] = []
	for level: int in terrain.max_lod + 1:
		var size: float = terrain.settings.cell_size / float(1 << level)
		var key: Vector3i = Vector3i(level, floori(p.x / size), floori(p.y / size))
		if terrain._nodes.has(key) and terrain._nodes[key].visible:
			out.append(_cell_height(terrain, key, p))
	return out


func _cell_height(terrain: NoiseTerrain, key: Vector3i, p: Vector2) -> float:
	var n: int = terrain.cell_resolution
	var size: float = terrain.settings.cell_size / float(1 << key.x)
	var step: float = size / float(n)
	var u: float = p.x / step - float(key.y * n)
	var w: float = p.y / step - float(key.z * n)
	var i: int = clampi(floori(u), 0, n - 1)
	var j: int = clampi(floori(w), 0, n - 1)
	var tx: float = u - float(i)
	var tz: float = w - float(j)
	if tx + tz <= 1.0:
		return _point(terrain, key, i, j) * (1.0 - tx - tz) + _point(terrain, key, i + 1, j) * tx + _point(terrain, key, i, j + 1) * tz
	return _point(terrain, key, i + 1, j + 1) * (tx + tz - 1.0) + _point(terrain, key, i, j + 1) * (1.0 - tx) + _point(terrain, key, i + 1, j) * (1.0 - tz)


## Height of one point of a cell, moved as terrain.gdshader's vertex() moves it.
func _point(terrain: NoiseTerrain, key: Vector3i, i: int, j: int) -> float:
	var n: int = terrain.cell_resolution
	var cell: MeshInstance3D = terrain._nodes[key]
	if not _arrays.has(cell.mesh):
		var arrays: Array = cell.mesh.surface_get_arrays(0)
		_arrays[cell.mesh] = [arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_CUSTOM0]]
	var vertices: PackedVector3Array = _arrays[cell.mesh][0]
	var moves: PackedFloat32Array = _arrays[cell.mesh][1]
	var v: int = j * (n + 1) + i
	var from: float = 0.0
	var to: float = 0.0
	var start: float = -100.0
	var along_x: bool = i > 0 and i < n
	var along_z: bool = j > 0 and j < n
	if along_x != along_z: # On an edge (corners never move).
		var e: int = (0 if j == 0 else 1) if along_x else (2 if i == 0 else 3)
		to = _uniform(cell, "edge_drop", Vector4.ZERO)[e]
		from = _uniform(cell, "edge_from", Vector4.ZERO)[e]
		start = _uniform(cell, "edge_start", Vector4(-100.0, -100.0, -100.0, -100.0))[e]
	elif along_x and along_z:
		var shape: Vector3 = _uniform(cell, "cell_ease", Vector3(0.0, 0.0, -100.0))
		from = shape.x
		to = shape.y
		start = shape.z
	var done: float = smoothstep(0.0, 1.0, (terrain._clock - start) / terrain.swap_seconds)
	return vertices[v].y + lerpf(_move(moves, v, from), _move(moves, v, to), done)


func _move(moves: PackedFloat32Array, v: int, levels: float) -> float:
	return 0.0 if levels < 0.5 else moves[v * 4 + int(levels) - 1]


func _uniform(cell: MeshInstance3D, title: String, default: Variant) -> Variant:
	var value: Variant = cell.get_instance_shader_parameter(title)
	return default if value == null else value


## Widest gap between shown cells along their shared edges.
func _worst_crack(terrain: NoiseTerrain, shown: Dictionary) -> float:
	var worst: float = 0.0
	for key: Vector3i in shown:
		var size: float = terrain.settings.cell_size / float(1 << key.x)
		for k: int in 12:
			var t: float = (float(k) + 0.37) / 12.0 * size
			for edge: Vector2 in [Vector2(0.0, t), Vector2(t, 0.0)]:
				var at: Vector2 = Vector2(float(key.y) * size, float(key.z) * size) + edge
				# Whichever cell is shown just across the low-x or low-z side.
				var across: Vector2 = at - (Vector2(0.001, 0.0) if edge.x == 0.0 else Vector2(0.0, 0.001))
				for level: int in terrain.max_lod + 1:
					var other_size: float = terrain.settings.cell_size / float(1 << level)
					var other: Vector3i = Vector3i(level, floori(across.x / other_size), floori(across.y / other_size))
					if shown.has(other) and other != key:
						worst = maxf(worst, absf(_cell_height(terrain, key, at) - _cell_height(terrain, other, at)))
	return worst
