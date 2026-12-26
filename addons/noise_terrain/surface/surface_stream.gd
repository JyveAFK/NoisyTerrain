class_name SurfaceStream
extends RefCounted
## Keeps the detailed ground tiles up to date round a camera: asks SurfacePages what is wanted, lets SurfaceBaker draw
## a few tiles a frame, and hands the result to any material that includes surface_lookup.gdshaderinc.
## Call `await start()` once, add_material() for each material, then update() every frame, and stop() at the end.
## With terrain settings, worker threads first find out what the ground is like under each tile (SurfaceFields).

signal progress(done: int, total: int, title: String)

## The coarsest pages are 256 m. Also in surface_lookup.gdshaderinc.
const LEVELS: int = 9
## Seconds between two looks at what the camera needs, and the metres of flight that bring the next one forward.
const PICK_SECONDS: float = 0.1
const PICK_METRES: float = 32.0
## Milliseconds of a frame spent on that look, which goes on in the next frames. In fast flight it is done in one go.
const PICK_MS: float = 0.5
## Most tasks on worker threads at once, and the pages each one takes on.
const MOST_TASKS: int = 2
const PAGES_PER_TASK: int = 6
## Without threads: milliseconds of a frame spent on finding out what the ground is like.
const FIELDS_MS: float = 2.0

var objLibrary: SurfaceLibrary = SurfaceLibrary.new()
var objBaker: SurfaceBaker
var objPages: SurfacePages = SurfacePages.new()
## Off holds the tiles as they are.
var bolRunning: bool = true
## Processor time, in one frame, of the last pick (its longest share) and of the last baking (ms).
var fltPickMs: float = 0.0
var fltBakeMs: float = 0.0
## Off = no worker threads. Set it before start().
var bolThreads: bool = true
## Tiles baked in the last frame.
var intBakedNow: int = 0

var _resSurface: NoiseTerrainSurface
var _objFields: SurfaceFields
var _bolLand: bool = false
var _dicReady: Dictionary[Vector3i, Image] = {} # Pages whose fields are there, waiting to be baked.
var _dicAsked: Dictionary[Vector3i, bool] = {} # Pages handed to the workers.
var _intTaskArray: Array[int] = []
var _varResultArray: Array[Array] = [] # [page, image, shape], from the workers (_objMutex).
var _objMutex: Mutex = Mutex.new()
var _bolClosing: bool = false
var _texLookup: Texture2DArray
var _matArray: Array[ShaderMaterial] = []
var _fltLongestMs: float = 0.0
var _fltPicked: float = -1000.0
var _vc3Picked: Vector3 = Vector3.INF
var _varPickedArray: Array = [] # All that the last pick depended on, see _get_view().


func _init() -> void:
	objLibrary.progress.connect(func(intDone: int, intTotal: int, strTitle: String) -> void:
		progress.emit(intDone, intTotal, strTitle))


## Makes the surfaces and empty atlases. Call it again after changing the settings.
## resSettings: the terrain's, already prepared. Null = flat ground at height 0.
func start(resSurface: NoiseTerrainSurface, resSettings: NoiseTerrainSettings = null) -> void:
	stop()
	_bolClosing = false
	_resSurface = resSurface
	await objLibrary.build(resSurface)
	_bolLand = resSettings != null
	objPages.bolLand = _bolLand
	objPages.fltLowest = resSettings.sea_level - 6.0 if _bolLand else -1.0e9 # Under water there is nothing to see.
	_objFields = SurfaceFields.new()
	_objFields.setup(resSurface, resSettings)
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
	_varPickedArray = []
	_fltPicked = -1000.0
	for matGround: ShaderMaterial in _matArray:
		_give_textures(matGround)


