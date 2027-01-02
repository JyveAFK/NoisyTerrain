class_name DemoWebClouds
extends Node
## Turns the WebSDFCloud clouds (web_clouds/) on and off in the demo, with B: clouds with real depth that run on every renderer, the web
## and phones included, in place of the painted ones.
##
## Their look and quality are set in demo/web_clouds.tscn. Nothing of that is loaded until they are turned on for the first time.
## "-- --as-web" on the command line gives the desktop the clouds of web builds, to compare.
## Only one kind of clouds shows at a time: demo/hud.gd turns the SDF clouds (V) off for these, and the other way round.

const SCENE: String = "res://demo/web_clouds.tscn"
const AIR_HAZE: float = 1.35e-5 ## What the atmosphere's (H) clean air at sea level takes from green light, per metre,
const DUST_HAZE: float = 4.44e-6 ## and its haze on a clear day. Both are 1 on the Atmosphere node.

@export var terrain: NoiseTerrain
@export var sun: DirectionalLight3D
@export var atmosphere: DemoAtmosphere
## How far the clouds are raised, in metres. As they were made, their lowest are at 1000 m, below the mountain tops.
@export var raised: float = 1000.0:
	set(value):
		raised = value
		_follow_origin()

@export_group("Web and phones")
## Browsers and phones work out a quarter of the clouds' picture each frame, at this share of the screen's size.
@export_range(0.2, 1.0, 0.05) var web_resolution: float = 0.5
## Frames a second held there: the clouds get coarser while frames run late, or the 3D view if that is what is slow. 0 = not held.
@export_range(0, 120) var web_fps: int = 30
@export var phone_quality: WebCloudRenderer.Quality = WebCloudRenderer.Quality.LOW

## The weather R goes through, and the storms of K.
enum Storm { NONE, THUNDERSTORM, WALL, COLD_FRONT }
const RAINS: Array[String] = ["dry", "drizzle", "steady rain", "downpour", "thunderstorms"]
const STORMS: Array[String] = ["none", "thunderstorm", "storm wall", "cold front"]
const DRYING_SECONDS: float = 40.0 ## How long the land takes to dry once the rain is turned off.

static var _on: bool = false # Kept while the scene starts again.
static var _rain: int = 0

var _storm: Storm = Storm.NONE
var _storm_node: WebCloudStorm
var _edge: WebCloudEdge
var _wetness: float = 0.0
var _hold: int = 0

var _clouds: WebCloudRenderer


func _ready() -> void:
	terrain.origin_shifted.connect(func(offset: Vector3) -> void:
		if _storm_node != null:
			_storm_node.position -= offset
		_follow_origin())
	if _on:
		_on = false
		switch()


func is_on() -> bool:
	return _on


func switch() -> void:
	_on = not _on
	atmosphere.replaced = _on
	if not _on:
		_clouds.fade_out(0.0) # Out of sight they are not worked out either.
		_clouds.intHoldFps = 0
		_wetness = 0.0
		terrain.set_rain({})
	elif _clouds != null:
		_clouds.fade_in()
		_clouds.intHoldFps = _hold
	else:
		_clouds = (load(SCENE) as PackedScene).instantiate()
		_clouds.nodSun = sun
		var phone: bool = OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")
		if phone or OS.has_feature("web") or OS.get_cmdline_user_args().has("--as-web"):
			_clouds.bolSpread = true
			_clouds.fltResolutionScale = web_resolution
			_hold = web_fps
		if phone:
			_clouds.intQuality = phone_quality
		_clouds.bolWebSettings = false # Set here instead.
		_clouds.intHoldFps = _hold
		add_child(_clouds)
		_clouds.set_land(terrain.settings.height) # Clouds behind mountains are not worked out.
		_apply_rain()
		_follow_origin()


## Goes on to the next weather: dry, drizzle, steady rain, a downpour, thunderstorms. Turns the clouds on if they are off.
func next_rain() -> void:
	_rain = (_rain + 1) % RAINS.size()
	if not _on:
		switch()
	_apply_rain()
	print("[Demo] Rain: %s" % RAINS[_rain])


