extends SceneTree
## Checks that trees near you show early while new land is being built, not at the end. Starts up, then jumps to land not
## seen before, and prints how much of the countdown was left when trees could first show ahead of the camera, at half of
## the places there and at nearly all. Then flies fast over new land and prints how often there were trees ahead, and
## counts down again after a dash. Fails with an exit code.
## Run: godot --headless --path . -s tools/tree_wait_test.gd
## Options, after "--": --speed=916 for the flight in metres per second, --style=EASE for another swap_style.

const Cover: GDScript = preload("res://tools/cover_check.gd")
const _LONGEST: int = 180000 # Milliseconds.
const _DASH: float = 6.0 # Seconds.
const _DASH_SPEED: float = 6000.0 # Metres per second.
const _FLIGHT: float = 20.0 # Seconds.

var _failed: bool = false
var _terrain: NoiseTerrain
var _camera: Camera3D
var _speed: float = 916.0


func _init() -> void:
	_run()


func _run() -> void:
	_terrain = NoiseTerrain.new()
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--speed="):
			_speed = float(a.trim_prefix("--speed="))
		elif a.begins_with("--style="):
			_terrain.swap_style = NoiseTerrain.SwapStyle[a.trim_prefix("--style=")]
	_terrain.settings = load("res://demo/terrain_settings.tres")
	_terrain.target_fps = 0
	_terrain.max_jobs = 2
	_camera = Camera3D.new()
	root.add_child(_camera)
	_camera.current = true
	_terrain.target = _camera
	root.add_child(_terrain)
	while not _terrain._started:
		await process_frame
	_place(1500.0)
	await _count_down("Start-up")
	var x: float = 101500.0
	_place(x)
	await _count_down("New land")

	# On over new land, at an even speed whatever the frame rate.
	var flown: float = 0.0
	var frames: int = 0
	var with_trees: float = 0.0
	var wrong: int = 0
	var slowest: float = 0.0
	var costs: Array[float] = []
	var began: int = Time.get_ticks_msec()
	while flown < _FLIGHT:
		flown = (Time.get_ticks_msec() - began) / 1000.0
		_place(x + flown * _speed)
		await create_timer(0.0166).timeout
		var start: int = Time.get_ticks_usec()
		_terrain._resolve()
		costs.append((Time.get_ticks_usec() - start) / 1000.0)
		slowest = maxf(slowest, costs[-1])
		frames += 1
		with_trees += _share_with_trees()
		var faults: Vector3i = Cover.find_faults(_terrain)
		wrong += faults.x + faults.y
	costs.sort()
	print("Flying at %.0f m/s: trees at %.0f%% of the places ahead, %d cells waiting at the end" % [_speed, 100.0 * with_trees / frames, _terrain.get_pending_count()])
	print("   working out what to show: %.2f ms median, %.2f ms at most, %d cells held" % [costs[floori(costs.size() * 0.5)], slowest, _terrain.get_cell_count()])
	_check(wrong == 0, "no land is missing or drawn twice")
	# Faster than cells can be built, then a sudden stop.
	x += flown * _speed
	began = Time.get_ticks_msec()
	flown = 0.0
	while flown < _DASH:
		flown = (Time.get_ticks_msec() - began) / 1000.0
		_place(x + flown * _DASH_SPEED)
		await create_timer(0.0166).timeout
	await _count_down("Stopping after a dash")
	print("TREE WAIT TEST %s" % ("FAILED" if _failed else "PASSED"))
	quit(1 if _failed else 0)


## Waits until everything is built, watching when trees could first show ahead.
func _count_down(what: String) -> void:
	await process_frame
	await process_frame
	var began: int = Time.get_ticks_msec()
	var most: int = _terrain.get_pending_count()
	var left: Array[int] = [-1, -1, -1, -1] # Cells still waiting at the first trees, at half of the places, at 90% of them, and under you.
	var wrong: int = 0
	print(what)
	while Time.get_ticks_msec() - began < _LONGEST:
		var share: float = _share_with_trees()
		var faults: Vector3i = Cover.find_faults(_terrain)
		wrong += faults.x + faults.y
		var at: Vector3 = _terrain.to_world(_camera.position)
		for i: int in 4:
			if left[i] < 0 and (share if i < 3 else float(_has_trees(at.x, at.z))) >= [0.001, 0.5, 0.9, 1.0][i]:
				left[i] = _terrain.get_pending_count()
				print("   %s: %d of %d cells waiting, after %.1f s" % [["first trees", "half", "nearly all", "under you"][i], left[i], most, (Time.get_ticks_msec() - began) / 1000.0])
		if not _terrain.is_loading():
			break
		await process_frame
	print("   everything built after %.1f s" % ((Time.get_ticks_msec() - began) / 1000.0))
	_check(wrong == 0, "no land is missing or drawn twice")
	_check(left[0] > most * 0.6 and left[2] > most * 0.5 and left[3] > most * 0.5, "trees ahead show early in the countdown")


func _check(ok: bool, what: String) -> void:
	print("%s: %s" % ["ok" if ok else "WRONG", what])
	_failed = _failed or not ok


## Puts the camera 300 m above the land, this many metres along x from the world's origin, looking along x and level.
func _place(x: float) -> void:
	var origin: Vector2 = _terrain.get_origin()
	_camera.position = Vector3(x - origin.x, maxf(_terrain.settings.height(x, 1500.0), 0.0) + 300.0, 1500.0 - origin.y)
	_camera.basis = Basis.looking_at(Vector3.RIGHT)


## The share of the places up to 2 km ahead, 45 degrees to either side, where the cell shown is one that has trees if any grow there.
func _share_with_trees() -> float:
	var good: int = 0
	var all: int = 0
	var at: Vector3 = _terrain.to_world(_camera.position)
	for out: int in range(250, 2001, 250):
		for side: int in range(-out, out + 1, 250):
			all += 1
			good += int(_has_trees(at.x + out, at.z + side))
	return float(good) / float(all)


## Whether the cell shown at a place is one that has trees.
func _has_trees(x: float, z: float) -> bool:
	return Cover.cell_at(_terrain, x, z).x >= _terrain._tree_top_lod
