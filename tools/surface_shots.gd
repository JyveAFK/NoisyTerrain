extends SceneTree
## Screenshots of the surface test scene to user://shots. Needs a display.
## godot --path . -s tools/surface_shots.gd [-- --only=low,grey] [--eight-bit] [--no-cache]
## "--view=name:x:y:z:pitch:yaw" takes your own views instead (repeatable).
## --hud keeps the text and the debug pictures. --missing paints the ground red where a coarser tile stands in.
## --fly also takes shots in flight, and compares each with the same view once all its tiles are baked.

# Name, camera position, camera angles, plain grey, sun height.
var _varShotArray: Array[Array] = [
	["start", Vector3(0.0, 1.7, 4.0), Vector3(-25.0, 0.0, 0.0), false, 16.0],
	["grey", Vector3(0.0, 1.7, 4.0), Vector3(-25.0, 0.0, 0.0), true, 16.0],
	["low", Vector3(0.0, 0.6, 3.5), Vector3(-12.0, 0.0, 0.0), false, 10.0],
	["above", Vector3(0.0, 14.0, 0.0), Vector3(-90.0, 0.0, 0.0), false, 16.0],
	["above_grey", Vector3(0.0, 14.0, 0.0), Vector3(-90.0, 0.0, 0.0), true, 16.0],
	["high", Vector3(-6.0, 15.0, 14.0), Vector3(-45.0, -20.0, 0.0), false, 16.0],
	["whole", Vector3(0.0, 56.0, 0.0), Vector3(-90.0, 0.0, 0.0), false, 16.0],
	["far", Vector3(0.0, 40.0, 0.0), Vector3(-14.0, 30.0, 0.0), false, 16.0],
	["higher", Vector3(0.0, 300.0, 0.0), Vector3(-35.0, 30.0, 0.0), false, 16.0],
]
# Name, metres a second, height, pitch.
var _varFlightArray: Array[Array] = [
	["walk", 3.0, 1.7, -15.0],
	["fly", 120.0, 25.0, -20.0],
	["race", 916.0, 60.0, -15.0],
]


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1600, 900)
	var strOnlyArray: PackedStringArray = PackedStringArray()
	var varOwnArray: Array[Array] = []
	var bolHud: bool = false
	var bolFly: bool = false
	var nodScene: Node3D = (load("res://demo/surface_test.tscn") as PackedScene).instantiate()
	for strOption: String in OS.get_cmdline_user_args():
		if strOption.begins_with("--only="):
			strOnlyArray = strOption.trim_prefix("--only=").split(",")
		elif strOption == "--eight-bit":
			nodScene.surface.half_float = false
		elif strOption == "--no-cache":
			nodScene.objStream.objLibrary.use_cache = false
		elif strOption == "--hud":
			bolHud = true
		elif strOption == "--fly":
			bolFly = true
		elif strOption == "--missing":
			nodScene._matGround.set_shader_parameter("show_missing", true)
		elif strOption.begins_with("--view="):
			var strPartArray: PackedStringArray = strOption.trim_prefix("--view=").split(":")
			varOwnArray.append([strPartArray[0], Vector3(float(strPartArray[1]), float(strPartArray[2]), float(strPartArray[3])),
				Vector3(float(strPartArray[4]), float(strPartArray[5]), 0.0), false, 16.0])
	root.add_child(nodScene)
	while not nodScene.bolReady:
		await process_frame
	nodScene.get_node("HUD").visible = bolHud
	DirAccess.make_dir_recursive_absolute("user://shots")
	for varShot: Array in (_varShotArray if varOwnArray.is_empty() else varOwnArray):
		if not strOnlyArray.is_empty() and not strOnlyArray.has(varShot[0]):
			continue
		var nodCamera: Camera3D = nodScene.get_node("Camera")
		nodCamera.position = varShot[1]
		nodCamera.rotation_degrees = varShot[2]
		nodScene.set_plain_grey(varShot[3])
		nodScene.sun_height = varShot[4]
		nodScene.place_sun()
		await _settle(nodScene)
		root.get_texture().get_image().save_png("user://shots/surface_%s.png" % varShot[0])
		print("shot %s" % varShot[0])
	if bolFly:
		for varFlight: Array in _varFlightArray:
			await _fly(nodScene, varFlight)
	print("shots in ", ProjectSettings.globalize_path("user://shots"))
	quit()


## Waits until every tile the view needs is baked and drawn.
func _settle(nodScene: Node3D) -> void:
	for intFrame: int in 3:
		await RenderingServer.frame_post_draw
	var fltStarted: float = float(Time.get_ticks_msec())
	var intCalm: int = 0
	while intCalm < 4 and float(Time.get_ticks_msec()) - fltStarted < 60000.0:
		# Two more looks, as a full atlas makes everything coarser step by step.
		nodScene.objStream._fltPicked = -1000.0
		await RenderingServer.frame_post_draw
		intCalm = intCalm + 1 if nodScene.objStream.is_settled() else 0
	if intCalm < 4:
		print("WRONG: not all tiles were baked in a minute")


## Flies for 2 s of 60 frames each, however slowly this machine draws them, and past an origin shift.
func _fly(nodScene: Node3D, varFlight: Array) -> void:
	var nodCamera: Camera3D = nodScene.get_node("Camera")
	nodScene.set_plain_grey(false)
	nodScene.sun_height = 16.0
	nodScene.place_sun()
	nodCamera.position = Vector3(4090.0 - 0.8 * float(varFlight[1]), varFlight[2], 100.0)
	nodCamera.rotation_degrees = Vector3(varFlight[3], -90.0, 0.0)
	await _settle(nodScene)
	for intFrame: int in 120:
		nodCamera.position.x += float(varFlight[1]) / 60.0
		if intFrame % 6 == 0:
			nodScene.objStream._fltPicked = -1000.0
		else:
			nodScene.objStream._fltPicked = float(Time.get_ticks_usec()) / 1000000.0
		await RenderingServer.frame_post_draw
	var imgFlying: Image = root.get_texture().get_image()
	var intWaiting: int = nodScene.objStream.objPages.get_missing_count()
	await _settle(nodScene)
	var imgSettled: Image = root.get_texture().get_image()
	imgFlying.save_png("user://shots/surface_%s.png" % varFlight[0])
	imgSettled.save_png("user://shots/surface_%s_settled.png" % varFlight[0])
	print("shot %s: %d of %d tiles waiting; %.2f of 255 apart from the settled view on average; origin at %.0f" % [varFlight[0], intWaiting,
		nodScene.objStream.objPages.intWanted, float(imgFlying.compute_image_metrics(imgSettled, false)["mean"]), nodScene.fltOriginX])
