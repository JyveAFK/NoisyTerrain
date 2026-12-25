extends Node3D
## Test scene for the detailed ground surfaces, stage 1 of planTextures.md: a flat square, 64 m across, with a
## fixed set of baked tiles and a low sun. It is sharpest within 4 m of the middle, where the camera starts.
## Keys are listed on screen. The surfaces themselves are in surface_test_layers.tres.

## These three are also in surface_test.gdshader.
const LEVELS: int = 4
const PAGES: int = 8
const SLOTS: int = 16
## The lowest the camera may go (m).
const LOWEST: float = 0.25

@export var surface: NoiseTerrainSurface
## Noise-made slabs, to compare with the scanned ones in `surface`.
@export var other_slabs: NoiseTerrainSurfaceLayer
@export var tiles_per_frame: int = 4
## The sun's height above the horizon and its direction (degrees).
@export var sun_height: float = 16.0
@export var sun_turn: float = 60.0

var bolReady: bool = false

var _objLibrary: SurfaceLibrary = SurfaceLibrary.new()
var _objBaker: SurfaceBaker
var _matGround: ShaderMaterial = ShaderMaterial.new()
var _strStage: String = ""
var _fltTileMs: float = 0.0
var _bolGrey: bool = false
var _bolLevels: bool = false

@onready var _nodGround: MeshInstance3D = $Ground
@onready var _nodSun: DirectionalLight3D = $Sun
@onready var _nodCamera: Camera3D = $Camera
@onready var _nodInfo: Label = $HUD/Info


func _ready() -> void:
	_nodCamera.near = 0.05 # The fly camera moves it out in Compatibility, for views much wider than this.
	_matGround.shader = load("res://demo/surface_test.gdshader")
	_nodGround.material_override = _matGround
	_nodGround.visible = false
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_objLibrary.progress.connect(func(intDone: int, intTotal: int, strTitle: String) -> void:
		_strStage = "making surfaces: %d of %d (%d%%) %s" % [intDone, intTotal, roundi(100.0 * float(intDone) / maxf(float(intTotal), 1.0)), strTitle])
	place_sun()
	rebuild()


## Makes the surfaces and all the tiles again.
func rebuild() -> void:
	bolReady = false
	await _objLibrary.build(surface)
	_objBaker = SurfaceBaker.new()
	_objBaker.setup(surface, _objLibrary, Vector2i(SLOTS, SLOTS))
	var intTotal: int = LEVELS * PAGES * PAGES
	var intStarted: int = Time.get_ticks_usec()
	for intSlot: int in intTotal:
		var intInLevel: int = intSlot % (PAGES * PAGES)
		var vc2Page: Vector2i = Vector2i(intInLevel % PAGES, floori(float(intInLevel) / float(PAGES))) - Vector2i(4, 4)
		var vc2Slot: Vector2i = Vector2i(intSlot % SLOTS, floori(float(intSlot) / float(SLOTS)))
		_objBaker.bake_tile(vc2Slot, floori(float(intSlot) / float(PAGES * PAGES)), vc2Page)
		if (intSlot + 1) % tiles_per_frame == 0:
			_strStage = "baking tiles: %d of %d (%d%%)" % [intSlot + 1, intTotal, roundi(100.0 * float(intSlot + 1) / float(intTotal))]
			await get_tree().process_frame
		if (intSlot + 1) % (PAGES * PAGES) == 0:
			print("[NoiseTerrain] surfaces: baked %d of %d tiles (%d%%)" % [intSlot + 1, intTotal, roundi(100.0 * float(intSlot + 1) / float(intTotal))])
	print("[NoiseTerrain] surfaces: tiles done in %d ms, atlases take %.0f MB" % [roundi(float(Time.get_ticks_usec() - intStarted) / 1000.0), _objBaker.get_memory_mb()])
	_fltTileMs = _time_tiles()
	print("[NoiseTerrain] surfaces: %.2f ms per tile" % _fltTileMs)
	_matGround.set_shader_parameter("colour_atlas", _objBaker.get_colour_atlas())
	_matGround.set_shader_parameter("relief_atlas", _objBaker.get_relief_atlas())
	_matGround.set_shader_parameter("pack_slopes", not surface.half_float)
	_nodGround.visible = true
	_strStage = ""
	bolReady = true


