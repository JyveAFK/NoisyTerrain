class_name WebCloudRainMap
extends Node
## The sky around the camera seen from above: how much light gets through the
## clouds and how stormy they are. WebCloudRenderer makes one when it has rain.
## It is only drawn again when something in it changes.
##
## Drawing it takes a good part of a frame, so it is never done in one go while
## you play: a second picture is filled strip by strip, a strip a frame, and takes
## the place of the first once it is whole.

const intPixels := 512
## Width of sky covered, in metres.
const fltSize := 64000.0
## The camera may move this far before the map follows.
const fltFollowDistance := 2500.0
## And a WebCloudStorm this far before it is drawn in its new place.
const fltStormStep := 20.0
const intStrips := 8
## Least time from one drawing to the next.
const intRestMsec := 500

## Scene position of the middle. Kept on the map's own pixel grid in cloud
## space, so nothing shimmers when it moves.
var vc2Centre: Vector2 = Vector2.ZERO
var _vc2NextCentre: Vector2 = Vector2.ZERO
## Times drawn whole so far, to check that it rests.
var intDrawn: int = 0

var _nodViewportArray: Array[SubViewport] = []
var _nodRectArray: Array[ColorRect] = []
## The one that is read; the other is being drawn or waits.
var _intShown: int = 0
## Strip to draw next, -1 = none.
var _intStrip: int = -1
var _intStartedMsec: int = -intRestMsec
var _bolChanged: bool = false
var _resMaterial: ShaderMaterial
var _bolPlaced: bool = false
var _dicLast: Dictionary = {}
var _varLastStorm: Variant = null
var _varLastEdge: Variant = null
var _resLastData: WebCloudData
var _vc3LastSun: Vector3 = Vector3.ZERO


func _init() -> void:
	name = "RainMap"
	_resMaterial = ShaderMaterial.new()
	_resMaterial.shader = load("res://web_clouds/shaders/web_cloud_rain_map.gdshader")
	for intIndex in 2:
		var nodViewport := SubViewport.new()
		nodViewport.name = "Map%d" % intIndex
		nodViewport.size = Vector2i(8, 8)
		nodViewport.disable_3d = true
		nodViewport.transparent_bg = true
		nodViewport.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		nodViewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var nodRect := ColorRect.new()
		nodRect.material = _resMaterial
		nodViewport.add_child(nodRect)
		add_child(nodViewport)
		_nodViewportArray.append(nodViewport)
		_nodRectArray.append(nodRect)


func get_texture() -> ViewportTexture:
	return _nodViewportArray[_intShown].get_texture()


