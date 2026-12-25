extends SceneTree
## Checks the ground surfaces of stage 1 (addons/noise_terrain/surface/): known values go through the bake
## unchanged, tiles agree along their edges, recipes repeat without a line, scans have their bumps the right
## way up, missing scans are replaced, and packed layers load exactly as made. Fails with an exit code.
## Needs a display (it renders). Run: godot --path . -s tools/surface_bake_test.gd
## Run it once more with --rendering-method gl_compatibility.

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


## A dome in the middle of the image, as a scan would come: height, OpenGL normals (green up), colour, roughness.
func _save_scan() -> void:
	var imgHeight: Image = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var imgNormal: Image = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var imgDirectX: Image = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for intY: int in SIZE:
		for intX: int in SIZE:
			var vc2At: Vector2 = Vector2(float(intX) + 0.5, float(intY) + 0.5) / float(SIZE) * 2.0 - Vector2.ONE
			var fltHeight: float = maxf(0.0, 1.0 - vc2At.length_squared())
			imgHeight.set_pixel(intX, intY, Color(fltHeight, fltHeight, fltHeight))
			# The dome falls away from its middle, so its normals lean outwards. Down the image is negative green.
			var vc3Normal: Vector3 = Vector3(vc2At.x, -vc2At.y, 1.0).normalized() if fltHeight > 0.0 else Vector3(0.0, 0.0, 1.0)
			imgNormal.set_pixel(intX, intY, Color(vc3Normal.x * 0.5 + 0.5, vc3Normal.y * 0.5 + 0.5, vc3Normal.z * 0.5 + 0.5))
			imgDirectX.set_pixel(intX, intY, Color(vc3Normal.x * 0.5 + 0.5, -vc3Normal.y * 0.5 + 0.5, vc3Normal.z * 0.5 + 0.5))
	imgHeight.save_png(_strFolder.path_join("height.png"))
	imgNormal.save_png(_strFolder.path_join("normal.png"))
	imgDirectX.save_png(_strFolder.path_join("directx.png"))
	var imgPlain: Image = Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	imgPlain.fill(Color(0.8, 0.4, 0.2))
	imgPlain.save_png(_strFolder.path_join("colour.png"))
	imgPlain.fill(Color(0.6, 0.6, 0.6))
	imgPlain.save_png(_strFolder.path_join("roughness.png"))


func _make_scan_layer(strNormal: String) -> NoiseTerrainSurfaceLayer:
	var resLayer: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resLayer.layer_name = "Test scan"
	resLayer.source = NoiseTerrainSurfaceLayer.Source.SCANNED
	resLayer.size = 2.0 # So that a tile of 1 m has exactly the pixels of a 512 texture.
	resLayer.colour_image = _strFolder.path_join("colour.png")
	resLayer.normal_image = _strFolder.path_join(strNormal)
	resLayer.height_image = _strFolder.path_join("height.png")
	resLayer.roughness_image = _strFolder.path_join("roughness.png")
	return resLayer


func _make_surface(resLayerArray: Array[NoiseTerrainSurfaceLayer]) -> NoiseTerrainSurface:
	var resSurface: NoiseTerrainSurface = NoiseTerrainSurface.new()
	resSurface.texture_size = SIZE
	resSurface.layers = resLayerArray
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
	_save_scan()
	await _test_scan()
	await _test_mixing()
	await _test_recipes()
	await _test_stand_in()
	_clear()
	DirAccess.remove_absolute(_strFolder)
	print("all good" if _intFailures == 0 else "%d checks failed" % _intFailures)
	quit(mini(_intFailures, 1))


