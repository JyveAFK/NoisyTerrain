extends SceneTree
## Screenshots of the impostor lab (single tree and forest with the heat map) to user://shots.
## godot --path . -s tools/impostor_lab_shots.gd [-- --tree=1]

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1600, 900)
	var lab: Control = load("res://demo/impostor_lab.tscn").instantiate()
	root.add_child(lab)
	DirAccess.make_dir_recursive_absolute("user://shots")
	var tree: int = 0
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--tree="):
			tree = int(a.trim_prefix("--tree="))
	await _settle(lab)
	if tree != 0:
		lab._tree_pick.select(tree)
		lab._on_tree(tree)
		await _settle(lab)
	await _shot("lab_single")
	lab._layout.select(TreeImpostor.Layout.TRIANGLES)
	lab._apply_layout()
	await _shot("lab_single_triangles")
	lab._layout.select(TreeImpostor.Layout.BANDS)
	lab._apply_layout()
	lab._on_mode(1)
	await _shot("lab_forest")
	lab._heat.button_pressed = true
	await _shot("lab_forest_heat")
	lab._camera_preset("Ground")
	await _shot("lab_forest_ground_heat")
	lab._heat.button_pressed = false
	await _shot("lab_forest_ground")
	print("shots in ", ProjectSettings.globalize_path("user://shots"))
	quit()


func _settle(lab: Control) -> void:
	for i: int in 5:
		await process_frame
	while lab._busy:
		await process_frame


func _shot(name: String) -> void:
	for i: int in 6:
		await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("user://shots/%s.png" % name)
