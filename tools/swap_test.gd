extends SceneTree
## Checks how ground cells replace each other (NoiseTerrain.swap_style): flies a target about and
## works out the drawn ground height at fixed points every frame, as the terrain shader does.
## Prints the biggest one-frame jump, the widest crack along cell edges, holes and double draws.
## Then the same while cells are built one at a time, fast enough to outrun them, so that big cells give way piece by
## piece (all three styles; jumps are only printed there, as late cells jump further).
## Fails (exit code 1) if EASE jumps by more than a tenth of the INSTANT jump, or anything cracks or leaves holes.
## Run: godot --headless --fixed-fps 60 --path . -s tools/swap_test.gd [-- --speed=120] [--only=built|INSTANT|FADE|EASE] [--mesas] [--canyons]
## --only: just the first part, or just that style of the second. --mesas, --canyons: over land with cliffs, where squares are split either way, so easing
## cells don't end quite on the next shape: up to a quarter is allowed.

const Cover: GDScript = preload("res://tools/cover_check.gd")
const POINTS: int = 1500
const FRAMES: int = 500

var _arrays: Dictionary = {} # Mesh -> [vertices, moves], read once.
var _speed: float = 120.0
var _start: Vector3 = Vector3(600.0, 420.0, 1500.0)
var _mesas: float = 0.0
var _canyons: float = 0.0


func _init() -> void:
	_run()


func _run() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--speed="):
			_speed = float(a.trim_prefix("--speed="))
		if a == "--mesas": # Over land with cliffs instead.
			_mesas = 1.0
			_start = Vector3(11300.0, 420.0, 12300.0)
		if a == "--canyons": # The same, with or without --mesas.
			_canyons = 1.0
			_start = Vector3(11300.0, 420.0, 12300.0)
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var ok: bool = true
	var only: String = ""
	for a: String in args:
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	if only in ["", "built"]:
		var instant: Dictionary = await _fly(NoiseTerrain.SwapStyle.INSTANT, false)
		var eased: Dictionary = await _fly(NoiseTerrain.SwapStyle.EASE, false)
		ok = eased.jump < instant.jump * (0.25 if _mesas + _canyons > 0.0 else 0.1) and eased.crack < 0.05 and eased.holes == 0 and eased.doubles == 0 and eased.swaps > 0
	for style: NoiseTerrain.SwapStyle in [NoiseTerrain.SwapStyle.INSTANT, NoiseTerrain.SwapStyle.FADE, NoiseTerrain.SwapStyle.EASE]:
		if only in ["", NoiseTerrain.SwapStyle.keys()[style]]:
			var late: Dictionary = await _fly(style, true)
			# Moves onto cells 5 or more levels coarser are kept less exactly.
			ok = ok and late.crack < 0.1 and late.holes == 0 and late.doubles == 0 and late.in_part > 0
	print("SWAP TEST %s" % ("PASSED" if ok else "FAILED"))
	quit(0 if ok else 1)


func _fly(style: NoiseTerrain.SwapStyle, late: bool) -> Dictionary:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = load("res://demo/terrain_settings.tres")
	terrain.settings.mesa_strength = _mesas
	terrain.settings.canyon_strength = _canyons
	terrain.swap_style = style
	terrain.trees = late # Without a display no trees are drawn, but cells with trees are never cut in pieces.
	terrain.tree_grid = 4 # Few, as only the ground is looked at.
	terrain.water = false
	terrain.view_cells = 1
	terrain.use_threads = false # Everything wanted is built at once, so both runs are alike.
	terrain.main_thread_budget_ms = 0.001 if late else 100000.0 # One cell a frame, or all of them.
	terrain.cells_per_frame = 1000
	terrain.shift_distance = 0.0
	var target: Node3D = Node3D.new()
	target.position = _start
	root.add_child(target)
	terrain.target = target
	root.add_child(terrain)
	while not terrain._started or (terrain.is_loading() and not late):
		await process_frame
	for i: int in 12 if late else 90: # Late: until the big cells are there.
		await process_frame
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 5
	var points: Array[Vector2] = []
	for i: int in floori(POINTS * 0.2) if late else POINTS:
		points.append(Vector2(random.randf_range(-1400.0, 2600.0) + _start.x - 600.0, random.randf_range(-1400.0, 2600.0) + _start.z - 1500.0))
	var last: PackedFloat32Array = PackedFloat32Array()
	var out: Dictionary = {"jump": 0.0, "crack": 0.0, "holes": 0, "doubles": 0, "swaps": 0, "in_part": 0}
	var shown: Dictionary = {}
	for frame: int in FRAMES:
		# Out and back again, turning round at an odd moment to catch eases half way.
		var way: float = -1.0 if (frame > 230 and frame < 245) or frame > 300 else 1.0
		target.position += Vector3(0.6, 0.0, -0.8) * way * _speed * (4.0 if late else 1.0) / 60.0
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
		if late:
			var faults: Vector3i = Cover.find_faults(terrain)
			out.doubles += faults.x
			out.holes += faults.y
			out.in_part += faults.z
		if frame % (20 if late else 5) == 0:
			out.crack = maxf(out.crack, _worst_crack(terrain, shown))
	print("%s: biggest one-frame jump %.2f m, widest crack %.3f m, holes %d, double draws %d, cells swapped in %d" % [
		NoiseTerrain.SwapStyle.keys()[style] + (", cells late" if late else ""), out.jump, out.crack, out.holes, out.doubles, out.swaps])
	terrain.queue_free()
	target.queue_free()
	_arrays.clear()
	await process_frame
	return out