func _test_scan() -> void:
	var objLibrary: SurfaceLibrary = _make_library()
	var resSurface: NoiseTerrainSurface = _make_surface([_make_scan_layer("normal.png"), _make_scan_layer("directx.png")])
	resSurface.layers[1].flip_green = true
	await objLibrary.build(resSurface)
	# Read back through tiles, because Compatibility cuts negative numbers off when it reads a texture array.
	var resOther: NoiseTerrainSurfaceLayer = resSurface.layers[1]
	resOther.patch_from = 1.9
	var vc2PageArray: Array[Vector2i] = [Vector2i.ZERO]
	var imgOpenGl: Image = _bake(resSurface, objLibrary, vc2PageArray, 1)[1]
	resOther.patch_from = -1.0
	resSurface.layers[0].patch_from = 1.9
	var imgFlipped: Image = _bake(resSurface, objLibrary, vc2PageArray, 1)[1]
	resSurface.layers[0].patch_from = -1.0
	var intLow: int = floori(float(SurfaceBaker.TILE_PIXELS) * 0.35)
	var intHigh: int = SurfaceBaker.TILE_PIXELS - intLow
	var intMiddle: int = floori(float(SurfaceBaker.TILE_PIXELS) * 0.5)
	# The ground rises towards the middle: up along x left of it, and down right of it. The same along z.
	_expect(imgOpenGl.get_pixel(intLow, intMiddle).r > 0.1 and imgOpenGl.get_pixel(intHigh, intMiddle).r < -0.1, "a scanned dome is a bump along x")
	_expect(imgOpenGl.get_pixel(intMiddle, intLow).g > 0.1 and imgOpenGl.get_pixel(intMiddle, intHigh).g < -0.1, "a scanned dome is a bump along z")
	var fltWorst: float = 0.0
	for intStep: int in range(8, SurfaceBaker.TILE_PIXELS, 16):
		fltWorst = maxf(fltWorst, _apart(imgOpenGl.get_pixel(intStep, intLow), imgFlipped.get_pixel(intStep, intLow)))
	_expect(fltWorst < 0.03, "flip green turns a DirectX map into the same slopes (%.4f apart)" % fltWorst)

	# On its own a layer comes through unchanged.
	resSurface.layers.resize(1)
	resSurface.half_float = true
	var imgTileArray: Array[Image] = _bake(resSurface, objLibrary, vc2PageArray, 0)
	var colFound: Color = imgTileArray[0].get_pixel(100, 100)
	var colWanted: Color = Color(0.8, 0.4, 0.2).srgb_to_linear()
	_expect(_apart(Color(colFound.r * colFound.r, colFound.g * colFound.g, colFound.b * colFound.b, 1.0), colWanted) < 0.006,
			"a layer on its own keeps its colour")
	var colRelief: Color = imgTileArray[1].get_pixel(4 + 90, 4 + 128)
	var colSource: Color = objLibrary.get_relief_array().get_layer_data(0).get_pixel(90, 128)
	_expect(_apart(colRelief, colSource) < 0.02, "a layer on its own keeps its slopes and roughness (%.4f apart)" % _apart(colRelief, colSource))

	resSurface.half_float = false
	var colPacked: Color = _bake(resSurface, objLibrary, vc2PageArray, 0)[1].get_pixel(4 + 90, 4 + 128)
	var fltSlope: float = (colPacked.r * 2.0 - 1.0) / (1.0 - absf(colPacked.r * 2.0 - 1.0))
	_expect(absf(fltSlope - colRelief.r) < 0.03, "8-bit tiles hold the same slope (%.3f, %.3f)" % [fltSlope, colRelief.r])


func _test_mixing() -> void:
	var objLibrary: SurfaceLibrary = _make_library()
	var resRock: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resRock.layer_name = "Rock"
	var resHidden: NoiseTerrainSurfaceLayer = NoiseTerrainSurfaceLayer.new()
	resHidden.layer_name = "Hidden slabs"
	resHidden.recipe = NoiseTerrainSurfaceLayer.Recipe.SLABS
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
	_expect(objLibrary._key(resLayerArray[0], {}, SIZE) != objLibrary._key(resLayerArray[1], {}, SIZE), "another recipe is another file")


func _test_stand_in() -> void:
	var resMissing: NoiseTerrainSurfaceLayer = _make_scan_layer("not_there.png")
	var objLibrary: SurfaceLibrary = _make_library()
	await objLibrary.build(_make_surface([resMissing]))
	_expect(objLibrary.is_stand_in(0) and objLibrary.get_colour_array() != null, "a scan with a missing file gets its noise recipe (one warning above is meant)")
