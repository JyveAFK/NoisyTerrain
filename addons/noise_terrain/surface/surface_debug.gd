class_name SurfaceDebug
extends HBoxContainer
## Three pictures of what the detailed ground is doing: the tiles round the camera from above, the atlas they are kept
## in, and the lookup. Each level has its own colour. Add it to a CanvasLayer and call setup().

const PICTURE_PIXELS: float = 220.0

var _matPictureArray: Array[ShaderMaterial] = []


func setup(objStream: SurfaceStream) -> void:
	add_theme_constant_override("separation", 10)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var strTitleArray: Array[String] = ["Tiles from above (middle enlarged)", "Tile cache, colours", "Lookup: levels 0 to 8, 1 m to 256 m (dark: stand-in)"]
	for intPicture: int in strTitleArray.size():
		var nodColumn: VBoxContainer = VBoxContainer.new()
		nodColumn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var nodTitle: Label = Label.new()
		nodTitle.text = strTitleArray[intPicture]
		nodTitle.add_theme_font_size_override("font_size", 12)
		nodTitle.add_theme_color_override("font_outline_color", Color.BLACK)
		nodTitle.add_theme_constant_override("outline_size", 4)
		nodColumn.add_child(nodTitle)
		var nodPicture: ColorRect = ColorRect.new()
		nodPicture.custom_minimum_size = Vector2(PICTURE_PIXELS * (2.5 if intPicture == 2 else 1.0), PICTURE_PIXELS)
		nodPicture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var matPicture: ShaderMaterial = ShaderMaterial.new()
		matPicture.shader = load("res://addons/noise_terrain/surface/surface_debug.gdshader")
		matPicture.set_shader_parameter("picture", intPicture)
		nodPicture.material = matPicture
		objStream.add_material(matPicture)
		_matPictureArray.append(matPicture)
		nodColumn.add_child(nodPicture)
		add_child(nodColumn)


## Turns the view lines on the first picture.
func show_camera(nodCamera: Camera3D) -> void:
	var vc3Forward: Vector3 = -nodCamera.global_basis.z
	var vc2Pixels: Vector2 = nodCamera.get_viewport().get_visible_rect().size
	_matPictureArray[0].set_shader_parameter("forward", Vector2(vc3Forward.x, vc3Forward.z).normalized())
	_matPictureArray[0].set_shader_parameter("half_view", atan(tan(deg_to_rad(nodCamera.fov) * 0.5) * vc2Pixels.x / maxf(vc2Pixels.y, 1.0)))