func _apply_rain() -> void:
	if _rain == 0:
		_clouds.resRain = null
		return
	_clouds.resRain = WebCloudRain.make((_rain - 1) as WebCloudRain.Preset)
	_clouds.resRain.fltGroundHeight = terrain.settings.sea_level - raised


## Puts the next kind of storm ahead of the camera, where it grows for 40 seconds: none, one thunderstorm, a wall of them, or that
## wall with clear air in front and the other clouds behind it. Call only while the clouds are on, or it turns them on.
func next_storm() -> void:
	_storm = ((_storm + 1) % STORMS.size()) as Storm
	if not _on:
		switch()
	if _edge != null:
		_edge.queue_free()
		_edge = null
	if _storm_node != null and _storm != Storm.COLD_FRONT:
		_storm_node.queue_free()
		_storm_node = null
	print("[Demo] Storm: %s" % STORMS[_storm])
	if _storm == Storm.NONE:
		return
	var wall: bool = _storm != Storm.THUNDERSTORM
	if _storm_node == null:
		_storm_node = WebCloudStormWall.new() if wall else WebCloudStorm.new()
		_storm_node.name = "Storm"
		_storm_node.fltSpeed = 30.0 if wall else 12.0
		_storm_node.get_rain_look().fltGroundHeight = terrain.settings.sea_level - raised
		add_child(_storm_node)
		var camera: Camera3D = get_viewport().get_camera_3d()
		var ahead: Vector3 = -camera.global_basis.z
		ahead = Vector3(ahead.x, 0.0, ahead.z).normalized()
		_storm_node.global_position = Vector3(camera.global_position.x, raised, camera.global_position.z) + ahead * (22000.0 if wall else 15000.0)
		_storm_node.rotation.y = atan2(-ahead.x, -ahead.z) + (PI if wall else 1.2)
		_storm_node.fltGrowth = 0.0
		_storm_node.grow_to(1.0, 40.0)
		_storm_node.fltStrength = 0.02 # It thickens, so that it does not pop into view.
		create_tween().tween_property(_storm_node, "fltStrength", 1.0, 4.0)
	if _storm == Storm.COLD_FRONT:
		_edge = WebCloudEdge.new()
		_edge.nodFollowWall = _storm_node as WebCloudStormWall
		_edge.fltRain = 0.7
		_edge.fltSoftness = 2500.0
		_edge.get_rain_look().fltGroundHeight = terrain.settings.sea_level - raised
		add_child(_edge)


## For the text on screen.
func describe_weather() -> String:
	var storm: String = STORMS[_storm]
	if _storm_node != null and _storm_node.fltGrowth < 1.0:
		storm += " %d%% grown" % roundi(_storm_node.fltGrowth * 100.0)
	return "rain: %s (R)   storm: %s (K)%s" % [RAINS[_rain], storm, "   " + _clouds.describe_pace() if _on and _hold > 0 else ""]


## Makes the land wet where it rains, and lets it dry afterwards.
func _wet_land(delta: float) -> void:
	var map: Dictionary = _clouds.get_wet_map()
	if map.is_empty():
		return
	_wetness = move_toward(_wetness, 1.0 if map.raining else 0.0, delta / (4.0 if map.raining else DRYING_SECONDS))
	terrain.set_rain(map, _wetness)


## Tells the clouds how hazy it is and where the water is, for their shadows.
func _process(delta: float) -> void:
	if not _on or _clouds == null:
		return
	var environment: Environment = atmosphere.world_environment.environment
	if atmosphere.is_on():
		_clouds.fltShadowHaze = atmosphere.density * (AIR_HAZE + DUST_HAZE * atmosphere.haze)
	else:
		_clouds.fltShadowHaze = environment.fog_density if environment.fog_enabled else 0.0
	_wet_land(delta)
	_clouds.bolWater = true
	_clouds.fltWaterHeight = terrain.settings.sea_level + terrain.settings.tide


## The clouds stay over the same land when the world is moved back to the middle.
func _follow_origin() -> void:
	if _clouds == null:
		return
	var origin: Vector2 = terrain.get_origin()
	_clouds.shift_origin(Vector3(origin.x, -raised, origin.y) - _clouds.vc3WorldOffset)
