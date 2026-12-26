class_name SurfaceBaker
extends RefCounted
## Bakes ground tiles: mixes the layers of a NoiseTerrainSurface into a slot of two atlases at once.
## - Colour atlas: square root of the colour (rgb), share of own colour (a).
## - Relief atlas: slope x, slope z, roughness, cavity. In RGBA8 the slopes are packed as s / (1 + |s|).
## A page of level k is a square of 2^k metres. Pages are named by whole numbers, in world coordinates.
## Every call that draws tiles is in here, because Godot 4.8 marks blit_rect_multi() as experimental.

## This and BORDER_PIXELS are also in surface_bake.gdshader.
const PAGE_PIXELS: int = 256
## Extra pixels on each side of a tile, so that smooth filtering never reads the tile next to it.
const BORDER_PIXELS: int = 4
const TILE_PIXELS: int = PAGE_PIXELS + 2 * BORDER_PIXELS
## Patches that hide repeats are numbered up to here, then start again. Also in surface_bake.gdshader.
const GRID_WRAP: float = 65536.0
## Metres across the grid that ragged edges are made on. Also in surface_bake.gdshader.
const EDGE_GRID: float = 4.0
## Coarser levels end up this much rougher per level, in place of the bumps they can't show.
const ROUGHER_PER_LEVEL: float = 0.06

var _resSurface: NoiseTerrainSurface
var _objLibrary: SurfaceLibrary
var _objFields: SurfaceFields = SurfaceFields.new()
var _matBake: ShaderMaterial = ShaderMaterial.new()
var _texColour: DrawableTexture2D = DrawableTexture2D.new()
var _texExtraArray: Array[DrawableTexture2D] = []
var _texSourceArray: Array[Texture2D] = []


static func get_page_size(intLevel: int) -> float:
	return pow(2.0, float(intLevel))


## Makes empty atlases of this many slots each way. The library must have been built already.
func setup(resSurface: NoiseTerrainSurface, objLibrary: SurfaceLibrary, vc2Slots: Vector2i) -> void:
	_resSurface = resSurface
	_objLibrary = objLibrary
	_objFields.setup(resSurface)
	var intFormat: DrawableTexture2D.DrawableFormat = DrawableTexture2D.DRAWABLE_FORMAT_RGBAH if resSurface.half_float \
			else DrawableTexture2D.DRAWABLE_FORMAT_RGBA8
	var vc2Size: Vector2i = vc2Slots * TILE_PIXELS
	_texColour.setup(vc2Size.x, vc2Size.y, intFormat, Color(0.0, 0.0, 0.0, 0.0))
	var texRelief: DrawableTexture2D = DrawableTexture2D.new()
	texRelief.setup(vc2Size.x, vc2Size.y, intFormat, Color(0.0, 0.0, 0.0, 0.0))
	_texExtraArray = [texRelief]
	var imgWhite: Image = Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	imgWhite.fill(Color.WHITE)
	_texSourceArray = [ImageTexture.create_from_image(imgWhite)]
	_matBake.shader = load("res://addons/noise_terrain/surface/surface_bake.gdshader")
	_matBake.set_shader_parameter("colour_layers", objLibrary.get_colour_array())
	_matBake.set_shader_parameter("relief_layers", objLibrary.get_relief_array())
	_matBake.set_shader_parameter("pack_slopes", not resSurface.half_float)


func get_colour_atlas() -> DrawableTexture2D:
	return _texColour


func get_relief_atlas() -> DrawableTexture2D:
	return _texExtraArray[0]


## Memory of both atlases on the graphics card, in MB.
func get_memory_mb() -> float:
	var fltPixels: float = float(_texColour.get_width()) * float(_texColour.get_height())
	return fltPixels * 2.0 * (8.0 if _resSurface.half_float else 4.0) / 1048576.0


