extends SceneTree
## Checks the atmosphere of the web and phones: H puts its sky, haze and sunlight in place of the painted ones and gives them back, the
## choice is kept over a restart, and the air it works out makes sense. Also that no script a web build loads names a class it lacks.
## Fails with an exit code. Run: godot --headless --path . --rendering-method gl_compatibility -s tools/web_atmosphere_test.gd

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


## Nothing is drawn without a display, so what happens before each drawing is called here.
func _draw(air: DemoAtmosphere) -> WebAtmosphere:
	for i: int in 3:
		await process_frame
	var web: WebAtmosphere = air._web
	if web != null:
		web._update()
	return web


## Web builds have no RenderingDevice and nothing that belongs to it. A script that names it, or names a script that does, fills the browser's
## console with errors at start-up, and can stop other scripts that name it from loading. Nothing else shows this short of an export.
func _find_desktop_only(folder: String, found: PackedStringArray) -> void:
	var word: RegEx = RegEx.create_from_string("\\b(RenderingDevice|RD[A-Z]\\w+|\\w*[a-z]RD|SunshineAtmosphere|SunshineSDF\\w*)\\b")
	var aside: RegEx = RegEx.create_from_string("\"\"\"[\\s\\S]*?\"\"\"|\"[^\"\\n]*\"|#[^\\n]*") # Strings and comments.
	for file: String in DirAccess.get_files_at(folder):
		if file.get_extension() == "gd":
			var hit: RegExMatch = word.search(aside.sub(FileAccess.get_file_as_string(folder.path_join(file)), "", true))
			if hit != null:
				found.append("%s names %s" % [file, hit.get_string()])
	for inner: String in DirAccess.get_directories_at(folder):
		_find_desktop_only(folder.path_join(inner), found)


func _run() -> void:
	var desktop_only: PackedStringArray = PackedStringArray()
	for folder: String in ["res://demo", "res://addons/noise_terrain", "res://addons/web_atmosphere", "res://addons/noisy_water", "res://web_clouds", "res://web_shared"]:
		_find_desktop_only(folder, desktop_only)
	_check(desktop_only.is_empty(), "no script of a web build names a class it lacks %s" % ", ".join(desktop_only))
	change_scene_to_file("res://demo/demo.tscn")
	await scene_changed
	var terrain: NoiseTerrain = current_scene.get_node("NoiseTerrain")
	while terrain.start_stage < 3:
		await process_frame
	var air: DemoAtmosphere = current_scene.get_node("Atmosphere")
	var sun: DirectionalLight3D = current_scene.get_node("Sun")
	var environment: Environment = (current_scene.get_node("WorldEnvironment") as WorldEnvironment).environment
	var plain: Color = sun.light_color
	_check(not DemoAtmosphere.has_compute_effects(), "runs without Forward+")
	_check(not air.is_on() and air._web == null and environment.fog_enabled, "off at first, and nothing of it made")
	_press(KEY_H)
	var web: WebAtmosphere = await _draw(air)
	_check(air.is_on() and web != null and web.visible and web._environment == environment, "H puts its sky in place")
	_check(not environment.fog_enabled, "the fog is off, so land is not hazed twice")
	_check(sun.light_color.b < plain.b and sun.light_color.r > sun.light_color.b, "the air warms the sunlight")
	_check(is_equal_approx(web.water_height, terrain.settings.sea_level + terrain.settings.tide), "it knows where the water is")
	_press(KEY_H)
	web = await _draw(air)
	_check(not air.is_on() and not web.visible and web._environment == null and environment.fog_enabled, "H gives the painted sky and the fog back")
	_check(sun.light_color.is_equal_approx(plain), "and the sun its colour")

	air.density = 1.0
	_press(KEY_H)
	web = await _draw(air)
	var low: Color = web.get_sunlight_colour(Vector3(cos(0.1), sin(0.1), 0.0), 0.0)
	var set_sun: Color = web.get_sunlight_colour(Vector3(cos(0.1), -sin(0.1), 0.0), 0.0)
	_check(low.r > low.g and low.g > low.b and low.b > 0.0, "a low sun is red")
	_check(set_sun.r == 0.0, "no sunlight after sunset")
	var good: bool = true
	for picture: Image in [web._sunlight_texture.get_image(), web._bounce_texture.get_image()]:
		for y: int in picture.get_height():
			for x: int in picture.get_width():
				var c: Color = picture.get_pixel(x, y)
				good = good and is_finite(c.r) and is_finite(c.g) and is_finite(c.b) and minf(c.r, minf(c.g, c.b)) >= 0.0 and maxf(c.r, maxf(c.g, c.b)) <= 1.0
	_check(good, "the tables of the air hold sound values")

	_press(KEY_C) # Starts the scene again.
	await scene_changed
	terrain = current_scene.get_node("NoiseTerrain")
	while terrain.start_stage < 3:
		await process_frame
	air = current_scene.get_node("Atmosphere")
	web = await _draw(air)
	_check(air.is_on() and web != null and web.visible, "the choice is kept when the scene starts again")
	print("ALL GOOD" if _failed == 0 else "%d FAILED" % _failed)
	quit(mini(_failed, 1))
