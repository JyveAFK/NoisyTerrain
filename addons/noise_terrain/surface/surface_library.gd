class_name SurfaceLibrary
extends RefCounted
## Turns the layers of a NoiseTerrainSurface, noise-made or scanned, into the same two texture arrays:
## - get_colour_array(): square root of the colour (rgb), height (a).
## - get_relief_array(): slope x, slope z, roughness, cavity.
## After this, nothing needs to know where a layer came from. Packed layers are kept on disk, filed under a
## hash of everything that shapes them.

## Sent before each layer is made, and once at the end with done equal to total.
signal progress(done: int, total: int, title: String)

## Raise this after changing surface_noise.gdshader or surface_pack.gdshader: older files are then ignored.
const VERSION: int = 1

var use_cache: bool = true
## The files here are safe to delete at any time.
var objCache: TreeBakeCache = TreeBakeCache.new()

var _texColours: Texture2DArray
var _texReliefs: Texture2DArray
var _bolStandInArray: Array[bool] = []
var _matNoise: ShaderMaterial = ShaderMaterial.new()
var _matPack: ShaderMaterial = ShaderMaterial.new()
var _texWhite: ImageTexture


func _init() -> void:
	objCache.folder = "user://noise_terrain_cache/surfaces"
	objCache.max_mb = 300.0
	_matNoise.shader = load("res://addons/noise_terrain/surface/surface_noise.gdshader")
	_matPack.shader = load("res://addons/noise_terrain/surface/surface_pack.gdshader")
	_texWhite = _plain_texture(Color.WHITE)


func get_colour_array() -> Texture2DArray:
	return _texColours


func get_relief_array() -> Texture2DArray:
	return _texReliefs


## Whether this layer is a scanned one drawn with its noise recipe, because its files are missing.
func is_stand_in(intLayer: int) -> bool:
	return _bolStandInArray[intLayer]


## What the stored slopes of a layer are multiplied by to get real ones.
func get_slope_scale(resLayer: NoiseTerrainSurfaceLayer, intLayer: int) -> float:
	if resLayer.source == NoiseTerrainSurfaceLayer.Source.SCANNED and not is_stand_in(intLayer):
		return resLayer.normal_strength
	return resLayer.bump_height / maxf(resLayer.size, 0.01)


## Makes or loads every layer. Takes several frames, so wait for it: `await library.build(surface)`.
func build(resSurface: NoiseTerrainSurface) -> void:
	var intTotal: int = mini(resSurface.layers.size(), NoiseTerrainSurface.MAX_LAYERS)
	if resSurface.layers.size() > intTotal:
		push_warning("NoiseTerrain: only the first %d surface layers are used." % intTotal)
	var imgColourArray: Array[Image] = []
	var imgReliefArray: Array[Image] = []
	_bolStandInArray.clear()
	for intLayer: int in intTotal:
		var resLayer: NoiseTerrainSurfaceLayer = resSurface.layers[intLayer]
		progress.emit(intLayer, intTotal, resLayer.layer_name)
		await (Engine.get_main_loop() as SceneTree).process_frame
		var intStarted: int = Time.get_ticks_msec()
		var dicMaps: Dictionary = _load_maps(resLayer)
		var bolStandIn: bool = resLayer.source == NoiseTerrainSurfaceLayer.Source.SCANNED and dicMaps.is_empty()
		_bolStandInArray.append(bolStandIn)
		var strKey: String = _key(resLayer, dicMaps, resSurface.texture_size) if use_cache else ""
		var dicPacked: Dictionary = objCache._read(strKey)
		var bolLoaded: bool = not dicPacked.is_empty()
		if bolLoaded:
			imgColourArray.append(TreeBakeCache._unpack_image(dicPacked.colour))
			imgReliefArray.append(TreeBakeCache._unpack_image(dicPacked.relief))
		else:
			var imgMadeArray: Array[Image] = _make(resLayer, dicMaps, resSurface.texture_size)
			imgColourArray.append(imgMadeArray[0])
			imgReliefArray.append(imgMadeArray[1])
			objCache._write(strKey, {"colour": TreeBakeCache._pack_image(imgMadeArray[0]), "relief": TreeBakeCache._pack_image(imgMadeArray[1])})
		var strFrom: String = "noise-made" if dicMaps.is_empty() else "scanned"
		if bolStandIn:
			strFrom = "noise-made stand-in for a scan"
		print("[NoiseTerrain] surfaces: layer %d of %d (%d%%) %s, %s, %s in %d ms" % [intLayer + 1, intTotal,
			roundi(100.0 * float(intLayer + 1) / float(intTotal)), resLayer.layer_name, strFrom,
			"loaded" if bolLoaded else "made", Time.get_ticks_msec() - intStarted])
	if intTotal > 0:
		_texColours = Texture2DArray.new()
		_texColours.create_from_images(imgColourArray)
		_texReliefs = Texture2DArray.new()
		_texReliefs.create_from_images(imgReliefArray)
	progress.emit(intTotal, intTotal, "")


