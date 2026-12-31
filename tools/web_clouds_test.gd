extends SceneTree
## Checks the demo's web clouds: B puts them in place of the painted ones and back, the choice is kept over a restart,
## and they stay over the same land when the origin moves.
## Fails with an exit code. Run: godot --headless --path . -s tools/web_clouds_test.gd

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


func _run() -> void:
	change_scene_to_file("res://demo/demo.tscn")
	await scene_changed
	var terrain: NoiseTerrain = current_scene.get_node("NoiseTerrain")
	while terrain.start_stage < 3:
		await process_frame
	var web: DemoWebClouds = current_scene.get_node("WebClouds")
	var painted: NoiseTerrainSky = current_scene.get_node("NoiseTerrainSky")
	_check(not web.is_on() and painted.clouds_enabled and web.get_child_count() == 0, "off at first, and nothing of them loaded")
	_press(KEY_B)
	await _wait(5)
	_check(web.is_on() and not painted.clouds_enabled and web.get_child_count() == 1, "B puts them in place of the painted clouds")
	_press(KEY_B)
	await _wait(5)
	var clouds: WebCloudRenderer = web.get_child(0)
	_check(not web.is_on() and painted.clouds_enabled and clouds.fltOpacity == 0.0, "B brings the painted clouds back")
	_press(KEY_B)

	_press(KEY_C) # Starts the scene again.
	await scene_changed
	terrain = current_scene.get_node("NoiseTerrain")
	while terrain.start_stage < 3:
		await process_frame
	web = current_scene.get_node("WebClouds")
	painted = current_scene.get_node("NoiseTerrainSky")
	_check(web.is_on() and web.get_child_count() == 1 and not painted.clouds_enabled, "the choice is kept when the scene starts again")

	clouds = web.get_child(0)
	var camera: Camera3D = current_scene.get_node("FlyCamera")
	camera.set_process(false)
	camera.global_position = Vector3(12000.0, 400.0, -9000.0) - terrain.to_world(Vector3.ZERO) # Further than the origin stays put.
	var origin: Vector2 = terrain.get_origin()
	await _wait(10)
	_check(terrain.get_origin() != origin, "the origin moved")
	origin = terrain.get_origin()
	_check(clouds.vc3WorldOffset.is_equal_approx(Vector3(origin.x, -web.raised, origin.y)), "the clouds stay over the same land")
	print("ALL GOOD" if _failed == 0 else "%d FAILED" % _failed)
	quit(mini(_failed, 1))
