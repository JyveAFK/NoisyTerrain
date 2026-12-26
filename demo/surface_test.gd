extends Node3D
## Test scene for the detailed ground surfaces, stage 2 of planTextures.md: an endless flat ground with a low sun, whose
## tiles follow the camera. Keys are listed on screen. The surfaces themselves are in surface_test_layers.tres.

## The lowest the camera may go (m).
const LOWEST: float = 0.25
## Once the camera is this far out, everything is moved back by as much, as NoiseTerrain does (m).
const ORIGIN_STEP: float = 4096.0
## The ground moves along in steps of this (m).
const GROUND_STEP: float = 64.0

@export var surface: NoiseTerrainSurface
## The sun's height above the horizon and its direction (degrees).
@export var sun_height: float = 16.0
@export var sun_turn: float = 60.0

var bolReady: bool = false
var objStream: SurfaceStream = SurfaceStream.new()
## The world position of the scene's (0, 0).
var fltOriginX: float = 0.0
var fltOriginZ: float = 0.0

var _matGround: ShaderMaterial = ShaderMaterial.new()
var _strStage: String = ""
var _fltTileMs: float = 0.0
var _bolGrey: bool = false
var _bolLevels: bool = false
var _bolDetail: bool = true
var _bolMeasuring: bool = false
var _strMeasured: String = ""

@onready var _nodGround: MeshInstance3D = $Ground
@onready var _nodSun: DirectionalLight3D = $Sun
@onready var _nodCamera: Camera3D = $Camera
@onready var _nodInfo: Label = $HUD/Info
@onready var _nodPictures: SurfaceDebug = $HUD/Pictures


func _ready() -> void:
	_nodCamera.near = 0.05 # The fly camera moves it out in Compatibility, for views much wider than this.
	_matGround.shader = load("res://demo/surface_test.gdshader")
	_nodGround.material_override = _matGround
	_nodGround.visible = false
	_nodPictures.visible = false
	objStream.add_material(_matGround)
	_nodPictures.setup(objStream)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	objStream.progress.connect(func(intDone: int, intTotal: int, strTitle: String) -> void:
		_strStage = "making surfaces: %d of %d (%d%%) %s" % [intDone, intTotal, roundi(100.0 * float(intDone) / maxf(float(intTotal), 1.0)), strTitle])
	place_sun()
	rebuild()


## Makes the surfaces and all the tiles again.
func rebuild() -> void:
	bolReady = false
	await objStream.start(surface)
	var intStarted: int = Time.get_ticks_usec()
	var intShown: int = 0
	# With a small atlas not everything may fit, so it also ends when nothing more gets baked.
	var intIdle: int = 0
	while not objStream.is_settled() and intIdle < 30:
		objStream.update(_nodCamera, fltOriginX, fltOriginZ)
		intIdle = 0 if objStream.intBakedNow > 0 else intIdle + 1
		var intHeld: int = objStream.objPages.get_used_count()
		var intTotal: int = intHeld + objStream.objPages.get_missing_count()
		_strStage = "baking tiles: %d of %d (%d%%)" % [intHeld, intTotal, roundi(100.0 * float(intHeld) / maxf(float(intTotal), 1.0))]
		if intHeld >= intShown + 50:
			intShown = intHeld
			print("[NoiseTerrain] surfaces: ", _strStage)
		await get_tree().process_frame
	print("[NoiseTerrain] surfaces: tiles done in %d ms, atlases take %.0f MB" % [roundi(float(Time.get_ticks_usec() - intStarted) / 1000.0), objStream.objBaker.get_memory_mb()])
	_fltTileMs = _time_tiles()
	print("[NoiseTerrain] surfaces: %.2f ms per tile" % _fltTileMs)
	_nodGround.visible = true
	_nodPictures.visible = _nodInfo.visible
	_strStage = ""
	bolReady = true


## Milliseconds to bake a tile, processor and graphics card together. Bakes 64 tiles again, into the slots they
## are in already, then reads a tiny texture back, which has to wait until everything before it is drawn.
func _time_tiles() -> float:
	var texTiny: DrawableTexture2D = DrawableTexture2D.new()
	texTiny.setup(4, 4, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8, Color.BLACK)
	texTiny.get_image()
	var intStarted: int = Time.get_ticks_usec()
	var dicTiles: Dictionary[Vector3i, int] = objStream.objPages.get_tiles()
	var vc3PageArray: Array[Vector3i] = dicTiles.keys().slice(0, 64)
	for vc3Page: Vector3i in vc3PageArray:
		objStream.objBaker.bake_tile(objStream.objPages.get_slot_position(dicTiles[vc3Page]), vc3Page.x, Vector2i(vc3Page.y, vc3Page.z))
	texTiny.get_image()
	return float(Time.get_ticks_usec() - intStarted) / 1000.0 / maxf(float(vc3PageArray.size()), 1.0)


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
		KEY_T:
			_bolDetail = not _bolDetail
			_matGround.set_shader_parameter("detail_on", _bolDetail)
		KEY_B:
			_measure()
		KEY_G:
			set_plain_grey(not _bolGrey)
		KEY_L:
			_bolLevels = not _bolLevels
			_matGround.set_shader_parameter("show_levels", _bolLevels)
		KEY_F3:
			_nodInfo.visible = not _nodInfo.visible
			_nodPictures.visible = _nodInfo.visible and bolReady
		KEY_K: # Shown with the next look at the camera, a tenth of a second later.
			surface.slant_samples = 1 if surface.slant_samples >= 4 else surface.slant_samples * 2
		KEY_F:
			if bolReady:
				surface.half_float = not surface.half_float
				rebuild()


