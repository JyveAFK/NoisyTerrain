class_name WebCloudLand
extends Node
## A coarse map of the land's heights round the camera, so that the clouds are not
## worked out behind mountains. WebCloudRenderer makes one; set_land() turns it on.
##
## From the map a tiny picture is drawn each frame, the skyline: for each way you can
## look, the slope below which the land hides everything, and how far off it is. A ray
## looks itself up there, which costs next to nothing where there is nothing to hide.
##
## The map wraps round: a place always has the same pixel, and as the camera moves
## only the rows and columns that come into reach are asked for, a few each frame.

const intPixels := 256
## Metres from one height to the next, and across the whole map.
const fltCell := 125.0
const fltSize := intPixels * fltCell
## Most time spent on it in a frame.
const intBudgetUsec := 300
const fltUnknown := -20000.0

## Ways to look that the skyline is worked out for.
const intSkyline := 512

## Gives the height at x, z of the clouds' own space (scene plus vc3WorldOffset).
## Not valid = no land.
var funHeight: Callable

var _resImage := Image.create_empty(intPixels, intPixels, false, Image.FORMAT_RH)
var _resTexture: ImageTexture
var _nodViewport: SubViewport
var _resMaterial := ShaderMaterial.new()
var _vc2iMiddle := Vector2i.ZERO
var _bolPlaced: bool = false
var _bolFilled: bool = false
var _bolFresh: bool = false
## Lines still to fill: x = 0 for a row, 1 for a column, y = its number, z = how far along.
var _vc3iLineArray: Array[Vector3i] = []
var _fltTop: float = fltUnknown
var _intFrame: int = 0


func _init() -> void:
	name = "Land"
	_resImage.fill(Color(fltUnknown, 0.0, 0.0))
	_resTexture = ImageTexture.create_from_image(_resImage)
	_resMaterial.shader = load("res://web_clouds/shaders/web_cloud_skyline.gdshader")
	_resMaterial.set_shader_parameter("texLand", _resTexture)
	_resMaterial.set_shader_parameter("fltLandSize", fltSize)
	_resMaterial.set_shader_parameter("fltLandCell", fltCell)
	_nodViewport = SubViewport.new()
	_nodViewport.name = "Skyline"
	_nodViewport.size = Vector2i(intSkyline, 2)  # the least height there is
	_nodViewport.disable_3d = true
	_nodViewport.transparent_bg = true
	_nodViewport.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	_nodViewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var nodRect := ColorRect.new()
	nodRect.size = Vector2(intSkyline, 2.0)
	nodRect.material = _resMaterial
	_nodViewport.add_child(nodRect)
	add_child(_nodViewport)


## Takes another land, or none.
func set_height(funNewHeight: Callable) -> void:
	funHeight = funNewHeight
	_bolPlaced = false


## Call once a frame with the camera's place in the scene.
func update(vc3CamPos: Vector3, vc3WorldOffset: Vector3) -> void:
	if not funHeight.is_valid():
		return
	var vc2Camera := Vector2(vc3CamPos.x + vc3WorldOffset.x, vc3CamPos.z + vc3WorldOffset.z)
	# Half a pixel on: a height belongs to the middle of its pixel.
	var vc2Eye := (vc2Camera + Vector2.ONE * fltCell * 0.5).posmod(fltSize)
	_resMaterial.set_shader_parameter("vc3LandEye", Vector3(vc2Eye.x, vc3CamPos.y, vc2Eye.y))
	_nodViewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var vc2iHere := Vector2i((vc2Camera / fltCell).round())
	var vc2iMoved := vc2iHere - _vc2iMiddle
	if not _bolPlaced or maxi(absi(vc2iMoved.x), absi(vc2iMoved.y)) >= intPixels:
		_bolPlaced = true
		_bolFilled = false
		_fltTop = fltUnknown
		_vc2iMiddle = vc2iHere
		_resImage.fill(Color(fltUnknown, 0.0, 0.0))
		_vc3iLineArray.clear()
		# From the middle outward.
		for intRow in intPixels:
			_vc3iLineArray.append(Vector3i(0, vc2iHere.y + (ceili(intRow / 2.0) if intRow % 2 == 1 else -floori(intRow / 2.0)), 0))
		_bolFresh = true
	elif vc2iMoved != Vector2i.ZERO:
		_vc2iMiddle = vc2iHere
		@warning_ignore("integer_division")
		var intHalf := intPixels / 2
		for intStep in absi(vc2iMoved.x):
			_forget(1, vc2iHere.x + (intHalf - 1 - intStep if vc2iMoved.x > 0 else -intHalf + intStep))
		for intStep in absi(vc2iMoved.y):
			_forget(0, vc2iHere.y + (intHalf - 1 - intStep if vc2iMoved.y > 0 else -intHalf + intStep))
	_fill()
	_intFrame += 1
	if _bolFresh and (_intFrame % 8 == 0 or _vc3iLineArray.is_empty()):
		_bolFresh = false
		_resTexture.update(_resImage)
	if not _bolFilled and _vc3iLineArray.is_empty():
		_bolFilled = true
		print("[WebClouds] Map of the land is ready: %d km, up to %.0f m" % [roundi(fltSize / 1000.0), _fltTop])


## A line that has come into reach holds the land of the far side: unknown until asked.
func _forget(intKind: int, intLine: int) -> void:
	var intAt := posmod(intLine, intPixels)
	_resImage.fill_rect(Rect2i(intAt, 0, 1, intPixels) if intKind == 1 else Rect2i(0, intAt, intPixels, 1), Color(fltUnknown, 0.0, 0.0))
	_vc3iLineArray.append(Vector3i(intKind, intLine, 0))
	_bolFresh = true


func _fill() -> void:
	var intStart := Time.get_ticks_usec()
	@warning_ignore("integer_division")
	var intHalf := intPixels / 2
	while not _vc3iLineArray.is_empty() and Time.get_ticks_usec() - intStart < intBudgetUsec:
		var vc3iLine := _vc3iLineArray[0]
		var bolColumn := vc3iLine.x == 1
		# Out of reach again: its pixels belong to another line now.
		var intAway := vc3iLine.y - (_vc2iMiddle.x if bolColumn else _vc2iMiddle.y)
		if intAway < -intHalf or intAway >= intHalf or vc3iLine.z >= intPixels:
			_vc3iLineArray.pop_front()
			continue
		var intFirst := (_vc2iMiddle.y if bolColumn else _vc2iMiddle.x) - intHalf
		for intAt in range(vc3iLine.z, mini(vc3iLine.z + 32, intPixels)):
			var vc2iCell := Vector2i(vc3iLine.y, intFirst + intAt) if bolColumn else Vector2i(intFirst + intAt, vc3iLine.y)
			var fltHeight: float = funHeight.call(vc2iCell.x * fltCell, vc2iCell.y * fltCell)
			_fltTop = maxf(_fltTop, fltHeight)
			_resImage.set_pixel(posmod(vc2iCell.x, intPixels), posmod(vc2iCell.y, intPixels), Color(fltHeight, 0.0, 0.0))
		_vc3iLineArray[0].z += 32
		_bolFresh = true


func set_uniforms(resMaterial: ShaderMaterial) -> void:
	resMaterial.set_shader_parameter("bolLand", funHeight.is_valid())
	resMaterial.set_shader_parameter("texSkyline", _nodViewport.get_texture())
