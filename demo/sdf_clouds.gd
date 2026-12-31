class_name DemoSdfClouds
extends Node
## Turns the SunshineSDF clouds (addons/SunshineSDF) on and off in the demo, with V: clouds with real depth, which you can fly into, with
## their own sky, sun and distance haze, in place of the painted sky, clouds and fog. Forward+ only.
##
## Their look and quality are set in demo/sdf_clouds.tscn, on its clouds_resource. Nothing of the addon is loaded until they are turned
## on for the first time, so web builds and everyone who never does pay nothing for it at start-up.
## They bring the same air as the Sunshine atmosphere (H), so only one of the two is ever on.

const SCENE: String = "res://demo/sdf_clouds.tscn"

@export var world_environment: WorldEnvironment
@export var terrain: NoiseTerrain
@export var sky: NoiseTerrainSky
@export var sun: DirectionalLight3D
@export var atmosphere: DemoAtmosphere

static var _on: bool = false # Kept while the scene starts again.

var _driver: Node # A SunshineSDFDriver. Not named as a type here, as that would load the addon with the demo.
var _effect: CompositorEffect # A SunshineSDF, likewise.
var _running: bool = false # _on, but only from when the scene has been changed for them.
var _fog: bool = false # As they were before they were turned on.
var _clouds: bool = false
var _light: Color = Color.WHITE


func _ready() -> void:
	terrain.origin_shifted.connect(func(_offset: Vector3) -> void: _follow_origin())
	if _on:
		_on = false
		switch()


## The scene's Environment is kept when the scene starts again, so it is left as it was found.
func _exit_tree() -> void:
	if _running:
		world_environment.environment.fog_enabled = _fog


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _running and is_instance_valid(_driver):
		_driver.free() # Turned off, it is in no scene that would free it.


func is_on() -> bool:
	return _on


func switch() -> void:
	if not DemoAtmosphere.is_possible():
		return
	_on = not _on
	if not _on:
		_stop()
		return
	if atmosphere.is_on():
		atmosphere.switch()
		await RenderingServer.frame_post_draw # It gives the sun its colour and the sky back while drawing.
	if _on and is_inside_tree() and not _running:
		_start()


func _start() -> void:
	_running = true
	if _driver == null:
		_driver = (load(SCENE) as PackedScene).instantiate()
		_effect = _driver.get("clouds_resource")
	var environment: Environment = world_environment.environment
	_fog = environment.fog_enabled
	_clouds = sky.clouds_enabled
	_light = sun.light_color
	environment.fog_enabled = false # Their haze takes its place.
	sky.clouds_enabled = false
	_follow_origin()
	_driver.set("world_environment", world_environment)
	add_child(_driver)
	_driver.call("add_directional_light", sun)
	DemoAtmosphere.draw_with(world_environment, _effect)
	_effect.enabled = true


func _stop() -> void:
	if not _running:
		return
	_running = false
	_effect.enabled = false
	remove_child(_driver) # It gives the environment its sky back.
	world_environment.environment.fog_enabled = _fog
	sky.clouds_enabled = _clouds
	sun.light_color = _light


## The clouds stay over the same land when the world is moved back to the middle.
func _follow_origin() -> void:
	if _driver != null:
		var origin: Vector2 = terrain.get_origin()
		_driver.set("origin_offset", Vector3(-origin.x, 0.0, -origin.y))