## The images of a scanned layer. Empty = noise-made, or it has no usable colour or normal image.
func _load_maps(resLayer: NoiseTerrainSurfaceLayer) -> Dictionary:
	if resLayer.source != NoiseTerrainSurfaceLayer.Source.SCANNED:
		return {}
	var imgColour: Image = _load_image(resLayer.colour_image)
	var imgNormal: Image = _load_image(resLayer.normal_image)
	if imgColour == null or imgNormal == null:
		print("[NoiseTerrain] surfaces: %s has no colour or normal image, so its noise recipe stands in" % resLayer.layer_name)
		return {}
	var imgHeight: Image = _load_image(resLayer.height_image)
	var imgRoughness: Image = _load_image(resLayer.roughness_image)
	if imgHeight == null:
		push_warning("NoiseTerrain: surface %s has no height image, so other layers can't fill its gaps." % resLayer.layer_name)
		imgHeight = _plain_image(Color(0.5, 0.5, 0.5))
	if imgRoughness == null:
		push_warning("NoiseTerrain: surface %s has no roughness image, so it is 0.9 all over." % resLayer.layer_name)
		imgRoughness = _plain_image(Color(0.9, 0.9, 0.9))
	return {"colour_map": imgColour, "normal_map": imgNormal, "height_map": imgHeight, "roughness_map": imgRoughness}


static func _load_image(strPath: String) -> Image:
	if strPath.is_empty():
		return null
	var imgFound: Image = null
	if ResourceLoader.exists(strPath, "Texture2D"):
		var texFound: Texture2D = load(strPath) as Texture2D
		imgFound = texFound.get_image() if texFound != null else null
	elif FileAccess.file_exists(strPath):
		imgFound = Image.load_from_file(strPath)
	if imgFound == null or imgFound.is_empty():
		push_warning("NoiseTerrain: can't read the surface image %s." % strPath)
		return null
	if imgFound.is_compressed():
		imgFound.decompress()
	if not imgFound.has_mipmaps():
		imgFound.generate_mipmaps()
	return imgFound


static func _plain_image(colFill: Color) -> Image:
	var imgPlain: Image = Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	imgPlain.fill(colFill)
	return imgPlain


static func _plain_texture(colFill: Color) -> ImageTexture:
	return ImageTexture.create_from_image(_plain_image(colFill))


func _key(resLayer: NoiseTerrainSurfaceLayer, dicMaps: Dictionary, intSize: int) -> String:
	var hshAll: HashingContext = HashingContext.new()
	hshAll.start(HashingContext.HASH_SHA256)
	hshAll.update(var_to_bytes([VERSION, intSize, Engine.get_version_info().string, NoiseTerrain.is_compatibility_renderer()]))
	if dicMaps.is_empty():
		var objGradient: Gradient = resLayer.get_gradient()
		hshAll.update(var_to_bytes([resLayer.recipe, resLayer.noise_seed, objGradient.offsets, objGradient.colors,
			objGradient.interpolation_mode, objGradient.interpolation_color_space]))
	else:
		hshAll.update(var_to_bytes(resLayer.flip_green))
		for strMap: String in dicMaps:
			var imgMap: Image = dicMaps[strMap]
			hshAll.update(var_to_bytes([strMap, imgMap.get_size(), imgMap.get_format()]))
			hshAll.update(imgMap.get_data())
	return hshAll.finish().hex_encode()


