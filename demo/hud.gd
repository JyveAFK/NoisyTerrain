extends Label
## On-screen read-out: frame rate, position, cells on screen and streaming progress. F3 hides it.
## T turns the detailed ground on and off, to compare. M does the same with mesas and
## C with canyons, which starts the scene again.

@export var terrain: NoiseTerrain
@export var camera: Camera3D
## The detailed ground that T turns on.
@export var detail: NoiseTerrainSurface


# Kept while the scene starts again.
static var _restarted: bool = false
static var _mesas: float = 0.0
static var _canyons: float = 0.0
static var _view: Transform3D = Transform3D.IDENTITY
static var _shown: Dictionary = {} # The keys that have taken you to see their land once.
static var _detailed: bool = false

var _done: int = 0
var _total: int = 0
var _pictures: SurfaceDebug # The debug pictures of the detailed ground, while it is on.
var _pictured: SurfaceStream


## Before the terrain starts, so it is built with these settings straight away.
func _enter_tree() -> void:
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
	if key.keycode == KEY_F3:
		visible = not visible
		if _pictures != null:
			_pictures.visible = visible
	elif key.keycode == KEY_T and terrain != null and terrain.start_stage == 3:
		terrain.set_surface(detail if terrain.surface == null else null)
	elif key.keycode in [KEY_M, KEY_C] and terrain != null and terrain.start_stage == 3:
		_switch_land(key.keycode)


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
	var w: Vector3 = terrain.to_world(camera.global_position)
	var state: String = "ready"
	if terrain.is_loading():
		state = "building cells %d / %d (%d%%)" % [_done, _total, floori(100.0 * _done / maxi(_total, 1))]
	text = "%d fps   drawing %.2f ms on the graphics card   %s\nposition %.0f, %.0f   height %.0f m   speed %.0f m/s\ncells on screen %d   waiting %d   kept %d (%.0f MB)   built %d\nbuilding %d of %d at once (target %s)   late frames %d\n%s\nRight mouse or Tab: look   WASD QE: fly   Shift: fast   Wheel: speed   T: detailed ground   M: mesas   C: canyons   F3: hide or show this" % [
		Engine.get_frames_per_second(), RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()), state, w.x, w.z, w.y, camera.speed,
		terrain.get_cell_count(), terrain.get_pending_count(), terrain.get_cached_count(), terrain.get_cache_mb(), terrain.get_build_count(),
		terrain.get_builder_count(), terrain.get_max_builders(),
		"%d fps" % terrain.target_fps if terrain.target_fps > 0 else "off", terrain.get_late_frame_count(), ground]
