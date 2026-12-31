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
@export var phone_quality: WebCloudRenderer.Quality = WebCloudRenderer.Quality.LOW

static var _on: bool = false # Kept while the scene starts again.

var _clouds: WebCloudRenderer


func _ready() -> void:
	terrain.origin_shifted.connect(func(_offset: Vector3) -> void: _follow_origin())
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
	elif _clouds != null:
		_clouds.fade_in()
	else:
		_clouds = (load(SCENE) as PackedScene).instantiate()
		_clouds.nodSun = sun
		var phone: bool = OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")
		if phone or OS.has_feature("web") or OS.get_cmdline_user_args().has("--as-web"):
			_clouds.bolSpread = true
			_clouds.fltResolutionScale = web_resolution
		if phone:
			_clouds.intQuality = phone_quality
		add_child(_clouds)
		_follow_origin()


## Tells the clouds how hazy it is and where the water is, for their shadows.
func _process(_delta: float) -> void:
	if not _on or _clouds == null:
		return
	var environment: Environment = atmosphere.world_environment.environment
	if atmosphere.is_on():
		_clouds.fltShadowHaze = atmosphere.density * (AIR_HAZE + DUST_HAZE * atmosphere.haze)
	else:
		_clouds.fltShadowHaze = environment.fog_density if environment.fog_enabled else 0.0
	_clouds.bolWater = true
	_clouds.fltWaterHeight = terrain.settings.sea_level + terrain.settings.tide


## The clouds stay over the same land when the world is moved back to the middle.
func _follow_origin() -> void:
	if _clouds == null:
		return
	var origin: Vector2 = terrain.get_origin()
	_clouds.shift_origin(Vector3(origin.x, -raised, origin.y) - _clouds.vc3WorldOffset)
