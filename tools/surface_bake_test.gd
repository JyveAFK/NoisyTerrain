extends SceneTree
## Checks the ground surfaces of stage 1 (addons/noise_terrain/surface/): known values go through the bake
## unchanged, tiles agree along their edges, recipes repeat without a line and
## those repeats are hidden, bumps are the
## right way up, and packed layers load exactly as made. Fails with an exit code.
## Needs a display (it renders). Run: godot --path . -s tools/surface_bake_test.gd
## Run it once more with --rendering-method gl_compatibility, and with --rendering-driver opengl3_es as well: the
## nearest thing to a web browser. (That needs libEGL and libGLESv2.)

const SIZE: int = 512

var _intFailures: int = 0
var _strFolder: String = "user://surface_bake_test_%d" % OS.get_process_id()


func _init() -> void:
	_run.call_deferred()


func _expect(bolGood: bool, strWhat: String) -> void:
	print("%s: %s" % ["ok" if bolGood else "WRONG", strWhat])
	if not bolGood:
		_intFailures += 1


func _clear() -> void:
	for strFile: String in DirAccess.get_files_at(_strFolder):
		DirAccess.remove_absolute(_strFolder.path_join(strFile))


func _make_library() -> SurfaceLibrary:
	var objLibrary: SurfaceLibrary = SurfaceLibrary.new()
	objLibrary.objCache.folder = _strFolder
	return objLibrary


func _make_surface(resLayerArray: Array[NoiseTerrainSurfaceLayer]) -> NoiseTerrainSurface:
	var resSurface: NoiseTerrainSurface = NoiseTerrainSurface.new()
	resSurface.texture_size = SIZE
	resSurface.layers = resLayerArray
	resSurface.half_float = true # Slopes as they are; the 8-bit ones have their own check.
	return resSurface


func _bake(resSurface: NoiseTerrainSurface, objLibrary: SurfaceLibrary, vc2PageArray: Array[Vector2i], intLevel: int) -> Array[Image]:
	var objBaker: SurfaceBaker = SurfaceBaker.new()
	objBaker.setup(resSurface, objLibrary, Vector2i(vc2PageArray.size(), 1))
	for intSlot: int in vc2PageArray.size():
		objBaker.bake_tile(Vector2i(intSlot, 0), intLevel, vc2PageArray[intSlot])
	return [objBaker.get_colour_atlas().get_image(), objBaker.get_relief_atlas().get_image()]


static func _apart(colOne: Color, colTwo: Color) -> float:
	return maxf(maxf(absf(colOne.r - colTwo.r), absf(colOne.g - colTwo.g)), maxf(absf(colOne.b - colTwo.b), absf(colOne.a - colTwo.a)))


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_strFolder)
	_clear()
	await _test_alone()
	await _test_mixing()
	await _test_break_up()
	await _test_recipes()
	_clear()
	DirAccess.remove_absolute(_strFolder)
	print("all good" if _intFailures == 0 else "%d checks failed" % _intFailures)
	quit(mini(_intFailures, 1))


