extends SceneTree
## Checks the demo's about page: its texts are the same as LICENSE and CREDITS.md, every part of Godot is listed with its license,
## and opening it stops the flying until it is closed. Fails with an exit code.
## Run: godot --headless --path . -s tools/about_test.gd

var _failed: int = 0


func _init() -> void:
	_run()


func _check(good: bool, what: String) -> void:
	print("%s  %s" % ["ok    " if good else "FAILED", what])
	if not good:
		_failed += 1


func _same(path: String, text: String) -> bool:
	return FileAccess.get_file_as_string(path).replace("\r", "").strip_edges() == text.replace("\r", "").strip_edges()


func _press(key: Key) -> void:
	for down: bool in [true, false]:
		var event: InputEventKey = InputEventKey.new()
		event.keycode = key
		event.pressed = down
		root.push_input(event)


func _run() -> void:
	_check(_same("res://LICENSE", DemoAboutText.LICENSE), "the license is the same as LICENSE")
	_check(_same("res://CREDITS.md", DemoAboutText.CREDITS), "the credits are the same as CREDITS.md")
	_check(_same("res://addons/SunshineAtmosphere/LICENSE.txt", DemoAboutText.SUNSHINE_ATMOSPHERE) and DemoAboutPage.text_of(0).contains(
		DemoAboutText.SUNSHINE_ATMOSPHERE), "the license of SunshineAtmosphere is the same as in its folder, and shown")
	var sdf_shown: bool = true
	for path: String in ["res://addons/SunshineSDF/LICENSE.txt", "res://addons/SunshineSDF/Compute/atmosphere/LICENSE.txt"]:
		for line: String in FileAccess.get_file_as_string(path).split("\n", false):
			sdf_shown = sdf_shown and DemoAboutText.SUNSHINE_ATMOSPHERE.contains(line.strip_edges())
	_check(sdf_shown, "every line of the licenses of SunshineSDF is shown with it")
	var parts: String = DemoAboutPage.text_of(2)
	var missing: int = 0
	var licenses: Dictionary = Engine.get_license_info()
	for part: Dictionary in Engine.get_copyright_info():
		missing += 0 if parts.contains("# %s\n" % part["name"]) else 1
	for title: String in licenses:
		missing += 0 if parts.contains((licenses[title] as String).strip_edges()) else 1
	_check(missing == 0 and licenses.size() > 0, "%d parts of Godot and %d licenses listed, %d missing" % [
		Engine.get_copyright_info().size(), licenses.size(), missing])
	_check(DemoAboutPage.text_of(1).contains(Engine.get_license_text().strip_edges()), "Godot's own license is there")

	var scene: Node = load("res://demo/demo.tscn").instantiate()
	scene.get_node("LoadingCover").free()
	root.add_child(scene)
	await process_frame
	var page: DemoAboutPage = scene.get_node("About")
	var camera: Camera3D = scene.get_node("FlyCamera")
	var hud: Label = scene.get_node("HUD/Info")
	_check(not page.visible, "closed at first")
	_press(KEY_L)
	await process_frame
	_check(page.visible and not camera.can_process(), "L opens it and stops the flying")
	_press(KEY_F3)
	_check(hud.visible, "the demo's other keys wait")
	_press(KEY_L)
	_check(not page.visible and camera.can_process(), "L closes it and the flying goes on")
	_press(KEY_F3)
	_check(not hud.visible, "the demo's other keys work again")
	_press(KEY_L)
	_press(KEY_ESCAPE)
	_check(not page.visible, "Esc closes it")

	# By touch: the stick is held as About is tapped, and the ends of both touches never arrive.
	var touch: DemoTouchControls = scene.get_node("HUD/Touch")
	touch.size = Vector2(1600.0, 900.0)
	touch._finger_down(0, Vector2(200.0, 700.0))
	touch._finger_moved(0, Vector2(200.0, 600.0))
	_check(camera.touch_move != Vector3.ZERO, "the stick flies")
	touch._finger_down(1, touch._place("About"))
	_check(page.visible and camera.touch_move == Vector3.ZERO, "About opens it by touch, and lets go of the stick")
	page.close()
	print("about_test: %s" % ("all good" if _failed == 0 else "%d FAILED" % _failed))
	quit(1 if _failed > 0 else 0)