## Draws one page into one slot. Reads the surface's settings afresh each time.
## imgFields: what the ground is like there, from SurfaceFields.make(). Null = flat ground, worked out here.
func bake_tile(vc2Slot: Vector2i, intLevel: int, vc2Page: Vector2i, imgFields: Image = null) -> void:
	if imgFields == null:
		imgFields = _objFields.make(Vector3i(intLevel, vc2Page.x, vc2Page.y))[0]
	var fltPageSize: float = get_page_size(intLevel)
	# In 64-bit here: large world positions would shimmer in a shader.
	var fltCornerX: float = float(vc2Page.x) * fltPageSize
	var fltCornerZ: float = float(vc2Page.y) * fltPageSize
	var vc4PlaceArray: PackedVector4Array = PackedVector4Array()
	var vc4LookArray: PackedVector4Array = PackedVector4Array()
	var vc4RuleArray: PackedVector4Array = PackedVector4Array()
	var vc4HeightArray: PackedVector4Array = PackedVector4Array()
	var vc4SteepArray: PackedVector4Array = PackedVector4Array()
	var vc4MoistArray: PackedVector4Array = PackedVector4Array()
	var vc4GridArray: PackedVector4Array = PackedVector4Array()
	var vc4BreakArray: PackedVector4Array = PackedVector4Array()
	var intLayers: int = mini(_resSurface.layers.size(), NoiseTerrainSurface.MAX_LAYERS)
	for intLayer: int in intLayers:
		var resLayer: NoiseTerrainSurfaceLayer = _resSurface.layers[intLayer]
		var fltSize: float = maxf(resLayer.size, 0.01)
		var fltShrink: float = (fltPageSize / float(PAGE_PIXELS)) / (fltSize / float(_resSurface.texture_size))
		vc4PlaceArray.append(Vector4(fposmod(fltCornerX, fltSize) / fltSize, fposmod(fltCornerZ, fltSize) / fltSize,
			fltPageSize / fltSize, maxf(log(fltShrink) / log(2.0), 0.0)))
		var colTint: Color = resLayer.tint.srgb_to_linear()
		vc4LookArray.append(Vector4(colTint.r, colTint.g, colTint.b, resLayer.own_colour))
		vc4RuleArray.append(Vector4(resLayer.patch_from, resLayer.patch_to, maxf(resLayer.patch_soft, 0.001),
			SurfaceLibrary.get_slope_scale(resLayer) * _resSurface.bump_strength))
		vc4HeightArray.append(Vector4(resLayer.height_from, resLayer.height_to, maxf(resLayer.height_soft, 0.01), 0.0))
		vc4SteepArray.append(Vector4(resLayer.steep_from, resLayer.steep_to, maxf(resLayer.steep_soft, 0.01), 0.0))
		vc4MoistArray.append(Vector4(resLayer.moist_from, resLayer.moist_to, maxf(resLayer.moist_soft, 0.001), 0.0))
		# Which patches are here. They sit on a slanted grid, so that three always meet at a point.
		var fltBreak: float = maxf(resLayer.break_size, 0.01)
		var fltGridX: float = (fltCornerX - fltCornerZ / sqrt(3.0)) / fltBreak
		var fltGridZ: float = fltCornerZ * 2.0 / sqrt(3.0) / fltBreak
		vc4GridArray.append(Vector4(fposmod(floorf(fltGridX), GRID_WRAP), fposmod(floorf(fltGridZ), GRID_WRAP),
			fltGridX - floorf(fltGridX), fltGridZ - floorf(fltGridZ)))
		vc4BreakArray.append(Vector4(float(resLayer.break_up), fltPageSize / fltBreak, fltBreak / fltSize, fltSize))
	_matBake.set_shader_parameter("layer_grid", vc4GridArray)
	_matBake.set_shader_parameter("layer_break", vc4BreakArray)
	_matBake.set_shader_parameter("layer_count", intLayers)
	_matBake.set_shader_parameter("layer_place", vc4PlaceArray)
	_matBake.set_shader_parameter("layer_look", vc4LookArray)
	_matBake.set_shader_parameter("layer_rule", vc4RuleArray)
	_matBake.set_shader_parameter("layer_height", vc4HeightArray)
	_matBake.set_shader_parameter("layer_steep", vc4SteepArray)
	_matBake.set_shader_parameter("layer_moist", vc4MoistArray)
	_matBake.set_shader_parameter("edge_place", Vector4(fposmod(floorf(fltCornerX / EDGE_GRID), GRID_WRAP), fposmod(floorf(fltCornerZ / EDGE_GRID), GRID_WRAP),
		fposmod(fltCornerX, EDGE_GRID) / EDGE_GRID, fposmod(fltCornerZ, EDGE_GRID) / EDGE_GRID))
	_matBake.set_shader_parameter("edge_step", fltPageSize / EDGE_GRID)
	_matBake.set_shader_parameter("edge_wander", _resSurface.edge_wander)
	_matBake.set_shader_parameter("height_blend", _resSurface.height_blend)
	_matBake.set_shader_parameter("sharpness", _resSurface.sharpness)
	_matBake.set_shader_parameter("coarse_roughness", minf(float(intLevel) * ROUGHER_PER_LEVEL, 0.5))
	_matBake.set_shader_parameter("fields", ImageTexture.create_from_image(imgFields))
	_texColour.blit_rect_multi(Rect2i(vc2Slot * TILE_PIXELS, Vector2i(TILE_PIXELS, TILE_PIXELS)), _texSourceArray,
			_texExtraArray, Color.WHITE, 0, _matBake)
