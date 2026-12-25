extends SceneTree
## Screenshots of the surface test scene to user://shots. Needs a display.
## godot --path . -s tools/surface_shots.gd [-- --only=low,grey] [--eight-bit] [--noise-slabs] [--no-cache]
## "--view=name:x:y:z:pitch:yaw" takes your own views instead (repeatable).

# Name, camera position, camera angles, plain grey, sun height.
var _varShotArray: Array[Array] = [
	["start", Vector3(0.0, 1.7, 4.0), Vector3(-25.0, 0.0, 0.0), false, 16.0],
	["grey", Vector3(0.0, 1.7, 4.0), Vector3(-25.0, 0.0, 0.0), true, 16.0],
	["low", Vector3(0.0, 0.6, 3.5), Vector3(-12.0, 0.0, 0.0), false, 10.0],
	["above", Vector3(0.0, 14.0, 0.0), Vector3(-90.0, 0.0, 0.0), false, 16.0],
	["above_grey", Vector3(0.0, 14.0, 0.0), Vector3(-90.0, 0.0, 0.0), true, 16.0],
	["whole", Vector3(0.0, 56.0, 0.0), Vector3(-90.0, 0.0, 0.0), false, 16.0],
]


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1600, 900)
	var strOnlyArray: PackedStringArray = PackedStringArray()
	var varOwnArray: Array[Array] = []
	var nodScene: Node3D = (load("res://demo/surface_test.tscn") as PackedScene).instantiate()
	for strOption: String in OS.get_cmdline_user_args():
		if strOption.begins_with("--only="):
			strOnlyArray = strOption.trim_prefix("--only=").split(",")
		elif strOption == "--eight-bit":
			nodScene.surface.half_float = false
		elif strOption == "--noise-slabs":
			nodScene.surface.layers[-1] = nodScene.other_slabs
		elif strOption == "--no-cache":
			nodScene._objLibrary.use_cache = false
		elif strOption.begins_with("--view="):
			var strPartArray: PackedStringArray = strOption.trim_prefix("--view=").split(":")
			varOwnArray.append([strPartArray[0], Vector3(float(strPartArray[1]), float(strPartArray[2]), float(strPartArray[3])),
				Vector3(float(strPartArray[4]), float(strPartArray[5]), 0.0), false, 16.0])
	root.add_child(nodScene)
	while not nodScene.bolReady:
		await process_frame
	nodScene.get_node("HUD").visible = false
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
		for intFrame: int in 6:
			await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("user://shots/surface_%s.png" % varShot[0])
		print("shot %s" % varShot[0])
	print("shots in ", ProjectSettings.globalize_path("user://shots"))
	quit()
