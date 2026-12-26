class_name SurfaceLibrary
extends RefCounted
## Draws the noise-made layers of a NoiseTerrainSurface into two texture arrays:
## - get_colour_array(): square root of the colour (rgb), height (a).
## - get_relief_array(): slope x, slope z, roughness, cavity.
## Finished layers are kept on disk, filed under a hash of everything that shapes them.

## Sent before each layer is made, and once at the end with done equal to total.
signal progress(done: int, total: int, title: String)

## Raise this after changing surface_noise.gdshader or surface_pack.gdshader: older files are then ignored.
const VERSION: int = 2

var use_cache: bool = true
## The files here are safe to delete at any time.
var objCache: TreeBakeCache = TreeBakeCache.new()

var _texColours: Texture2DArray
var _texReliefs: Texture2DArray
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


## What the stored slopes of a layer are multiplied by to get real ones.
static func get_slope_scale(resLayer: NoiseTerrainSurfaceLayer) -> float:
	return resLayer.bump_height / maxf(resLayer.size, 0.01)


## Makes or loads every layer. Takes several frames, so wait for it: `await library.build(surface)`.
func build(resSurface: NoiseTerrainSurface) -> void:
	var intTotal: int = mini(resSurface.layers.size(), NoiseTerrainSurface.MAX_LAYERS)
	if resSurface.layers.size() > intTotal:
		push_warning("NoiseTerrain: only the first %d surface layers are used." % intTotal)
	var imgColourArray: Array[Image] = []
	var imgReliefArray: Array[Image] = []
	for intLayer: int in intTotal:
		var resLayer: NoiseTerrainSurfaceLayer = resSurface.layers[intLayer]
		progress.emit(intLayer, intTotal, resLayer.layer_name)
		await (Engine.get_main_loop() as SceneTree).process_frame
		var intStarted: int = Time.get_ticks_msec()
		var strKey: String = _key(resLayer, resSurface.texture_size) if use_cache else ""
		var dicPacked: Dictionary = objCache._read(strKey)
		var bolLoaded: bool = not dicPacked.is_empty()
		if bolLoaded:
			imgColourArray.append(TreeBakeCache._unpack_image(dicPacked.colour))
			imgReliefArray.append(TreeBakeCache._unpack_image(dicPacked.relief))
		else:
			var imgMadeArray: Array[Image] = _make(resLayer, resSurface.texture_size)
			imgColourArray.append(imgMadeArray[0])
			imgReliefArray.append(imgMadeArray[1])
			objCache._write(strKey, {"colour": TreeBakeCache._pack_image(imgMadeArray[0]), "relief": TreeBakeCache._pack_image(imgMadeArray[1])})
		print("[NoiseTerrain] surfaces: layer %d of %d (%d%%) %s, %s in %d ms" % [intLayer + 1, intTotal,
			roundi(100.0 * float(intLayer + 1) / float(intTotal)), resLayer.layer_name,
			"loaded" if bolLoaded else "made", Time.get_ticks_msec() - intStarted])
	if intTotal > 0:
		_texColours = Texture2DArray.new()
		_texColours.create_from_images(imgColourArray)
		_texReliefs = Texture2DArray.new()
		_texReliefs.create_from_images(imgReliefArray)
	progress.emit(intTotal, intTotal, "")


static func _plain_image(colFill: Color) -> Image:
	var imgPlain: Image = Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	imgPlain.fill(colFill)
	return imgPlain


static func _plain_texture(colFill: Color) -> ImageTexture:
	return ImageTexture.create_from_image(_plain_image(colFill))


func _key(resLayer: NoiseTerrainSurfaceLayer, intSize: int) -> String:
	var objGradient: Gradient = resLayer.get_gradient()
	var hshAll: HashingContext = HashingContext.new()
	hshAll.start(HashingContext.HASH_SHA256)
	hshAll.update(var_to_bytes([VERSION, intSize, Engine.get_version_info().string, NoiseTerrain.is_compatibility_renderer(),
		resLayer.recipe, resLayer.noise_seed, objGradient.offsets, objGradient.colors, objGradient.interpolation_mode,
		objGradient.interpolation_color_space]))
	return hshAll.finish().hex_encode()


## Draws one layer and reads it back: [colour, relief], both with mipmaps.
func _make(resLayer: NoiseTerrainSurfaceLayer, intSize: int) -> Array[Image]:
	var rctAll: Rect2i = Rect2i(0, 0, intSize, intSize)
	var texSourceArray: Array[Texture2D] = [_texWhite]
	var texShape: DrawableTexture2D = DrawableTexture2D.new() # Held here until the drawing is done.
	texShape.setup(intSize, intSize, DrawableTexture2D.DRAWABLE_FORMAT_RGBAF, Color(0.0, 0.0, 0.0, 0.0))
	# The second target is only here for Compatibility. There, a plain blit_rect() is cut off at the size of whatever
	# extra target was drawn last, such as an atlas from an earlier build.
	var texUnused: DrawableTexture2D = DrawableTexture2D.new()
	texUnused.setup(intSize, intSize, DrawableTexture2D.DRAWABLE_FORMAT_RGBAF, Color(0.0, 0.0, 0.0, 0.0))
	var texUnusedArray: Array[DrawableTexture2D] = [texUnused]
	_matNoise.set_shader_parameter("recipe", resLayer.recipe)
	_matNoise.set_shader_parameter("noise_seed", resLayer.noise_seed)
	texShape.blit_rect_multi(rctAll, texSourceArray, texUnusedArray, Color.WHITE, 0, _matNoise)
	var imgGradient: Image = Image.create_empty(256, 1, false, Image.FORMAT_RGBA8)
	var objGradient: Gradient = resLayer.get_gradient()
	for intX: int in 256:
		imgGradient.set_pixel(intX, 0, objGradient.sample(float(intX) / 255.0))
	_matPack.set_shader_parameter("size", intSize)
	_matPack.set_shader_parameter("shape", texShape)
	_matPack.set_shader_parameter("gradient", ImageTexture.create_from_image(imgGradient))
	_matPack.set_shader_parameter("relief_bytes", false)
	var imgColour: Image = _draw_bytes(Vector2i(intSize, intSize))
	imgColour.generate_mipmaps()
	_matPack.set_shader_parameter("relief_bytes", true)
	var imgBytes: Image = _draw_bytes(Vector2i(intSize * 2, intSize))
	var imgRelief: Image = Image.create_from_data(intSize, intSize, false, Image.FORMAT_RGBAH, imgBytes.get_data())
	imgRelief.generate_mipmaps()
	return [imgColour, imgRelief]


func _draw_bytes(vc2Size: Vector2i) -> Image:
	var texSourceArray: Array[Texture2D] = [_texWhite]
	var texDrawn: DrawableTexture2D = DrawableTexture2D.new()
	texDrawn.setup(vc2Size.x, vc2Size.y, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8, Color(0.0, 0.0, 0.0, 0.0))
	var texUnused: DrawableTexture2D = DrawableTexture2D.new() # See _make().
	texUnused.setup(vc2Size.x, vc2Size.y, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8, Color(0.0, 0.0, 0.0, 0.0))
	var texUnusedArray: Array[DrawableTexture2D] = [texUnused]
	texDrawn.blit_rect_multi(Rect2i(Vector2i.ZERO, vc2Size), texSourceArray, texUnusedArray, Color.WHITE, 0, _matPack)
	return texDrawn.get_image()