## Ends the work on other threads.
func stop() -> void:
	_bolClosing = true
	for intTask: int in _intTaskArray:
		WorkerThreadPool.wait_for_task_completion(intTask)
	_intTaskArray.clear()
	_varResultArray.clear()
	_dicReady.clear()
	_dicAsked.clear()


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
## fltOriginX and fltOriginZ: the world position of the scene's (0, 0), for a floating origin. intTasks: most worker threads.
func update(nodCamera: Camera3D, fltOriginX: float = 0.0, fltOriginZ: float = 0.0, intTiles: int = -1, intTasks: int = MOST_TASKS) -> void:
	intBakedNow = 0
	if not bolRunning or _texLookup == null:
		return
	var vc3Camera: Vector3 = nodCamera.global_position
	var bolMoved: bool = fltOriginX != objPages.fltOriginX or fltOriginZ != objPages.fltOriginZ
	if bolMoved:
		objPages.move_origin(fltOriginX, fltOriginZ)
	var fltNow: float = float(Time.get_ticks_usec()) / 1000000.0
	var bolFar: bool = bolMoved or vc3Camera.distance_to(_vc3Picked) > PICK_METRES
	var bolBegin: bool = bolFar or (fltNow - _fltPicked >= PICK_SECONDS and not objPages.is_picking() and not _is_same_view(nodCamera))
	var bolThrough: bool = false
	if bolBegin or objPages.is_picking():
		var intPickStarted: int = Time.get_ticks_usec()
		if bolBegin:
			_begin_pick(nodCamera, fltNow)
			_fltLongestMs = 0.0
		if bolFar or not bolBegin: # Beginning is enough for one frame.
			bolThrough = objPages.continue_pick(-1.0 if bolFar else PICK_MS)
		_fltLongestMs = maxf(_fltLongestMs, float(Time.get_ticks_usec() - intPickStarted) / 1000.0)
		if bolThrough:
			fltPickMs = _fltLongestMs
	if _bolLand:
		_fetch_fields(intTasks)
	var intStarted: int = Time.get_ticks_usec()
	for varTaken: Array in objPages.take_pages(_resSurface.tiles_per_frame if intTiles < 0 else intTiles, _bolLand, _dicReady):
		var vc3Page: Vector3i = varTaken[1]
		objBaker.bake_tile(objPages.get_slot_position(varTaken[0]), vc3Page.x, Vector2i(vc3Page.y, vc3Page.z), _dicReady.get(vc3Page, null))
		_dicReady.erase(vc3Page)
		intBakedNow += 1
	fltBakeMs = float(Time.get_ticks_usec() - intStarted) / 1000.0
	for intLevel: int in LEVELS:
		if objPages.intChangedLevels & (1 << intLevel):
			_texLookup.update_layer(_make_level_image(intLevel), intLevel)
	objPages.intChangedLevels = 0
	if bolBegin or bolThrough:
		_give_view()


func _get_view(nodCamera: Camera3D) -> Array:
	return [nodCamera.global_transform, nodCamera.fov, nodCamera.get_viewport().get_visible_rect().size, nodCamera.get_viewport().scaling_3d_scale,
		_resSurface.slant_samples, _resSurface.reach, _resSurface.debug_view, objPages.fltCoarser]


## Whether another pick would give the same as the last one.
func _is_same_view(nodCamera: Camera3D) -> bool:
	return is_settled() and _get_view(nodCamera) == _varPickedArray


func _begin_pick(nodCamera: Camera3D, fltNow: float) -> void:
	_varPickedArray = _get_view(nodCamera)
	_fltPicked = fltNow
	_vc3Picked = nodCamera.global_position
	var vc2Pixels: Vector2 = nodCamera.get_viewport().get_visible_rect().size * nodCamera.get_viewport().scaling_3d_scale
	# Two points a pixel apart, 1 m in front: this holds for any field of view.
	var fltTall: float = 2.0 * tan(deg_to_rad(nodCamera.fov) * 0.5)
	var fltPixel: float = fltTall / maxf(vc2Pixels.y if nodCamera.keep_aspect == Camera3D.KEEP_HEIGHT else vc2Pixels.x, 1.0)
	objPages.fltReach = _resSurface.reach + PICK_METRES
	# Near and far come first: only the four sides matter here.
	objPages.begin_pick(_vc3Picked, -nodCamera.global_basis.z.normalized(), nodCamera.get_frustum().slice(2), fltPixel,
			float(_resSurface.slant_samples), fltNow)


