extends SceneTree
## Compares impostors with and without Perlin noise in the bake (impostor_colour_noise, impostor_normal_noise) against the
## real tree, lit as in the terrain. Each tree gives a picture with a row for each height on screen, and prints how far each
## kind is from the real tree. Needs a display (it renders). Pictures go to user://shots.
## godot --path . -s tools/impostor_noise_shots.gd [-- --trees=0,2,/path/to/tree.glb --tile=128 --colour=0.35 --normal=0.6 --size=0.06 --shade=0]
## --shade=0 leaves out how trees shade themselves, which takes minutes to work out for models of 300,000 triangles.
## "error" is the mean difference from the real tree, and "detail" how strong the fine light and dark is (100% = as the real tree).

const HEIGHTS: Array[int] = [300, 100, 22] # Pixels. A 16 m tree is about 22 at 500 m, where cards take over by default.
const SHOWN: int = 330 # Pixels a side of each picture.
const VIEWS: Array[Vector2] = [Vector2(0.4, 6.0), Vector2(1.9, 14.0), Vector2(3.3, 25.0), Vector2(5.0, 9.0)] # Turn, degrees up.

var _options: Dictionary = {"trees": "0,2", "tile": "128", "colour": "0.35", "normal": "0.6", "size": "0.06", "shade": "1"}
var _port: SubViewport
var _camera: Camera3D
var _holder: MultiMeshInstance3D


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	for a: String in OS.get_cmdline_user_args():
		var parts: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		if parts.size() == 2:
			_options[parts[0]] = parts[1]
	DirAccess.make_dir_recursive_absolute("user://shots")
	_make_stage()
	for title: String in String(_options.trees).split(","):
		var source: Mesh = ImpostorTestTrees.preset(int(title)) if title.is_valid_int() else ImpostorTestTrees.load_tree(title)
		if source == null:
			print("can't load ", title)
			continue
		_cut_out_leaves(source)
		await _compare(source, ImpostorTestTrees.PRESETS[int(title)].to_snake_case().replace(" ", "_") if title.is_valid_int() else title.get_file().get_basename())
	print("shots in ", ProjectSettings.globalize_path("user://shots"))
	quit()


func _make_stage() -> void:
	_port = SubViewport.new()
	_port.own_world_3d = true
	_port.transparent_bg = true
	_port.msaa_3d = Viewport.MSAA_4X
	_port.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(_port)
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.8, 1.0)
	env.ambient_light_energy = 0.5
	var world: WorldEnvironment = WorldEnvironment.new()
	world.environment = env
	_port.add_child(world)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 50.0, 0.0)
	sun.light_energy = 1.3
	_port.add_child(sun)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_port.add_child(_camera)
	_holder = MultiMeshInstance3D.new()
	_port.add_child(_holder)


## Leaves that are see-through blend badly, in the terrain too, so they are cut out instead.
func _cut_out_leaves(source: Mesh) -> void:
	for i: int in source.get_surface_count():
		var material: BaseMaterial3D = source.surface_get_material(i) as BaseMaterial3D
		if material != null and material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			material.alpha_scissor_threshold = 0.5


func _bake(source: Mesh, shade: Array[PackedFloat32Array], colour: float, normal: float) -> TreeImpostor:
	var baker: TreeImpostorBaker = TreeImpostorBaker.new()
	baker.tile_size = int(_options.tile)
	baker.sun_shade = shade
	baker.colour_noise = colour
	baker.normal_noise = normal
	baker.noise_size = float(_options.size)
	var imp: TreeImpostor = await baker.bake(NoiseTerrain._bake_model(source), root)
	print("  baked with colour noise %.2f, normal noise %.2f in %.2f s" % [colour, normal, imp.bake_seconds])
	return imp


