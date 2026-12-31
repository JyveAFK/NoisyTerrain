extends SceneTree
## Checks NoisyWater on the demo's terrain: it hides the terrain's own water, N changes between the two and is kept over a restart,
## it fills at the sea level plus the tide, knows how deep the lakes are, and stays in place when the origin moves.
## Fails with an exit code. Run: godot --headless --path . -s tools/water_test.gd

const LAKE: Vector2 = Vector2(900.0, 300.0) # A shore of the lake next to the start.

var _failed: int = 0


func _init() -> void:
	_run.call_deferred()


func _check(good: bool, what: String) -> void:
	print("%s  %s" % ["ok    " if good else "FAILED", what])
	if not good:
		_failed += 1


func _press(key: Key) -> void:
	for down: bool in [true, false]:
		var event: InputEventKey = InputEventKey.new()
		event.keycode = key
		event.pressed = down
		root.push_input(event)


func _wait(frames: int) -> void:
	for i: int in frames:
		await process_frame


## The largest difference between the depth the water knows and the real one, near a scene position.
func _depth_error(terrain: NoiseTerrain, water: NoisyWater, at: Vector2) -> float:
	var worst: float = 0.0
	for j: int in 9:
		for i: int in 9:
			var x: float = at.x + float(i - 4) * 12.0
			var z: float = at.y + float(j - 4) * 12.0
			var real: float = clampf(water.get_level() - terrain.get_height(x, z), -NoisyWaterGroundMap.MOST, NoisyWaterGroundMap.MOST) # As the water keeps it.
			worst = maxf(worst, absf(water.get_water_depth(x, z) - real))
	return worst


func _run() -> void:
	change_scene_to_file("res://demo/demo.tscn")
	await scene_changed
	var terrain: NoiseTerrain = current_scene.get_node("NoiseTerrain")
	var water: NoisyWater = current_scene.get_node("NoisyWater")
	var camera: Camera3D = current_scene.get_node("FlyCamera")
	camera.set_process(false)
	while terrain.start_stage < 3:
		await process_frame
	await _wait(5)
	var own: Node3D = terrain._water_node
	_check(water.visible and not own.visible, "NoisyWater is on at first, and the terrain's own water hidden")
	_press(KEY_N)
	await _wait(2)
	_check(not water.visible and own.visible, "N brings the terrain's own water back")

	_press(KEY_C) # Starts the scene again.
	await scene_changed
	terrain = current_scene.get_node("NoiseTerrain")
	water = current_scene.get_node("NoisyWater")
	camera = current_scene.get_node("FlyCamera")
	camera.set_process(false)
	_check(not water.visible, "the choice is kept when the scene starts again")
	while terrain.start_stage < 3:
		await process_frame
	_press(KEY_N)
	await _wait(2)
	own = terrain._water_node
	_check(water.visible and not own.visible, "N turns NoisyWater on again")

	_check(is_equal_approx(water.get_level(), terrain.settings.sea_level), "it fills at the sea level")
	terrain.settings.tide = 1.5
	_check(is_equal_approx(water.get_level(), terrain.settings.sea_level + 1.5), "and follows the tide")
	terrain.settings.tide = 0.0
	var origin: Vector2 = terrain.get_origin()
	camera.global_position = Vector3(LAKE.x - origin.x, 20.0, LAKE.y - origin.y)
	await _wait(300) # It reads the ground a little each frame.
	origin = terrain.get_origin()
	var error: float = _depth_error(terrain, water, LAKE - origin)
	_check(error < 1.0, "it knows the depth round the shore (within %.2f m)" % error)

	var far: Vector2 = LAKE + Vector2(12000.0, 0.0) # Further than the origin stays put.
	camera.global_position = Vector3(far.x - origin.x, 400.0, far.y - origin.y)
	await _wait(300)
	_check(terrain.get_origin() != origin, "the origin moved")
	origin = terrain.get_origin()
	error = _depth_error(terrain, water, far - origin)
	_check(error < 1.0, "it still knows the depth after that (within %.2f m)" % error)
	print("ALL GOOD" if _failed == 0 else "%d FAILED" % _failed)
	quit(mini(_failed, 1))
