class_name SurfaceStream
extends RefCounted
## Keeps the detailed ground tiles up to date round a camera: asks SurfacePages what is wanted, lets SurfaceBaker draw
## a few tiles a frame, and hands the result to any material that includes surface_lookup.gdshaderinc.
## Call `await start()` once, add_material() for each material, then update() every frame.

signal progress(done: int, total: int, title: String)

## The coarsest pages are 256 m. Also in surface_lookup.gdshaderinc.
const LEVELS: int = 9
## Seconds between two looks at what the camera needs, and the metres of flight that bring the next one forward.
const PICK_SECONDS: float = 0.1
const PICK_METRES: float = 32.0

var objLibrary: SurfaceLibrary = SurfaceLibrary.new()
var objBaker: SurfaceBaker
var objPages: SurfacePages = SurfacePages.new()
## Off holds the tiles as they are.
var bolRunning: bool = true
## Processor time of the last pick and of the last frame's baking (ms).
var fltPickMs: float = 0.0
var fltBakeMs: float = 0.0
## Tiles baked in the last frame.
var intBakedNow: int = 0

var _resSurface: NoiseTerrainSurface
var _texLookup: Texture2DArray
var _matArray: Array[ShaderMaterial] = []
var _fltPicked: float = -1000.0
var _vc3Picked: Vector3 = Vector3.INF


func _init() -> void:
	objLibrary.progress.connect(func(intDone: int, intTotal: int, strTitle: String) -> void:
		progress.emit(intDone, intTotal, strTitle))


## Makes the surfaces and empty atlases. Call it again after changing the settings.
func start(resSurface: NoiseTerrainSurface) -> void:
	_resSurface = resSurface
	await objLibrary.build(resSurface)
	objBaker = SurfaceBaker.new()
	objBaker.setup(resSurface, objLibrary, Vector2i(resSurface.atlas_slots, resSurface.atlas_slots))
	objPages.setup(resSurface.atlas_slots, LEVELS)
	var imgLevelArray: Array[Image] = []
	for intLevel: int in LEVELS:
		imgLevelArray.append(_make_level_image(intLevel))
	_texLookup = Texture2DArray.new()
	_texLookup.create_from_images(imgLevelArray)
	objPages.intChangedLevels = 0
	_vc3Picked = Vector3.INF
	_fltPicked = -1000.0
	for matGround: ShaderMaterial in _matArray:
		_give_textures(matGround)


func add_material(matGround: ShaderMaterial) -> void:
	_matArray.append(matGround)
	if _texLookup != null:
		_give_textures(matGround)


func _give_textures(matGround: ShaderMaterial) -> void:
	matGround.set_shader_parameter("surface_colour_atlas", objBaker.get_colour_atlas())
	matGround.set_shader_parameter("surface_relief_atlas", objBaker.get_relief_atlas())
	matGround.set_shader_parameter("surface_lookup", _texLookup)
	matGround.set_shader_parameter("surface_packed", not _resSurface.half_float)


## Bakes what is most needed and still missing. intTiles: at most this many, or -1 for the surface's own setting.
## fltOriginX and fltOriginZ: the world position of the scene's (0, 0), for a floating origin.
func update(nodCamera: Camera3D, fltOriginX: float = 0.0, fltOriginZ: float = 0.0, intTiles: int = -1) -> void:
	intBakedNow = 0
	if not bolRunning or _texLookup == null:
		return
	var vc3Camera: Vector3 = nodCamera.global_position
	var bolMoved: bool = fltOriginX != objPages.fltOriginX or fltOriginZ != objPages.fltOriginZ
	if bolMoved:
		objPages.move_origin(fltOriginX, fltOriginZ)
	var fltNow: float = float(Time.get_ticks_usec()) / 1000000.0
	var bolPick: bool = bolMoved or fltNow - _fltPicked >= PICK_SECONDS or vc3Camera.distance_to(_vc3Picked) > PICK_METRES
	if bolPick:
		_pick(nodCamera, fltNow)
	var intStarted: int = Time.get_ticks_usec()
	for varTaken: Array in objPages.take_pages(_resSurface.tiles_per_frame if intTiles < 0 else intTiles):
		var vc3Page: Vector3i = varTaken[1]
		objBaker.bake_tile(objPages.get_slot_position(varTaken[0]), vc3Page.x, Vector2i(vc3Page.y, vc3Page.z))
		intBakedNow += 1
	fltBakeMs = float(Time.get_ticks_usec() - intStarted) / 1000.0
	for intLevel: int in LEVELS:
		if objPages.intChangedLevels & (1 << intLevel):
			_texLookup.update_layer(_make_level_image(intLevel), intLevel)
	objPages.intChangedLevels = 0
	if bolPick:
		_give_view()


func _pick(nodCamera: Camera3D, fltNow: float) -> void:
	var intStarted: int = Time.get_ticks_usec()
	_fltPicked = fltNow
	_vc3Picked = nodCamera.global_position
	var vc2Pixels: Vector2 = nodCamera.get_viewport().get_visible_rect().size * nodCamera.get_viewport().scaling_3d_scale
	# Two points a pixel apart, 1 m in front: this holds for any field of view.
	var fltTall: float = 2.0 * tan(deg_to_rad(nodCamera.fov) * 0.5)
	var fltPixel: float = fltTall / maxf(vc2Pixels.y if nodCamera.keep_aspect == Camera3D.KEEP_HEIGHT else vc2Pixels.x, 1.0)
	objPages.fltReach = _resSurface.reach + PICK_METRES
	# Near and far come first: only the four sides matter here.
	objPages.pick(_vc3Picked, -nodCamera.global_basis.z.normalized(), nodCamera.get_frustum().slice(2), fltPixel,
			float(_resSurface.slant_samples), fltNow)
	fltPickMs = float(Time.get_ticks_usec() - intStarted) / 1000.0


func _give_view() -> void:
	var vc4WindowArray: PackedVector4Array = PackedVector4Array()
	for intLevel: int in LEVELS:
		vc4WindowArray.append(objPages.get_window(intLevel))
	for matGround: ShaderMaterial in _matArray:
		matGround.set_shader_parameter("surface_windows", vc4WindowArray)
		matGround.set_shader_parameter("surface_centre", Vector2(_vc3Picked.x, _vc3Picked.z))
		matGround.set_shader_parameter("surface_coarser", objPages.fltCoarser)
		matGround.set_shader_parameter("surface_reach", _resSurface.reach)
		matGround.set_shader_parameter("surface_slant", _resSurface.slant_samples)


## Whether everything the last look asked for has been baked.
func is_settled() -> bool:
	return objPages.intWanted > 0 and objPages.get_missing_count() == 0


func _make_level_image(intLevel: int) -> Image:
	return Image.create_from_data(SurfacePages.WINDOW, SurfacePages.WINDOW, false, Image.FORMAT_RGBA8, objPages.get_level_bytes(intLevel))
