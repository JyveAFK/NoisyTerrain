extends Label
## On-screen read-out: frame rate, position, cells on screen and streaming progress. F3 hides it.
## T turns the detailed ground on and off, to compare. M does the same with mesas and
## C with canyons, which starts the scene again. H turns the atmosphere on and off, V the SDF clouds, B the web clouds
## (one of the two at a time). L opens the about page.
## R goes through kinds of rain and K through storms, both with the web clouds.
## N changes between NoisyWater and the terrain's own simple water.

@export var terrain: NoiseTerrain
@export var camera: Camera3D
## The detailed ground that T turns on.
@export var detail: NoiseTerrainSurface
@export var about: DemoAboutPage
@export var atmosphere: DemoAtmosphere
@export var clouds: DemoSdfClouds
@export var web_clouds: DemoWebClouds
@export var water: NoisyWater


# Kept while the scene starts again.
static var _restarted: bool = false
static var _mesas: float = 0.0
static var _canyons: float = 0.0
static var _view: Transform3D = Transform3D.IDENTITY
static var _shown: Dictionary = {} # The keys that have taken you to see their land once.
static var _detailed: bool = false
static var _simple_water: bool = false

var _letters: int = 0
var _done: int = 0
var _total: int = 0
var _pictures: SurfaceDebug # The debug pictures of the detailed ground, while it is on.
var _pictured: SurfaceStream


## Before the terrain starts, so it is built with these settings straight away.
func _enter_tree() -> void:
	if water != null:
		water.visible = not _simple_water
	if not _restarted or terrain == null or camera == null:
		return
	_restarted = false
	terrain.settings.mesa_strength = _mesas
	terrain.settings.canyon_strength = _canyons
	if _detailed:
		terrain.surface = detail
	camera.global_transform = _view


## Turns mesas (M) or canyons (C) on or off. The first time on, it takes you to where some are.
func _switch_land(key: Key) -> void:
	_mesas = terrain.settings.mesa_strength
	_canyons = terrain.settings.canyon_strength
	_view = Transform3D(camera.global_basis, terrain.to_world(camera.global_position))
	var turned_on: bool = false
	if key == KEY_M:
		turned_on = _mesas == 0.0
		_mesas = 1.0 if turned_on else 0.0
	else:
		turned_on = _canyons == 0.0
		_canyons = 1.0 if turned_on else 0.0
	if turned_on and not _shown.has(key):
		_shown[key] = true
		if key == KEY_M:
			_view = Transform3D(Basis.from_euler(Vector3(deg_to_rad(-20.0), deg_to_rad(215.0), 0.0)), Vector3(9800.0, 900.0, 9600.0))
		else:
			_view = Transform3D(Basis.from_euler(Vector3(deg_to_rad(-22.0), deg_to_rad(166.0), 0.0)), Vector3(-17000.0, 700.0, 1000.0))
	_detailed = terrain.surface != null
	_restarted = true
	get_tree().reload_current_scene()


func _ready() -> void:
	if terrain != null:
		terrain.progress.connect(func(done: int, total: int) -> void:
			_done = done
			_total = total)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


func _unhandled_key_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	press(key.keycode)


## Does what a key does. The buttons for touch screens use this too.
func press(key: Key) -> void:
	if key == KEY_L:
		if about != null:
			about.open()
	elif key == KEY_F3:
		visible = not visible
		if _pictures != null:
			_pictures.visible = visible
	elif key == KEY_T and terrain != null and terrain.start_stage == 3:
		terrain.set_surface(detail if terrain.surface == null else null)
	elif key == KEY_H and atmosphere != null:
		atmosphere.switch()
	elif key == KEY_V and clouds != null and DemoAtmosphere.has_compute_effects():
		if web_clouds != null and web_clouds.is_on():
			web_clouds.switch()
		clouds.switch()
	elif key == KEY_B and web_clouds != null:
		if clouds != null and clouds.is_on():
			clouds.switch()
		web_clouds.switch()
	elif key in [KEY_R, KEY_K] and web_clouds != null:
		if clouds != null and clouds.is_on():
			clouds.switch()
		if key == KEY_R:
			web_clouds.next_rain()
		else:
			web_clouds.next_storm()
	elif key == KEY_N and water != null:
		water.visible = not water.visible # Hidden, it gives the terrain its own water back.
		_simple_water = not water.visible
	elif key in [KEY_M, KEY_C] and terrain != null and terrain.start_stage == 3:
		_switch_land(key)