func _process(fltDelta: float) -> void:
	var vc2Sun: Vector2 = Input.get_vector("ui_left", "ui_right", "ui_down", "ui_up")
	if vc2Sun != Vector2.ZERO:
		sun_turn = wrapf(sun_turn + vc2Sun.x * 60.0 * fltDelta, 0.0, 360.0)
		sun_height = clampf(sun_height + vc2Sun.y * 20.0 * fltDelta, 2.0, 90.0)
		place_sun()
	_nodCamera.position.y = maxf(_nodCamera.position.y, LOWEST)
	if bolReady:
		follow_camera()
	if not _nodInfo.visible:
		return
	_nodPictures.show_camera(_nodCamera)
	var strState: String = _strStage
	if bolReady:
		var objPages: SurfacePages = objStream.objPages
		strState = "tiles: %d of %d held   %d needed, %d of them waiting%s   %d baked so far\natlases %.0f MB (%s)   %.2f ms to bake a tile   %.2f ms to choose tiles   up to %d samples per pixel" % [
			objPages.get_used_count(), objPages.get_slot_count(), objPages.intWanted, objPages.get_missing_count(),
			"   %.1f levels coarser to fit" % objPages.fltCoarser if objPages.fltCoarser > 0.0 else "", objPages.intBaked,
			objStream.objBaker.get_memory_mb(), "half float" if surface.half_float else "8 bit", _fltTileMs, objStream.fltPickMs, surface.slant_samples]
	_nodInfo.text = "%d fps   drawing %.2f ms on the graphics card   %.0f, %.0f   %.1f m up   %.0f m/s\n%s\nsun %d° high%s\nRight mouse or Tab: look   WASD QE: fly   Shift: fast   Wheel: speed   Arrows: sun\nT: detail %s   G: plain grey   L: tile levels   K: most samples per pixel   B: measure at full speed   F: half float or 8 bit   F3: hide or show all this" % [
		Engine.get_frames_per_second(), RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
		_nodCamera.position.x + fltOriginX, _nodCamera.position.z + fltOriginZ, _nodCamera.position.y, _nodCamera.get("speed"),
		strState, roundi(sun_height), _strMeasured, "on" if _bolDetail else "off"]


## Drawing times of this view without the detail and with 1, 2 and 4 samples, as fast as the graphics card can. Held at 60 frames
## a second it slows itself down, and its times can't be compared.
func _measure() -> void:
	if _bolMeasuring or not bolReady:
		return
	_bolMeasuring = true
	var bolWasDetail: bool = _bolDetail
	var intWasSamples: int = surface.slant_samples
	var intWasSync: DisplayServer.VSyncMode = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var vc2Size: Vector2i = get_window().size
	var strLine: String = "\nat full speed, %d x %d:" % [vc2Size.x, vc2Size.y]
	for intSamples: int in [0, 1, 2, 4]:
		_bolDetail = intSamples > 0
		_matGround.set_shader_parameter("detail_on", _bolDetail)
		surface.slant_samples = maxi(intSamples, 1)
		_strMeasured = "\nmeasuring, please hold still: %s" % ("no detail" if intSamples == 0 else "%d samples" % intSamples)
		var fltSum: float = 0.0
		var intFrames: int = 0
		var intStarted: int = Time.get_ticks_msec()
		while Time.get_ticks_msec() - intStarted < 2000 or intFrames < 3:
			await get_tree().process_frame
			if Time.get_ticks_msec() - intStarted > 1000: # The card needs a moment to speed up.
				fltSum += RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
				intFrames += 1
		strLine += "   %s %.2f ms" % ["no detail" if intSamples == 0 else "up to %d samples" % intSamples, fltSum / float(intFrames)]
	DisplayServer.window_set_vsync_mode(intWasSync)
	surface.slant_samples = intWasSamples
	_bolDetail = bolWasDetail
	_matGround.set_shader_parameter("detail_on", _bolDetail)
	_strMeasured = strLine
	_bolMeasuring = false
	print("[NoiseTerrain] surfaces:", strLine.replace("\n", " "))


## Moves the origin, the ground and the tiles along with the camera.
func follow_camera() -> void:
	var vc2Shift: Vector2 = (Vector2(_nodCamera.position.x, _nodCamera.position.z) / ORIGIN_STEP).round() * ORIGIN_STEP
	if maxf(absf(_nodCamera.position.x), absf(_nodCamera.position.z)) > ORIGIN_STEP:
		_nodCamera.position -= Vector3(vc2Shift.x, 0.0, vc2Shift.y)
		fltOriginX += vc2Shift.x
		fltOriginZ += vc2Shift.y
	_nodGround.position = Vector3(snappedf(_nodCamera.position.x, GROUND_STEP), 0.0, snappedf(_nodCamera.position.z, GROUND_STEP))
	objStream.update(_nodCamera, fltOriginX, fltOriginZ)