## Milliseconds to bake a tile, processor and graphics card together. Bakes 64 tiles again, into the slots they
## are in already, then reads a tiny texture back, which has to wait until everything before it is drawn.
func _time_tiles() -> float:
	var texTiny: DrawableTexture2D = DrawableTexture2D.new()
	texTiny.setup(4, 4, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8, Color.BLACK)
	texTiny.get_image()
	var intStarted: int = Time.get_ticks_usec()
	var intTiles: int = PAGES * PAGES
	for intSlot: int in intTiles:
		_objBaker.bake_tile(Vector2i(intSlot % SLOTS, floori(float(intSlot) / float(SLOTS))), 0,
				Vector2i(intSlot % PAGES, floori(float(intSlot) / float(PAGES))) - Vector2i(4, 4))
	texTiny.get_image()
	return float(Time.get_ticks_usec() - intStarted) / 1000.0 / float(intTiles)


func place_sun() -> void:
	_nodSun.rotation_degrees = Vector3(-sun_height, sun_turn, 0.0)


## Every bump under the same grey, to judge the shapes without their colours.
func set_plain_grey(bolOn: bool) -> void:
	_bolGrey = bolOn
	_matGround.set_shader_parameter("plain_grey", bolOn)


func _unhandled_key_input(event: InputEvent) -> void:
	var evtKey: InputEventKey = event as InputEventKey
	if evtKey == null or not evtKey.pressed or evtKey.echo:
		return
	match evtKey.keycode:
		KEY_G:
			set_plain_grey(not _bolGrey)
		KEY_L:
			_bolLevels = not _bolLevels
			_matGround.set_shader_parameter("show_levels", _bolLevels)
		KEY_H:
			_nodInfo.visible = not _nodInfo.visible
		KEY_F:
			if bolReady:
				surface.half_float = not surface.half_float
				rebuild()
		KEY_N:
			if bolReady:
				swap_slabs()


## Puts the other kind of slabs in place of the last layer, and keeps that one for swapping back.
func swap_slabs() -> void:
	var intLast: int = surface.layers.size() - 1
	var resShown: NoiseTerrainSurfaceLayer = surface.layers[intLast]
	surface.layers[intLast] = other_slabs
	other_slabs = resShown
	rebuild()


func _process(fltDelta: float) -> void:
	var vc2Sun: Vector2 = Input.get_vector("ui_left", "ui_right", "ui_down", "ui_up")
	if vc2Sun != Vector2.ZERO:
		sun_turn = wrapf(sun_turn + vc2Sun.x * 60.0 * fltDelta, 0.0, 360.0)
		sun_height = clampf(sun_height + vc2Sun.y * 20.0 * fltDelta, 2.0, 90.0)
		place_sun()
	_nodCamera.position.y = maxf(_nodCamera.position.y, LOWEST)
	if not _nodInfo.visible:
		return
	var strState: String = _strStage
	if bolReady:
		strState = "atlases %.0f MB (%s)   %.2f ms to bake a tile" % [_objBaker.get_memory_mb(), "half float" if surface.half_float else "8 bit", _fltTileMs]
	_nodInfo.text = "%d fps   drawing %.2f ms on the graphics card\n%s\nsun %d° high\nRight mouse or Tab: look   WASD QE: fly   Shift: fast   Wheel: speed\nArrows: sun   G: plain grey   L: tile levels   F: half float or 8 bit   N: scanned or noise-made slabs   H: hide this" % [
		Engine.get_frames_per_second(), RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
		strState, roundi(sun_height)]
