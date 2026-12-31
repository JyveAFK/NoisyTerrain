class_name DemoAtmosphere
extends Node
## Turns the Sunshine atmosphere (addons/SunshineAtmosphere) on and off in the demo, with H: a sky, sun and distance haze worked out
## from the air, in place of the painted sky and the fog. Forward+ only.
##
## It draws its own sky over the cloud ceiling, so while it is on the clouds go, and their shadows with them.
## The look is set here, and can be changed while it is on. The time of day is the angle of the Sun node.

@export var world_environment: WorldEnvironment
@export var sky: NoiseTerrainSky
@export var sun: DirectionalLight3D

@export_group("Air")
## How thick the air is. 1 is Earth's; more makes distances look bigger and sunsets redder.
@export_range(0.01, 10.0, 0.01, "or_greater") var density: float = 3.0:
	set(value):
		density = value
		_apply_look()
## How hazy the air is. 1 is a clear day.
@export_range(0.0, 20.0, 0.01, "or_greater") var haze: float = 1.0:
	set(value):
		haze = value
		_apply_look()
## How tightly the haze's glow gathers round the sun.
@export_range(0.0, 0.99, 0.01) var glow_focus: float = 0.93:
	set(value):
		glow_focus = value
		_apply_look()
## How bright the sky, the sun's disc and the haze are together. The land is lit by the Sun node's own energy.
@export_range(0.0, 10.0, 0.01, "or_greater") var brightness: float = 1.0:
	set(value):
		brightness = value
		_apply_look()
## Colours the sky and the haze, but not the sunlight.
@export_color_no_alpha var tint: Color = Color.WHITE:
	set(value):
		tint = value
		_apply_look()

@export_group("Sun")
## The sunlight's colour before it goes through the air, which reddens it. Used instead of the Sun node's own colour.
@export_color_no_alpha var sunlight: Color = Color(1.0, 0.96, 0.9):
	set(value):
		sunlight = value
		_apply_look()
## The radius of the sun's disc. The real sun's is 0.27 degrees.
@export_range(0.05, 5.0, 0.01, "suffix:°") var disc_radius: float = 0.9:
	set(value):
		disc_radius = value
		_apply_look()

static var _on: bool = false # Kept while the scene starts again.

var _effect: SunshineAtmosphere
var _fog: bool = false # As they were before it was turned on.
var _clouds: bool = false
var _light: Color = Color.WHITE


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


## Adds an effect to those the camera draws with, unless it is there already.
static func draw_with(world: WorldEnvironment, effect: CompositorEffect) -> void:
	if world.compositor == null:
		world.compositor = Compositor.new()
	var effects: Array[CompositorEffect] = world.compositor.compositor_effects
	if not effects.has(effect):
		effects.append(effect)
		world.compositor.compositor_effects = effects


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
			draw_with(world_environment, _effect)
		_fog = environment.fog_enabled
		_clouds = sky.clouds_enabled
		_light = sun.light_color
		environment.fog_enabled = false # The haze takes its place.
		sky.clouds_enabled = false
		_apply_look()
	else:
		environment.fog_enabled = _fog
		sky.clouds_enabled = _clouds
		_effect.colSunlight = _light # It gives the light this colour as it stops.
	_effect.enabled = _on


func _apply_look() -> void:
	if _effect == null or not _on:
		return
	# Only what has changed: the air's tables are worked out again each time one of the first four is set.
	if _effect.fltDensity != density:
		_effect.fltDensity = density
	if _effect.fltHaze != haze:
		_effect.fltHaze = haze
	if _effect.fltGlowFocus != glow_focus:
		_effect.fltGlowFocus = glow_focus
	if _effect.fltSunRadius != disc_radius:
		_effect.fltSunRadius = disc_radius
	_effect.fltBrightness = brightness
	_effect.colTint = tint
	_effect.colSunlight = sunlight