## Takes in what the workers found out about the ground, and asks them for the most urgent pages they don't have yet.
func _fetch_fields(intTasks: int) -> void:
	for intTask: int in range(_intTaskArray.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_intTaskArray[intTask]):
			WorkerThreadPool.wait_for_task_completion(_intTaskArray[intTask])
			_intTaskArray.remove_at(intTask)
	_objMutex.lock()
	var varResultArray: Array[Array] = _varResultArray
	_varResultArray = []
	_objMutex.unlock()
	for varResult: Array in varResultArray:
		_take_in(varResult)
	if _dicReady.size() > 64: # Pages the camera has left behind again.
		var dicWanted: Dictionary[Vector3i, Image] = {}
		for intMissing: int in objPages.get_missing_count():
			var vc3Page: Vector3i = objPages.get_missing_page(intMissing)
			if _dicReady.has(vc3Page):
				dicWanted[vc3Page] = _dicReady[vc3Page]
		_dicReady = dicWanted
	if not bolThreads:
		var intStarted: int = Time.get_ticks_usec()
		for intMissing: int in objPages.get_missing_count():
			var vc3Page: Vector3i = objPages.get_missing_page(intMissing)
			if not _dicReady.has(vc3Page):
				_take_in(_look_at(_objFields, vc3Page))
				if float(Time.get_ticks_usec() - intStarted) > FIELDS_MS * 1000.0:
					break
		return
	var intNext: int = 0
	while _intTaskArray.size() < intTasks:
		var vc3PageArray: Array[Vector3i] = []
		while vc3PageArray.size() < PAGES_PER_TASK and intNext < objPages.get_missing_count():
			var vc3Page: Vector3i = objPages.get_missing_page(intNext)
			if not _dicReady.has(vc3Page) and not _dicAsked.has(vc3Page):
				vc3PageArray.append(vc3Page)
				_dicAsked[vc3Page] = true
			intNext += 1
		if vc3PageArray.is_empty():
			break
		_intTaskArray.append(WorkerThreadPool.add_task(_find_fields.bind(_objFields, vc3PageArray), true, "NoiseTerrain ground tiles"))


func _take_in(varResult: Array) -> void:
	var vc3Page: Vector3i = varResult[0]
	_dicAsked.erase(vc3Page)
	_dicReady[vc3Page] = varResult[1]
	if varResult[2] != null:
		objPages.dicShapes[vc3Page] = varResult[2]


static func _look_at(objFields: SurfaceFields, vc3Page: Vector3i) -> Array:
	var varMade: Array = objFields.make(vc3Page, vc3Page.x == LEVELS - 1)
	return [vc3Page, varMade[0], varMade[1] if varMade.size() > 1 else null]


## On a worker thread.
func _find_fields(objShared: SurfaceFields, vc3PageArray: Array[Vector3i]) -> void:
	var objFields: SurfaceFields = objShared.thread_copy()
	for vc3Page: Vector3i in vc3PageArray:
		if _bolClosing:
			return
		var varResult: Array = _look_at(objFields, vc3Page)
		_objMutex.lock()
		_varResultArray.append(varResult)
		_objMutex.unlock()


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
		matGround.set_shader_parameter("surface_debug", _resSurface.debug_view)


## Whether everything the last look asked for has been baked.
func is_settled() -> bool:
	return objPages.intWanted > 0 and objPages.get_missing_count() == 0


## Whether there is ground detail everywhere the camera sees, if only a coarse one in places.
func is_covered() -> bool:
	return objPages.intWanted > 0 and (objPages.get_missing_count() == 0 or objPages.get_missing_page(0).x < LEVELS - 3)


func _make_level_image(intLevel: int) -> Image:
	return Image.create_from_data(SurfacePages.WINDOW, SurfacePages.WINDOW, false, Image.FORMAT_RGBA8, objPages.get_level_bytes(intLevel))