func _test_alone() -> void:
	var objLibrary: SurfaceLibrary = _make_library()
	var resRock: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resRock.layer_name = "Rock"
	resRock.break_up = NoiseTerrainSurfaceLayer.BreakUp.NONE
	resRock.size = 2.0 # So that a tile of 1 m has exactly the pixels of a 512 texture.
	var resSurface: NoiseTerrainSurface = _make_surface([resRock])
	await objLibrary.build(resSurface)
	var vc2PageArray: Array[Vector2i] = [Vector2i.ZERO]
	var imgTileArray: Array[Image] = _bake(resSurface, objLibrary, vc2PageArray, 0)
	resSurface.half_float = false
	var imgPacked: Image = _bake(resSurface, objLibrary, vc2PageArray, 0)[1]
	var imgSource: Image = objLibrary.get_colour_array().get_layer_data(0)
	var fltColour: float = 0.0
	var fltSlope: float = 0.0
	var fltPacked: float = 0.0
	var fltScale: float = SurfaceLibrary.get_slope_scale(resRock)
	# A tile's slopes against the same worked out from the stored heights: a bump must not come out as a dent.
	for intY: int in range(3, 250, 7):
		for intX: int in range(3, 250, 7):
			var colWanted: Color = imgSource.get_pixel(intX, intY)
			var colTile: Color = imgTileArray[0].get_pixel(intX + 4, intY + 4)
			fltColour = maxf(fltColour, _apart(Color(colTile.r, colTile.g, colTile.b), Color(colWanted.r, colWanted.g, colWanted.b)))
			var vc2Rise: Vector2 = 0.5 * float(SIZE) * fltScale * Vector2(
				imgSource.get_pixel(intX + 1, intY).a - imgSource.get_pixel(intX - 1, intY).a,
				imgSource.get_pixel(intX, intY + 1).a - imgSource.get_pixel(intX, intY - 1).a)
			var colRelief: Color = imgTileArray[1].get_pixel(intX + 4, intY + 4)
			fltSlope = maxf(fltSlope, maxf(absf(colRelief.r - vc2Rise.x), absf(colRelief.g - vc2Rise.y)))
			var fltStored: float = vc2Rise.x / (1.0 + absf(vc2Rise.x)) * 0.5 + 0.5
			fltPacked = maxf(fltPacked, absf(imgPacked.get_pixel(intX + 4, intY + 4).r - fltStored))
	_expect(fltColour < 0.006, "a layer on its own keeps its colour (%.4f apart)" % fltColour)
	# The heights are stored in 256 steps, so slopes from them can be off by one step.
	var fltStep: float = 1.1 / 255.0 * 0.5 * float(SIZE) * fltScale
	# OpenGL ES can't read half floats back, so only the 8-bit tiles are looked at there.
	_expect(fltSlope < fltStep or RenderingServer.get_video_adapter_api_version().contains("ES"), "its bumps rise the right way, as much as its heights do (%.4f apart)" % fltSlope)
	_expect(fltPacked < 0.005 + 0.5 * fltStep, "8-bit tiles hold the same slopes (%.4f apart)" % fltPacked)


func _test_mixing() -> void:
	var objLibrary: SurfaceLibrary = _make_library()
	var resRock: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resRock.layer_name = "Rock"
	var resHidden: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resHidden.layer_name = "Hidden slabs"
	resHidden.recipe = NoiseTerrainSurfaceLayer.Recipe.SLABS
	resHidden.break_up = NoiseTerrainSurfaceLayer.BreakUp.CUT
	resHidden.patch_from = 1.9
	var resSurface: NoiseTerrainSurface = _make_surface([resRock, resHidden])
	await objLibrary.build(resSurface)
	var vc2PageArray: Array[Vector2i] = [Vector2i(-1, 7), Vector2i(0, 7)]
	var imgWithArray: Array[Image] = _bake(resSurface, objLibrary, vc2PageArray, 1)
	resSurface.layers.resize(1)
	var imgAloneArray: Array[Image] = _bake(resSurface, objLibrary, vc2PageArray, 1)
	_expect(imgWithArray[0].get_data() == imgAloneArray[0].get_data() and imgWithArray[1].get_data() == imgAloneArray[1].get_data(),
			"a layer that is nowhere here adds nothing")

	# Both layers present, so the patch noise counts too: the right border of one tile is the start of the next.
	resHidden.patch_from = 0.5
	resHidden.patch_soft = 0.3
	resRock.patch_to = 0.5
	resRock.patch_soft = 0.3
	resSurface.layers = [resRock, resHidden]
	imgWithArray = _bake(resSurface, objLibrary, vc2PageArray, 1)
	var fltWorst: float = 0.0
	for intY: int in SurfaceBaker.TILE_PIXELS:
		for intX: int in SurfaceBaker.BORDER_PIXELS:
			for imgAtlas: Image in imgWithArray:
				fltWorst = maxf(fltWorst, _apart(imgAtlas.get_pixel(SurfaceBaker.PAGE_PIXELS + SurfaceBaker.BORDER_PIXELS + intX, intY),
						imgAtlas.get_pixel(SurfaceBaker.TILE_PIXELS + SurfaceBaker.BORDER_PIXELS + intX, intY)))
	_expect(fltWorst < 0.05, "neighbouring tiles agree along their edge (%.4f apart)" % fltWorst)