## Shows the debug pictures of the detailed ground, or takes them away once it is off.
func _show_pictures(stream: SurfaceStream) -> void:
	if stream == _pictured:
		return
	_pictured = stream
	if _pictures != null:
		_pictures.queue_free()
		_pictures = null
	if stream != null:
		_pictures = SurfaceDebug.new()
		get_parent().add_child(_pictures)
		_pictures.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
		_pictures.setup(stream)
		_pictures.position = Vector2(12.0, get_viewport_rect().size.y - 252.0)


func _process(_delta: float) -> void:
	if terrain == null or camera == null:
		return
	var stream: SurfaceStream = terrain.get_surface_stream()
	_show_pictures(stream)
	if not visible:
		return
	var ground: String = "detailed ground: off (T)"
	if stream != null:
		_pictures.show_camera(camera)
		ground = "detailed ground: on (T)   tiles %d of %d, %d needed, %d waiting   %.2f ms baking, %.2f ms choosing" % [
			stream.objPages.get_used_count(), stream.objPages.get_slot_count(), stream.objPages.intWanted, stream.objPages.get_missing_count(),
			stream.fltBakeMs, stream.fltPickMs]
	elif terrain.surface != null:
		ground = "detailed ground: starting"
	var air: String = ""
	if atmosphere != null:
		air = "   atmosphere: %s" % ("on (H)" if atmosphere.is_on() else "off (H)")
	if clouds != null:
		air += "   SDF clouds: %s" % (("on (V)" if clouds.is_on() else "off (V)") if DemoAtmosphere.has_compute_effects() else "need Forward+")
	if web_clouds != null:
		air += "   web clouds: %s" % ("on (B)" if web_clouds.is_on() else "off (B)")
	if water != null:
		air += "   water: %s (N)" % ("NoisyWater" if water.visible else "simple")
	if web_clouds != null:
		air += "\n" + web_clouds.describe_weather()
	var small: int = 0 # The size of the letters on a touch screen, which may have very small pixels. 0 = as usual.
	if DemoTouchControls.touched:
		var screen: Vector2 = get_viewport_rect().size
		small = maxi(12, roundi(minf(screen.x, screen.y) * 0.022))
	if small != _letters:
		_letters = small
		if small > 0:
			add_theme_font_size_override("font_size", small)
		else:
			remove_theme_font_size_override("font_size")
	var w: Vector3 = terrain.to_world(camera.global_position)
	var state: String = "ready"
	if terrain.is_loading():
		state = "building cells %d / %d (%d%%)" % [_done, _total, floori(100.0 * _done / maxi(_total, 1))]
	if _pictures != null:
		_pictures.visible = small == 0 # (The stick is there.)
	if small > 0: # The rest would run under the buttons.
		text = "%d fps   %s\nheight %.0f m\ndrag: look round" % [Engine.get_frames_per_second(), state, w.y]
		return
	text = "%d fps   drawing %.2f ms on the graphics card   %s\nposition %.0f, %.0f   height %.0f m   speed %.0f m/s\ncells on screen %d   waiting %d   kept %d (%.0f MB)   built %d\nbuilding %d of %d at once (target %s)   late frames %d\n%s\nRight mouse or Tab: look   WASD QE: fly   Shift: fast   Wheel: speed   T: detailed ground   M: mesas   C: canyons\nH: atmosphere   V: SDF clouds   B: web clouds   R: rain   K: storms   N: water\nF3: hide or show this   L: about and licenses" % [
		Engine.get_frames_per_second(), RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()), state, w.x, w.z, w.y, camera.speed,
		terrain.get_cell_count(), terrain.get_pending_count(), terrain.get_cached_count(), terrain.get_cache_mb(), terrain.get_build_count(),
		terrain.get_builder_count(), terrain.get_max_builders(),
		"%d fps" % terrain.target_fps if terrain.target_fps > 0 else "off", terrain.get_late_frame_count(), ground + air]
