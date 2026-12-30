class_name DemoAtmosphere
extends Node
## Turns the Sunshine atmosphere (addons/SunshineAtmosphere) on and off in the demo, with H: a sky, sun and distance haze worked out
## from the air, in place of the painted sky and the fog. Forward+ only.
##
## It draws its own sky over the cloud ceiling, so while it is on the clouds go, and their shadows with them.

@export var world_environment: WorldEnvironment
@export var sky: NoiseTerrainSky
@export var sun: DirectionalLight3D

static var _on: bool = false # Kept while the scene starts again.

var _effect: SunshineAtmosphere
var _fog: bool = false # As they were before it was turned on.
var _clouds: bool = false


func _ready() -> void:
	if _on:
		_on = false
		switch()


## The scene's Environment is kept when the scene starts again, so it is left as it was found.
func _exit_tree() -> void:
	if _on:
		world_environment.environment.fog_enabled = _fog


static func is_possible() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"


func is_on() -> bool:
	return _on


func switch() -> void:
	if not is_possible():
		return
	_on = not _on
	var environment: Environment = world_environment.environment
	if _on:
		if _effect == null:
			_effect = SunshineAtmosphere.new()
			_effect.colSunlight = sun.light_color # It colours the light itself, and gives this back when it is turned off.
			var compositor: Compositor = Compositor.new()
			compositor.compositor_effects = [_effect]
			world_environment.compositor = compositor
		_fog = environment.fog_enabled
		_clouds = sky.clouds_enabled
		environment.fog_enabled = false # The haze takes its place.
		sky.clouds_enabled = false
	else:
		environment.fog_enabled = _fog
		sky.clouds_enabled = _clouds
	_effect.enabled = _on
