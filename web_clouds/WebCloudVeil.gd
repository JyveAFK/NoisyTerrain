class_name WebCloudVeil
extends Node3D
## Wisps of cloud right at the camera, drawn over the real clouds. Flying out of a
## cloud, those need a few frames to settle; this hides them until they have.
## Add it to the scene and set nodClouds. Costs nothing away from clouds.
##
## It looks ahead along the flight path, so the wisps are there before the edge is.
## They stay where they are in the world and the camera flies through them, which is
## why they stream past after the exit instead of fading like a picture. Going by
## the cloud on each side, only that side gets wisps when you skim one.

@export var nodClouds: WebCloudRenderer
## How much the wisps cover, 0 = none.
@export_range(0.0, 1.5, 0.01) var fltAmount: float = 1.0
## Seconds of flight it looks ahead.
@export_range(0.0, 1.0, 0.01) var fltAheadSeconds: float = 0.25
## Seconds the wisps last once you are out.
@export_range(0.05, 2.0, 0.01) var fltLinger: float = 0.75
## Below the first speed (m/s) there are none, as slow clouds need no hiding; from
## the second on all.
@export var vc2SpeedRange := Vector2(15.0, 60.0)

const fltJumpSpeed := 4000.0
## How far to each side the cloud is felt for, in metres.
const fltFeel := 120.0
const intLayers := 4  # as in the shader

## 0..1: how much of the view the wisps cover now.
var fltCover: float = 0.0

var _nodQuad: MeshInstance3D
var _resMaterial := ShaderMaterial.new()
var _vc3Last := Vector3.INF
var _nodLastCamera: Camera3D
var _vc3Speed := Vector3.ZERO
## Cloud at the camera, and how it changes per metre, as shown.
var _fltMiddle: float = 0.0
var _vc3Slope := Vector3.ZERO
var _fltSpacing: float = 34.0
var _fltTravel: float = 0.0
var _vc3Side := Vector3.ZERO
var _fltOptical: float = 1.0
var _fltStorm: float = 0.0
var _intFrame: int = 0


func _ready() -> void:
	process_priority = 999  # after the camera has moved
	_resMaterial.shader = preload("res://web_clouds/shaders/web_cloud_veil.gdshader")
	_resMaterial.render_priority = Material.RENDER_PRIORITY_MAX
	var resQuad := QuadMesh.new()
	resQuad.size = Vector2(2.0, 2.0)
	_nodQuad = MeshInstance3D.new()
	_nodQuad.name = "VeilQuad"
	_nodQuad.mesh = resQuad
	_nodQuad.material_override = _resMaterial
	_nodQuad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nodQuad.custom_aabb = AABB(Vector3.ONE * -1.0e6, Vector3.ONE * 2.0e6)
	_nodQuad.visible = false
	add_child(_nodQuad)
	print("[WebClouds] Wisps at the camera ready")


