class_name DemoSdfClouds
extends Node
## Turns the SunshineSDF clouds (addons/SunshineSDF) on and off in the demo, with V: clouds with real depth, which you can fly into, in
## place of the painted ones. Forward+ only.
##
## By themselves they stand in the painted sky. With the Sunshine atmosphere (H) on too, they draw its sky, sun and haze themselves, with
## the look set on the Atmosphere node, as they have the same air built in: two effects would lay the haze over the land twice.
##
## Their look and quality are set in demo/sdf_clouds.tscn, on its clouds_resource. Nothing of the addon is loaded until they are turned
## on for the first time, so web builds and everyone who never does pay nothing for it at start-up.

const SCENE: String = "res://demo/sdf_clouds.tscn"
const CLEAR_HAZE: float = 5.328e-3 ## The addon's haze for a clear day, which is 1 on the Atmosphere node.

@export var world_environment: WorldEnvironment
@export var terrain: NoiseTerrain
@export var sun: DirectionalLight3D
@export var atmosphere: DemoAtmosphere

@export_group("Without the atmosphere")
## The painted sky's light on the clouds from above, from the ground below, and how strong both are. With the atmosphere on, the colours
## set in demo/sdf_clouds.tscn are used instead: those are for its much bluer light, and look brown without it.
@export_color_no_alpha var sky_light: Color = Color(0.8, 0.8, 0.9):
	set(value):
		sky_light = value
		_take_air()
@export_color_no_alpha var ground_light: Color = Color(0.85, 0.75, 0.7):
	set(value):
		ground_light = value
		_take_air()
@export_range(0.0, 10.0, 0.01, "or_greater") var light_strength: float = 2.4:
	set(value):
		light_strength = value
		_take_air()

static var _on: bool = false # Kept while the scene starts again.

var _driver: Node # A SunshineSDFDriver. Not named as a type here, as that would load the addon with the demo.
var _effect: CompositorEffect # A SunshineSDF, likewise.
var _light_settings: Resource # A SunshineSDFDirectionalLightSettings.
var _air_ambient: Array = [] # The sky light, ground light and strength set in the scene, for the atmosphere.
var _running: bool = false # _on, but only from when they are really drawn.


func _ready() -> void:
	terrain.origin_shifted.connect(func(_offset: Vector3) -> void: _follow_origin())
	atmosphere.changed.connect(_take_air)
	if _on:
		_on = false
		switch()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _running and is_instance_valid(_driver):
		_driver.free() # Turned off, it is in no scene that would free it.


func is_on() -> bool:
	return _on


func switch() -> void:
	if not DemoAtmosphere.has_compute_effects():
		return
	_on = not _on
	if not _on:
		_stop()
		return
	var drawn: bool = atmosphere.is_drawing()
	atmosphere.carried = true
	if drawn:
		await RenderingServer.frame_post_draw # It gives the sun its colour and the sky back while drawing.
	if _on and is_inside_tree() and not _running:
		_start()


func _start() -> void:
	_running = true
	if _driver == null:
		_driver = (load(SCENE) as PackedScene).instantiate()
		_effect = _driver.get("clouds_resource")
		_air_ambient = [_effect.get("ambient_color"), _effect.get("ground_color"), _effect.get("ambient_energy")]
	_follow_origin()
	_driver.set("world_environment", world_environment)
	add_child(_driver)
	_light_settings = _driver.call("add_directional_light", sun)
	_take_air()
	DemoAtmosphere.draw_with(world_environment, _effect)
	_effect.enabled = true


func _stop() -> void:
	if _running:
		_running = false
		_effect.enabled = false
		remove_child(_driver) # It gives the environment its sky back.
		sun.light_color = atmosphere.get_plain_light()
	atmosphere.carried = false


## Draws the atmosphere with the clouds if it is on, or leaves the painted sky, fog and sunlight as they are.
func _take_air() -> void:
	if not _running:
		return
	var air: bool = atmosphere.is_on()
	_effect.set("atmosphere_enabled", air)
	var ambient: Array = _air_ambient if air else [sky_light, ground_light, light_strength]
	_effect.set("ambient_color", ambient[0])
	_effect.set("ground_color", ambient[1])
	_effect.set("ambient_energy", ambient[2])
	_light_settings.set("drive_light_color", air) # Sunlight reddened by the air.
	_light_settings.set("color", atmosphere.sunlight if air else atmosphere.get_plain_light())
	if not air:
		sun.light_color = atmosphere.get_plain_light()
		return
	var look: Dictionary[String, Variant] = {
		"atmospheric_density": atmosphere.density, "mie_angstrom_beta": CLEAR_HAZE * maxf(atmosphere.haze, 1e-4), "mie_phase_g": atmosphere.glow_focus,
		"sun_angular_radius": deg_to_rad(atmosphere.disc_radius), "radiance_scale": atmosphere.brightness, "atmosphere_tint": atmosphere.tint}
	for setting: String in look:
		if _effect.get(setting) != look[setting]: # Only what has changed: the air's tables are worked out again for most of these.
			_effect.set(setting, look[setting])


## The clouds stay over the same land when the world is moved back to the middle.
func _follow_origin() -> void:
	if _driver != null:
		var origin: Vector2 = terrain.get_origin()
		_driver.set("origin_offset", Vector3(-origin.x, 0.0, -origin.y))