## Draws one layer and reads it back: [colour, relief], both with mipmaps.
func _make(resLayer: NoiseTerrainSurfaceLayer, dicMaps: Dictionary, intSize: int) -> Array[Image]:
	var rctAll: Rect2i = Rect2i(0, 0, intSize, intSize)
	var texSourceArray: Array[Texture2D] = [_texWhite]
	_matPack.set_shader_parameter("size", intSize)
	_matPack.set_shader_parameter("scanned", not dicMaps.is_empty())
	var texShape: DrawableTexture2D = DrawableTexture2D.new() # Held here until the drawing is done.
	if dicMaps.is_empty():
		texShape.setup(intSize, intSize, DrawableTexture2D.DRAWABLE_FORMAT_RGBAF, Color(0.0, 0.0, 0.0, 0.0))
		_matNoise.set_shader_parameter("recipe", resLayer.recipe)
		_matNoise.set_shader_parameter("noise_seed", resLayer.noise_seed)
		# The second target is only here for Compatibility. There, a plain blit_rect() is cut off at the size of whatever
		# extra target was drawn last, such as an atlas from an earlier build.
		var texUnused: DrawableTexture2D = DrawableTexture2D.new()
		texUnused.setup(intSize, intSize, DrawableTexture2D.DRAWABLE_FORMAT_RGBAF, Color(0.0, 0.0, 0.0, 0.0))
		var texUnusedArray: Array[DrawableTexture2D] = [texUnused]
		texShape.blit_rect_multi(rctAll, texSourceArray, texUnusedArray, Color.WHITE, 0, _matNoise)
		var imgGradient: Image = Image.create_empty(256, 1, false, Image.FORMAT_RGBA8)
		var objGradient: Gradient = resLayer.get_gradient()
		for intX: int in 256:
			imgGradient.set_pixel(intX, 0, objGradient.sample(float(intX) / 255.0))
		_matPack.set_shader_parameter("shape", texShape)
		_matPack.set_shader_parameter("gradient", ImageTexture.create_from_image(imgGradient))
	else:
		var vc4Mips: Vector4 = Vector4.ZERO
		var intMap: int = 0
		for strMap: String in ["colour_map", "normal_map", "height_map", "roughness_map"]:
			var imgMap: Image = dicMaps[strMap]
			_matPack.set_shader_parameter(strMap, ImageTexture.create_from_image(imgMap))
			vc4Mips[intMap] = maxf(log(float(imgMap.get_width()) / float(intSize)) / log(2.0), 0.0)
			intMap += 1
		_matPack.set_shader_parameter("map_mips", vc4Mips)
		_matPack.set_shader_parameter("green_sign", -1.0 if resLayer.flip_green else 1.0)
	var texColour: DrawableTexture2D = DrawableTexture2D.new()
	texColour.setup(intSize, intSize, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH, Color(0.0, 0.0, 0.0, 0.0))
	var texRelief: DrawableTexture2D = DrawableTexture2D.new()
	texRelief.setup(intSize, intSize, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH, Color(0.0, 0.0, 0.0, 0.0))
	var texExtraArray: Array[DrawableTexture2D] = [texRelief]
	texColour.blit_rect_multi(rctAll, texSourceArray, texExtraArray, Color.WHITE, 0, _matPack)
	var imgColour: Image = texColour.get_image()
	imgColour.convert(Image.FORMAT_RGBA8)
	imgColour.generate_mipmaps()
	var imgRelief: Image = texRelief.get_image()
	imgRelief.generate_mipmaps()
	return [imgColour, imgRelief]