func _process(fltDelta: float) -> void:
	if nodClouds == null or not nodClouds.bolReady or _nodQuad == null:
		return
	var nodCamera := nodClouds.get_render_camera()
	if nodCamera == null or fltAmount <= 0.0 or nodClouds.fltOpacity <= 0.0:
		_hide()
		return
	fltDelta = clampf(fltDelta, 0.001, 0.1)
	var vc3Here := nodCamera.global_position
	# With the world offset, so that a shift of the origin is no movement.
	var vc3Place := vc3Here + nodClouds.vc3WorldOffset
	var vc3Moved := vc3Place - _vc3Last
	if nodCamera != _nodLastCamera or vc3Moved.length() > fltJumpSpeed * fltDelta:
		vc3Moved = Vector3.ZERO
		_vc3Speed = Vector3.ZERO
		_fltMiddle = 0.0
	_vc3Last = vc3Place
	_nodLastCamera = nodCamera
	_vc3Speed = _vc3Speed.lerp(vc3Moved / fltDelta, 1.0 - exp(-fltDelta * 10.0))
	_intFrame += 1
	_feel(vc3Here, fltDelta)
	var fltFast := smoothstep(vc2SpeedRange.x, vc2SpeedRange.y, _vc3Speed.length())
	var fltShown := _fltMiddle * fltFast * minf(fltAmount, 1.0)
	fltCover = 1.0 - pow(1.0 - 0.6 * clampf(fltShown, 0.0, 1.0), intLayers * 0.6)
	if fltFast * fltAmount < 0.01 or maxf(_fltMiddle, _fltMiddle + _vc3Slope.length() * fltFeel) < 0.02:
		_hide()
		return
	if not _nodQuad.visible:
		# Further apart when fast, or they would flicker by. Only changed out of sight.
		_fltSpacing = clampf(_vc3Speed.length() * 0.18, 28.0, 160.0)
		_nodQuad.visible = true
	var vc3Ahead := -nodCamera.global_basis.z.normalized()
	_fltTravel = fposmod(_fltTravel + vc3Moved.dot(vc3Ahead), _fltSpacing)
	_light(vc3Here + _vc3Speed.limit_length(300.0) * 0.5)
	_resMaterial.set_shader_parameter("fltMiddle", _fltMiddle)
	_resMaterial.set_shader_parameter("vc3Slope", _vc3Slope)
	_resMaterial.set_shader_parameter("fltStrength", fltFast * fltAmount)
	_resMaterial.set_shader_parameter("fltSpacing", _fltSpacing)
	_resMaterial.set_shader_parameter("fltTravel", _fltTravel)
	# The noise repeats, so the place only matters within one repeat.
	var fltRepeat := _fltSpacing * 24.0
	_resMaterial.set_shader_parameter("vc3Place", Vector3(fposmod(vc3Place.x, fltRepeat), fposmod(vc3Place.y, fltRepeat), fposmod(vc3Place.z, fltRepeat)))


func _hide() -> void:
	fltCover = 0.0
	_nodQuad.visible = false


## How much cloud there is here, soon, and to each side.
func _feel(vc3Here: Vector3, fltDelta: float) -> void:
	var fltHere := _cloud_at(vc3Here)
	var fltSoon := _cloud_at(vc3Here + _vc3Speed * fltAheadSeconds * 0.5)
	# One axis a frame is enough.
	var intAxis := _intFrame % 3
	var vc3Axis := Vector3.ZERO
	vc3Axis[intAxis] = fltFeel
	_vc3Side[intAxis] = (_cloud_at(vc3Here + vc3Axis) - _cloud_at(vc3Here - vc3Axis)) / (2.0 * fltFeel)
	# In quickly, out slowly.
	var fltWanted := maxf(fltHere, fltSoon * 0.9)
	_fltMiddle = lerpf(_fltMiddle, fltWanted, 1.0 - exp(-fltDelta * 14.0)) if fltWanted > _fltMiddle else move_toward(_fltMiddle, fltWanted, fltDelta / fltLinger)
	_vc3Slope = _vc3Slope.lerp(_vc3Side, 1.0 - exp(-fltDelta * 6.0))


func _cloud_at(vc3At: Vector3) -> float:
	return smoothstep(0.1, 0.55, nodClouds.get_cloud_density(vc3At))


## The same light as the clouds round the camera, or the wisps would look pasted on.
func _light(vc3Here: Vector3) -> void:
	var dicLight := nodClouds.get_cloud_light(vc3Here, _intFrame % 2 == 0)
	if dicLight.has("fltOptical"):
		_fltOptical = lerpf(_fltOptical, dicLight["fltOptical"], 0.6)
		_fltStorm = lerpf(_fltStorm, dicLight["fltStorm"], 0.6)
	for strName: String in ["vc3SunDir", "vc3SunColor", "vc3AmbientTop", "vc3AmbientBottom", "vc3CloudColor", "texDetailLow", "fltHeight"]:
		_resMaterial.set_shader_parameter(strName, dicLight[strName])
	_resMaterial.set_shader_parameter("fltOptical", _fltOptical)
	_resMaterial.set_shader_parameter("fltStorm", _fltStorm)