## Bakes two places exactly one texture apart, a long way out. They must match only if repeats are not hidden.
func _test_break_up() -> void:
	var objLibrary: SurfaceLibrary = _make_library()
	var resLayer: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resLayer.layer_name = "Repeats"
	resLayer.recipe = NoiseTerrainSurfaceLayer.Recipe.SLABS
	resLayer.size = 4.0
	var resSurface: NoiseTerrainSurface = _make_surface([resLayer])
	await objLibrary.build(resSurface)
	var vc2PageArray: Array[Vector2i] = [Vector2i(-25000, 30000), Vector2i(-24999, 30000)]
	var fltPlainLight: float = 0.0
	for strBreak: String in NoiseTerrainSurfaceLayer.BreakUp:
		resLayer.break_up = NoiseTerrainSurfaceLayer.BreakUp[strBreak]
		var imgColour: Image = _bake(resSurface, objLibrary, vc2PageArray, 2)[0]
		var fltApart: float = 0.0
		var fltLight: float = 0.0
		var intCount: int = 0
		for intY: int in range(4, 260, 5):
			for intX: int in range(4, 260, 5):
				var colOne: Color = imgColour.get_pixel(intX, intY)
				var colTwo: Color = imgColour.get_pixel(intX + SurfaceBaker.TILE_PIXELS, intY)
				fltApart += absf(colOne.g - colTwo.g)
				fltLight += (colOne.g + colTwo.g) * 0.5
				intCount += 1
		fltApart /= float(intCount)
		fltLight /= float(intCount)
		if resLayer.break_up == NoiseTerrainSurfaceLayer.BreakUp.NONE:
			fltPlainLight = fltLight
			_expect(fltApart < 0.001, "NONE repeats (%.4f apart)" % fltApart)
		else:
			_expect(fltApart > 0.02, "%s hides the repeat (%.4f apart)" % [strBreak, fltApart])
			_expect(absf(fltLight - fltPlainLight) < 0.03, "%s keeps the surface as light (%.3f, %.3f)" % [strBreak, fltLight, fltPlainLight])


## Compares the step in height across the texture's edges with the steps right beside them.
func _test_recipes() -> void:
	var resLayerArray: Array[NoiseTerrainSurfaceLayer] = []
	for strRecipe: String in NoiseTerrainSurfaceLayer.Recipe:
		var resLayer: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
		resLayer.layer_name = strRecipe
		resLayer.recipe = NoiseTerrainSurfaceLayer.Recipe[strRecipe]
		resLayerArray.append(resLayer)
	var resSurface: NoiseTerrainSurface = _make_surface(resLayerArray)
	var objLibrary: SurfaceLibrary = _make_library()
	await objLibrary.build(resSurface)
	for intLayer: int in resLayerArray.size():
		var imgHeight: Image = objLibrary.get_colour_array().get_layer_data(intLayer)
		var fltEdge: float = 0.0
		var fltBeside: float = 0.0
		for intAlong: int in SIZE:
			fltEdge += absf(imgHeight.get_pixel(SIZE - 1, intAlong).a - imgHeight.get_pixel(0, intAlong).a)
			fltEdge += absf(imgHeight.get_pixel(intAlong, SIZE - 1).a - imgHeight.get_pixel(intAlong, 0).a)
			for intAt: int in [0, 1, SIZE - 3, SIZE - 2]:
				fltBeside += absf(imgHeight.get_pixel(intAt, intAlong).a - imgHeight.get_pixel(intAt + 1, intAlong).a) / 4.0
				fltBeside += absf(imgHeight.get_pixel(intAlong, intAt).a - imgHeight.get_pixel(intAlong, intAt + 1).a) / 4.0
		_expect(fltBeside > 0.0 and fltEdge < fltBeside * 1.4, "%s repeats without a line (step %.4f at the edge, %.4f beside it)" % [
			resLayerArray[intLayer].layer_name, fltEdge / float(2 * SIZE), fltBeside / float(2 * SIZE)])

	var objAgain: SurfaceLibrary = _make_library()
	await objAgain.build(resSurface)
	var bolSame: bool = true
	for intLayer: int in resLayerArray.size():
		bolSame = bolSame and objAgain.get_colour_array().get_layer_data(intLayer).get_data() == objLibrary.get_colour_array().get_layer_data(intLayer).get_data()
		bolSame = bolSame and objAgain.get_relief_array().get_layer_data(intLayer).get_data() == objLibrary.get_relief_array().get_layer_data(intLayer).get_data()
	_expect(bolSame, "layers load from disk exactly as made")
	_expect(objLibrary._key(resLayerArray[0], SIZE) != objLibrary._key(resLayerArray[1], SIZE), "another recipe is another file")