## Draws a strip of the map if it has to. Call once a frame.
func update(nodClouds: WebCloudRenderer, vc3CamPos: Vector3, vc3SunDir: Vector3) -> void:
	# At once: the first time, for other clouds, and after a jump to another place.
	var bolNow := not _bolPlaced or nodClouds.get_cloud_data() != _resLastData
	var bolDraw := false
	var vc2Cam := Vector2(vc3CamPos.x, vc3CamPos.z)
	if not _bolPlaced or vc2Cam.distance_to(_vc2NextCentre) > fltFollowDistance:
		bolNow = bolNow or vc2Cam.distance_to(vc2Centre) > fltSize * 0.25
		_bolPlaced = true
		var fltPixel := fltSize / intPixels
		_vc2NextCentre = Vector2(
			snappedf(vc3CamPos.x + nodClouds.vc3WorldOffset.x, fltPixel) - nodClouds.vc3WorldOffset.x,
			snappedf(vc3CamPos.z + nodClouds.vc3WorldOffset.z, fltPixel) - nodClouds.vc3WorldOffset.z)
		bolDraw = true
	if nodClouds.get_cloud_data() != _resLastData:
		_resLastData = nodClouds.get_cloud_data()
		_resMaterial.set_shader_parameter("texShape", _resLastData.get_shape_texture())
		_resMaterial.set_shader_parameter("fltMostWater", _resLastData.fltMostWater)
		_resMaterial.set_shader_parameter("fltShadeScale", _resLastData.fltShadeScale)
		_resMaterial.set_shader_parameter("texWeather", _resLastData.get_weather_texture())
		bolDraw = true
	if vc3SunDir.angle_to(_vc3LastSun) > 0.002:
		_vc3LastSun = vc3SunDir
		bolDraw = true
	var resRain := nodClouds._get_rain_now()
	var dicHeights := nodClouds._get_rain_heights()
	var nodStorm := nodClouds.get_storm()
	var dicNow := {
		"fltCover": resRain.fltCover,
		"fltStrength": resRain.fltStrength,
		"bolTileClouds": nodClouds.bolCloudLayer,
		"fltMapPlane": dicHeights["fltPlane"],
		"fltMapRainTop": dicHeights["fltTop"],
		"fltTileRainTop": WebCloudWeather.get_rain_top(_resLastData) - nodClouds.vc3WorldOffset.y,
		"fltShadowDensity": nodClouds.fltShadowDensity,
		"bolNoRepeat": nodClouds.is_never_repeating(),
	}
	if nodStorm != null:
		dicNow["fltStormRain"] = snappedf(nodStorm.get_rain_strength(), 0.01)
		dicNow["fltStormBase"] = nodStorm.get_base_height()
	var nodEdge := nodClouds.get_edge()
	if nodEdge != null:
		dicNow["vc2EdgeRain"] = Vector2(nodEdge.fltRain, nodEdge.fltRainWidth)
	var varEdgeNow: Variant = null
	if nodEdge != null:
		varEdgeNow = nodEdge.get_state(nodClouds.vc3WorldOffset, fltStormStep)
	if varEdgeNow != _varLastEdge:
		_varLastEdge = varEdgeNow
		bolDraw = true
	# A storm on the move is drawn again every so many metres, or as it grows.
	var varStormNow: Variant = null
	if nodStorm != null:
		varStormNow = [nodStorm, (nodStorm.global_position + nodClouds.vc3WorldOffset).snappedf(fltStormStep), nodStorm.global_rotation.snappedf(0.005), snappedf(nodStorm.fltGrowth, 0.004), snappedf(nodStorm.fltStrength, 0.02), nodStorm.get_bend()]
	if varStormNow != _varLastStorm:
		_varLastStorm = varStormNow
		bolDraw = true
	if dicNow != _dicLast:
		_dicLast = dicNow
		bolDraw = true
	_bolChanged = _bolChanged or bolDraw
	if bolNow:
		_begin(nodClouds, nodStorm, vc3SunDir)
		_draw_strip(0.0, 1.0)
		_finish()
		return
	if _intStrip < 0 and _bolChanged and Time.get_ticks_msec() - _intStartedMsec >= intRestMsec:
		_begin(nodClouds, nodStorm, vc3SunDir)
	if _intStrip < 0:
		return
	_draw_strip(float(_intStrip) / intStrips, 1.0 / intStrips)
	_intStrip += 1
	if _intStrip == intStrips:
		# Maps are drawn before the clouds, so the last strip is there in time.
		_finish()


## Everything is as it is now until the map is whole, or its strips would not fit.
func _begin(nodClouds: WebCloudRenderer, nodStorm: WebCloudStorm, vc3SunDir: Vector3) -> void:
	_bolChanged = false
	_intStartedMsec = Time.get_ticks_msec()
	_intStrip = 0
	nodClouds._set_volume_uniforms(_resMaterial)
	nodClouds._set_front_uniforms(_resMaterial, nodStorm)
	for strName: String in _dicLast:
		_resMaterial.set_shader_parameter(strName, _dicLast[strName])
	_resMaterial.set_shader_parameter("vc2MapCentre", _vc2NextCentre)
	_resMaterial.set_shader_parameter("fltMapSize", fltSize)
	_resMaterial.set_shader_parameter("vc3SunDir", vc3SunDir)


func _draw_strip(fltFrom: float, fltShare: float) -> void:
	var nodViewport := _nodViewportArray[1 - _intShown]
	nodViewport.size = Vector2i(intPixels, intPixels)
	var nodRect := _nodRectArray[1 - _intShown]
	nodRect.position = Vector2(0.0, fltFrom * intPixels)
	nodRect.size = Vector2(intPixels, fltShare * intPixels)
	_resMaterial.set_shader_parameter("vc2Strip", Vector2(fltFrom, fltShare))
	nodViewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func _finish() -> void:
	_intShown = 1 - _intShown
	vc2Centre = _vc2NextCentre
	_intStrip = -1
	intDrawn += 1


func set_uniforms(resMaterial: ShaderMaterial) -> void:
	resMaterial.set_shader_parameter("texRainMap", get_texture())
	resMaterial.set_shader_parameter("vc2RainMapCentre", vc2Centre)
	resMaterial.set_shader_parameter("fltRainMapSize", fltSize)


## The scene moved by -vc3Shift: the picture is still right, its place is not.
func shift_origin(vc3Shift: Vector3) -> void:
	vc2Centre -= Vector2(vc3Shift.x, vc3Shift.z)
	_vc2NextCentre -= Vector2(vc3Shift.x, vc3Shift.z)
	if _intStrip >= 0:
		# Half drawn for the old place: start over.
		_intStrip = -1
		_bolChanged = true
		_intStartedMsec = -intRestMsec
