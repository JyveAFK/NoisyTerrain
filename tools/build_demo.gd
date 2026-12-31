extends SceneTree
## Rebuilds demo/terrain_settings.tres and demo/demo.tscn. Changes made to them by hand are lost, except the look of the
## Atmosphere, SdfClouds and WebClouds nodes, which is carried over.
## Run: godot --headless -s tools/build_demo.gd


func _init() -> void:
	var settings: NoiseTerrainSettings = NoiseTerrainSettings.new()
	settings.ensure_defaults()

	# A drop-in cell: one cell replaced by its own unique noise (a field of rock spires).
	var special: FastNoiseLite = FastNoiseLite.new()
	special.noise_type = FastNoiseLite.TYPE_CELLULAR
	special.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_DIV
	special.frequency = 0.02
	special.seed = 7
	var texture: NoiseTexture2D = NoiseTexture2D.new()
	texture.width = 256
	texture.height = 256
	texture.noise = special
	var override: NoiseTerrainCellOverride = NoiseTerrainCellOverride.new()
	override.cell = Vector2i(0, -1)
	override.height_map = texture
	override.base_height = 40.0
	override.height_scale = 700.0
	override.blend_margin = 0.25
	settings.overrides = [override]
	print("save settings: ", ResourceSaver.save(settings, "res://demo/terrain_settings.tres"))
	settings = load("res://demo/terrain_settings.tres")

	var root: Node3D = Node3D.new()
	root.name = "Demo"

	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.name = "NoiseTerrain"
	terrain.settings = settings
	root.add_child(terrain)

	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-38.0, -35.0, 0.0)
	sun.light_energy = 1.3
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 300.0 # Further out the ground is darkened under trees instead.
	root.add_child(sun)

	# The environment lives in the scene, so it can be edited in the inspector like any other.
	var sky_material: ShaderMaterial = ShaderMaterial.new()
	sky_material.shader = load("res://addons/noise_terrain/shaders/sky_clouds.gdshader")
	var sky_resource: Sky = Sky.new()
	sky_resource.sky_material = sky_material
	sky_resource.radiance_size = Sky.RADIANCE_SIZE_64
	sky_resource.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky_resource
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.74, 0.83, 0.92)
	env.fog_density = 0.000035
	env.fog_sun_scatter = 0.15
	env.fog_sky_affect = 0.0
	var world: WorldEnvironment = WorldEnvironment.new()
	world.name = "WorldEnvironment"
	world.environment = env
	root.add_child(world)

	var sky: NoiseTerrainSky = NoiseTerrainSky.new()
	sky.name = "NoiseTerrainSky"
	root.add_child(sky)
	sky.terrain = terrain
	sky.sun = sun
	sky.world_environment = world

	var camera: Camera3D = Camera3D.new()
	camera.name = "FlyCamera"
	camera.set_script(load("res://demo/fly_camera.gd"))
	camera.position = Vector3(600.0, 420.0, 1500.0)
	camera.rotation_degrees = Vector3(-12.0, 15.0, 0.0)
	camera.near = 0.5
	camera.far = 80000.0
	camera.fov = 65.0
	root.add_child(camera)
	camera.terrain = terrain
	camera.current = true

	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = "HUD"
	root.add_child(layer)
	var label: Label = Label.new()
	label.name = "Info"
	label.set_script(load("res://demo/hud.gd"))
	label.position = Vector2(12.0, 8.0)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
	layer.add_child(label)
	label.terrain = terrain
	label.camera = camera
	label.detail = load("res://demo/terrain_surfaces.tres") # Off until T is pressed.

	# Buttons for touch screens, under the thumbs.
	var touch: Control = Control.new()
	touch.name = "Touch"
	touch.set_script(load("res://demo/touch_controls.gd"))
	layer.add_child(touch)
	touch.camera = camera
	touch.hud = label

	var about: CanvasLayer = CanvasLayer.new()
	about.name = "About"
	about.set_script(load("res://demo/about_page.gd"))
	root.add_child(about)
	about.camera = camera
	label.about = about
	touch.about = about

	var atmosphere: Node = Node.new()
	atmosphere.name = "Atmosphere"
	atmosphere.set_script(load("res://demo/atmosphere.gd")) # Off until H is pressed.
	root.add_child(atmosphere)
	_keep_look(atmosphere)
	atmosphere.world_environment = world
	atmosphere.sky = sky
	atmosphere.sun = sun
	label.atmosphere = atmosphere

	var clouds: Node = Node.new()
	clouds.name = "SdfClouds"
	clouds.set_script(load("res://demo/sdf_clouds.gd")) # Off until V is pressed. Their look is in demo/sdf_clouds.tscn.
	root.add_child(clouds)
	_keep_look(clouds)
	clouds.world_environment = world
	clouds.terrain = terrain
	clouds.sun = sun
	clouds.atmosphere = atmosphere
	label.clouds = clouds

	var web_clouds: Node = Node.new()
	web_clouds.name = "WebClouds"
	web_clouds.set_script(load("res://demo/web_clouds.gd")) # Off until B is pressed. Their look is in demo/web_clouds.tscn.
	root.add_child(web_clouds)
	_keep_look(web_clouds)
	web_clouds.terrain = terrain
	web_clouds.sun = sun
	web_clouds.atmosphere = atmosphere
	label.web_clouds = web_clouds

	var water: NoisyWater = NoisyWater.new()
	water.name = "NoisyWater"
	water.apply_preset(NoisyWater.Preset.LAKE)
	root.add_child(water)
	water.terrain = terrain
	label.water = water

	var cover: CanvasLayer = CanvasLayer.new()
	cover.name = "LoadingCover"
	cover.set_script(load("res://demo/loading_cover.gd"))
	root.add_child(cover)
	cover.terrain = terrain
	cover.camera = camera

	for node: Node in [terrain, sun, world, sky, camera, layer, label, touch, about, atmosphere, clouds, web_clouds, water, cover]:
		node.owner = root
	var scene: PackedScene = PackedScene.new()
	print("pack: ", scene.pack(root))
	print("save scene: ", ResourceSaver.save(scene, "res://demo/demo.tscn"))
	quit()


## Copies what was set by hand on the same node of the scene as it is now.
func _keep_look(node: Node) -> void:
	var packed: PackedScene = load("res://demo/demo.tscn") as PackedScene
	if packed == null:
		return
	var before: Node = packed.instantiate()
	var was: Node = before.get_node_or_null(NodePath(node.name))
	if was != null:
		for property: Dictionary in was.get_property_list():
			var usage: int = property["usage"]
			if usage & PROPERTY_USAGE_SCRIPT_VARIABLE and usage & PROPERTY_USAGE_STORAGE and property["type"] != TYPE_OBJECT:
				node.set(property["name"], was.get(property["name"]))
	before.free()