## Drawn height at a point, from every shown cell that covers it (there should be one).
func _heights(terrain: NoiseTerrain, p: Vector2) -> Array[float]:
	var out: Array[float] = []
	for key: Vector3i in Cover.cells_at(terrain, p.x, p.y):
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
	if terrain._turns_squares:
		# As the mesh has it: the heights the cell was built with choose, not where they have eased to.
		var verts: PackedVector3Array = terrain._nodes[key].mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] if not _arrays.has(terrain._nodes[key].mesh) else _arrays[terrain._nodes[key].mesh][0]
		var a: int = j * (n + 1) + i
		if NoiseTerrain._turned(verts[a].y, verts[a + 1].y, verts[a + n + 1].y, verts[a + n + 2].y):
			var third: float = _point(terrain, key, i, j + 1) * (tz - tx) if tz > tx else _point(terrain, key, i + 1, j) * (tx - tz)
			return _point(terrain, key, i, j) * (1.0 - maxf(tx, tz)) + third + _point(terrain, key, i + 1, j + 1) * minf(tx, tz)
	if tx + tz <= 1.0:
		return _point(terrain, key, i, j) * (1.0 - tx - tz) + _point(terrain, key, i + 1, j) * tx + _point(terrain, key, i, j + 1) * tz
	return _point(terrain, key, i + 1, j + 1) * (tx + tz - 1.0) + _point(terrain, key, i, j + 1) * (1.0 - tx) + _point(terrain, key, i + 1, j) * (1.0 - tz)


## Height of one point of a cell, moved as terrain.gdshader's vertex() moves it.
func _point(terrain: NoiseTerrain, key: Vector3i, i: int, j: int) -> float:
	var n: int = terrain.cell_resolution
	var cell: MeshInstance3D = terrain._nodes[key]
	if not _arrays.has(cell.mesh):
		var arrays: Array = cell.mesh.surface_get_arrays(0)
		_arrays[cell.mesh] = [arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_CUSTOM0], arrays[Mesh.ARRAY_CUSTOM2], arrays[Mesh.ARRAY_TEX_UV]]
	var data: Array = _arrays[cell.mesh]
	var v: int = j * (n + 1) + i
	var from: int = 0
	var to: int = 0
	var start: float = -100.0
	var uv: float = data[3][v].x
	var edge: int = int(uv)
	if edge > 0:
		var drops: Vector4i = _uniform(cell, "edge_drop", Vector4i.ZERO)
		var e: int = edge - 1
		var part: int = mini(int((uv - float(edge)) / 0.875 * 8.0 + 0.01), 7)
		if edge > 4:
			var row: int = (edge - 5) & 1
			var column: int = (edge - 5) >> 1
			e = row
			part = column * 7
			var drop: int = (drops[e] >> (part * 4)) & 15
			var other: int = (drops[2 + column] >> (row * 28)) & 15
			if other > drop or (other == drop and _edge_start(cell, 2 + column, row * 7) > _edge_start(cell, e, part)):
				e = 2 + column
				part = row * 7
		to = (drops[e] >> (part * 4)) & 15
		from = (_uniform(cell, "edge_from", Vector4i.ZERO)[e] >> (part * 4)) & 15
		start = _edge_start(cell, e, part)
	else:
		var shape: Vector3 = _uniform(cell, "cell_ease", Vector3(0.0, 0.0, -100.0))
		from = int(shape.x)
		to = int(shape.y)
		start = shape.z
	var done: float = smoothstep(0.0, 1.0, (terrain._clock - start) / terrain.swap_seconds)
	return data[0][v].y + lerpf(_move(data, v, from), _move(data, v, to), done)


func _move(data: Array, v: int, levels: int) -> float:
	if levels > 4:
		return (data[2] as PackedByteArray).decode_half(v * 8 + (levels - 5) * 2)
	return 0.0 if levels == 0 else data[1][v * 4 + levels - 1]


func _edge_start(cell: MeshInstance3D, e: int, part: int) -> float:
	return _uniform(cell, "edge_start_%d" % part, Vector4(-100.0, -100.0, -100.0, -100.0))[e]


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
				if not Cover.cells_at(terrain, at.x + 0.001, at.y + 0.001).has(key):
					continue # Not one of its pieces that are drawn.
				# Whichever cell is shown just across the low-x or low-z side.
				var across: Vector2 = at + (Vector2(-0.001, 0.001) if edge.x == 0.0 else Vector2(0.001, -0.001))
				for other: Vector3i in Cover.cells_at(terrain, across.x, across.y):
					if other != key:
						worst = maxf(worst, absf(_cell_height(terrain, key, at) - _cell_height(terrain, other, at)))
			# And across the other two sides, where a bigger cell is drawn in part.
			for edge: Vector2 in [Vector2(size, t), Vector2(t, size)]:
				var at: Vector2 = Vector2(float(key.y) * size, float(key.z) * size) + edge
				if not Cover.cells_at(terrain, at.x - 0.001, at.y - 0.001).has(key):
					continue
				var across: Vector2 = at + (Vector2(0.001, -0.001) if edge.x == size else Vector2(-0.001, 0.001))
				for other: Vector3i in Cover.cells_at(terrain, across.x, across.y):
					if other.x < key.x:
						worst = maxf(worst, absf(_cell_height(terrain, key, at) - _cell_height(terrain, other, at)))
	return worst