func _compare(source: Mesh, title: String) -> void:
	print(title)
	var terrain: NoiseTerrain = NoiseTerrain.new()
	var shade: Array[PackedFloat32Array] = []
	if _options.shade != "0":
		shade = terrain._find_sun_shade(source)
	var colour: float = float(_options.colour)
	var normal: float = float(_options.normal)
	var names: Array[String] = ["real tree", "plain", "colour noise", "normal noise", "both"]
	var meshes: Array[Mesh] = [terrain._prepare_tree_model(source, shade)]
	var materials: Array[ShaderMaterial] = terrain._tree_materials.duplicate()
	var first: TreeImpostor
	for amounts: Vector2 in [Vector2.ZERO, Vector2(colour, 0.0), Vector2(0.0, normal), Vector2(colour, normal)]:
		var imp: TreeImpostor = await _bake(source, shade, amounts.x, amounts.y)
		if first == null:
			first = imp
		var card: ShaderMaterial = ShaderMaterial.new()
		card.shader = load("res://addons/noise_terrain/shaders/tree_impostor.gdshader")
		imp.apply(card, TreeImpostor.Layout.BANDS, true)
		card.set_shader_parameter("model_fade_start", -2.0) # Cards at every distance.
		card.set_shader_parameter("model_fade_end", -1.0)
		var mesh: ArrayMesh = imp.make_mesh(TreeImpostor.Layout.BANDS)
		mesh.surface_set_material(0, card)
		meshes.append(mesh)
		materials.append(card)
	for m: ShaderMaterial in materials:
		m.set_shader_parameter("tree_variety", 0.0)
		m.set_shader_parameter("tree_sun", _sun_way())
		m.set_shader_parameter("tree_sun_shade_strength", terrain.tree_sun_shade_strength if not shade.is_empty() else 0.0)
	var sheet: Image = Image.create(SHOWN * meshes.size(), SHOWN * HEIGHTS.size(), false, Image.FORMAT_RGBA8)
	for row: int in HEIGHTS.size():
		var side: int = ceili(float(HEIGHTS[row]) * first.radius * 2.0 / first.height)
		var errors: PackedFloat32Array = [0.0, 0.0, 0.0, 0.0, 0.0]
		var details: PackedFloat32Array = [0.0, 0.0, 0.0, 0.0, 0.0]
		for v: int in VIEWS.size():
			var real: Image
			for i: int in meshes.size():
				var shot: Image = await _shoot(meshes[i], first, side, VIEWS[v])
				if i == 0:
					real = shot
				var found: Vector2 = _measure(real, shot)
				errors[i] += found.x / float(VIEWS.size())
				details[i] += found.y / float(VIEWS.size())
				if v == 0:
					_paste(sheet, shot, i, row)
		for i: int in range(1, meshes.size()):
			print("  %3d px  %-13s error %5.2f%%  detail %4.0f%%" % [HEIGHTS[row], names[i], errors[i], 100.0 * details[i] / maxf(details[0], 0.0001)])
	sheet.save_png("user://shots/noise_%s_%s.png" % [title, _options.tile])
	_holder.multimesh = null
	terrain.free()


func _sun_way() -> Vector3:
	return Basis.from_euler(Vector3(deg_to_rad(-40.0), deg_to_rad(50.0), 0.0)).z


func _shoot(mesh: Mesh, about: TreeImpostor, side: int, view: Vector2) -> Image:
	var many: MultiMesh = MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_custom_data = true
	many.use_colors = NoiseTerrain.is_compatibility_renderer()
	many.mesh = mesh
	many.instance_count = 1
	many.set_instance_transform(0, Transform3D.IDENTITY)
	if many.use_colors:
		many.set_instance_color(0, Color.WHITE)
	many.set_instance_custom_data(0, Color(0.0, 0.5, 0.0, 0.0))
	_holder.multimesh = many
	_port.size = Vector2i(side, side)
	_camera.size = about.radius * 2.0
	_camera.near = 0.01 * about.radius
	_camera.far = about.radius * 6.0
	var up: float = deg_to_rad(view.y)
	var way: Vector3 = Vector3(cos(up) * cos(view.x), sin(up), cos(up) * sin(view.x))
	_camera.look_at_from_position(about.center + way * about.radius * 3.0, about.center)
	_camera.current = true
	for i: int in 2:
		_port.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
	var image: Image = _port.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image


## x: mean difference from the real tree in per cent, where both cover. y: how much pixels differ from those next to them.
func _measure(real: Image, shot: Image) -> Vector2:
	var difference: float = 0.0
	var both: int = 0
	var fine: float = 0.0
	var pairs: int = 0
	for y: int in shot.get_height() - 1:
		for x: int in shot.get_width() - 1:
			var here: Color = shot.get_pixel(x, y)
			if here.a < 0.95:
				continue
			var there: Color = real.get_pixel(x, y)
			if there.a >= 0.95:
				difference += (absf(here.r - there.r) + absf(here.g - there.g) + absf(here.b - there.b)) / 3.0
				both += 1
			for beside: Color in [shot.get_pixel(x + 1, y), shot.get_pixel(x, y + 1)]:
				if beside.a >= 0.95:
					fine += absf(here.get_luminance() - beside.get_luminance())
					pairs += 1
	return Vector2(100.0 * difference / maxf(float(both), 1.0), 100.0 * fine / maxf(float(pairs), 1.0))


## Small ones are blown up without smoothing, so that their pixels can be seen.
func _paste(sheet: Image, shot: Image, column: int, row: int) -> void:
	var copy: Image = shot.duplicate() as Image
	copy.resize(SHOWN, SHOWN, Image.INTERPOLATE_LANCZOS if HEIGHTS[row] >= 200 else Image.INTERPOLATE_NEAREST)
	var place: Vector2i = Vector2i(column * SHOWN, row * SHOWN)
	sheet.fill_rect(Rect2i(place, Vector2i(SHOWN, SHOWN)), Color(0.42, 0.45, 0.48))
	sheet.blend_rect(copy, Rect2i(0, 0, SHOWN, SHOWN), place)
