class_name ImpostorForest
extends Node3D
## A test forest of impostor trees on flat ground, for the impostor lab and tools/impostor_bench.gd.
## Draws every tree three ways from one MultiMesh: lit (visual layer 1), an overdraw counter
## (layer 2, only seen by the counting camera) and a wireframe of the cards (layer 1, optional).
## count_fragments() renders the counter from a camera and adds up the fragments.

const _LAB := "res://addons/noise_terrain/impostor/"
const COUNT_LAYER := 2

var impostor: TreeImpostor
var layout := TreeImpostor.Layout.BANDS
var blend := true
var radius := 100.0
var interior_count := 0
var tree_count := 0

var _multi: MultiMesh
var _lit: MultiMeshInstance3D
var _count: MultiMeshInstance3D
var _wire: MultiMeshInstance3D
var _ground: MeshInstance3D
var _mat_lit := ShaderMaterial.new()
var _mat_count := ShaderMaterial.new()
var _mat_wire := ShaderMaterial.new()
var _counter: SubViewport
var _counter_cam: Camera3D


func _init() -> void:
	_mat_lit.shader = load(_LAB + "impostor_lab.gdshader")
	_mat_count.shader = load(_LAB + "impostor_lab_overdraw.gdshader")
	_mat_wire.shader = load(_LAB + "impostor_lab_wire.gdshader")
	_multi = MultiMesh.new()
	_multi.transform_format = MultiMesh.TRANSFORM_3D
	_multi.use_custom_data = true
	_lit = MultiMeshInstance3D.new()
	_count = MultiMeshInstance3D.new()
	_wire = MultiMeshInstance3D.new()
	for mi in [_lit, _count, _wire]:
		mi.multimesh = _multi
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	_lit.material_override = _mat_lit
	_count.material_override = _mat_count
	_count.layers = 1 << (COUNT_LAYER - 1)
	_wire.material_override = _mat_wire
	_wire.visible = false
	_ground = MeshInstance3D.new()
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.2, 0.24, 0.12)
	ground_mat.roughness = 1.0
	var plane := PlaneMesh.new()
	plane.material = ground_mat
	_ground.mesh = plane
	add_child(_ground)


func _ready() -> void:
	_counter = SubViewport.new()
	_counter.use_hdr_2d = true
	_counter.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_counter.world_3d = get_world_3d()
	_counter_cam = Camera3D.new()
	_counter_cam.cull_mask = 1 << (COUNT_LAYER - 1)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_counter_cam.environment = env
	_counter.add_child(_counter_cam)
	add_child(_counter)
	_counter_cam.current = true


## Plants count trees about spacing metres apart in a disc. Trees further than margin inside the
## edge are "interior" (INSTANCE_CUSTOM.x = 1) for the lower-band drop test.
func plant(count: int, spacing: float, tree_height: float, margin: float, seed_value := 1) -> void:
	tree_count = count
	radius = sqrt(count * spacing * spacing / PI)
	(_ground.mesh as PlaneMesh).size = Vector2.ONE * radius * 3.0
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	_multi.instance_count = 0
	_multi.instance_count = count
	interior_count = 0
	# Jittered sunflower spiral: even cover, no grid lines.
	for i in count:
		var r := radius * sqrt((i + 0.5) / count)
		var a := i * 2.39996323
		var pos := Vector3(cos(a) * r, 0.0, sin(a) * r)
		pos += Vector3(rng.randf_range(-0.35, 0.35), 0.0, rng.randf_range(-0.35, 0.35)) * spacing
		var size := tree_height * rng.randf_range(0.75, 1.25)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * size)
		_multi.set_instance_transform(i, Transform3D(basis, pos))
		var inside := pos.length() < radius - margin
		if inside:
			interior_count += 1
		_multi.set_instance_custom_data(i, Color(1.0 if inside else 0.0, rng.randf(), 0.0, 0.0))


func use(imp: TreeImpostor, which: int, blend_views: bool) -> void:
	impostor = imp
	layout = which
	blend = blend_views
	_multi.mesh = imp.make_mesh(which)
	for m in [_mat_lit, _mat_count, _mat_wire]:
		imp.apply(m, which, blend_views)


func set_drop(bands: int, distance: float) -> void:
	for m in [_mat_lit, _mat_count, _mat_wire]:
		m.set_shader_parameter("drop_bands", bands)
		m.set_shader_parameter("drop_distance", distance)


func show_wire(on: bool) -> void:
	_wire.visible = on


func counter_texture() -> ViewportTexture:
	return _counter.get_texture()


## Keeps the counter's camera on the given camera; call every frame while showing the heat map.
func follow(camera: Camera3D, size: Vector2i, live: bool) -> void:
	_counter.size = size
	_counter_cam.global_transform = camera.global_transform
	_counter_cam.fov = camera.fov
	_counter_cam.near = camera.near
	_counter_cam.far = camera.far
	_counter.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live else SubViewport.UPDATE_DISABLED


## Renders the counter once from the camera: fragments the GPU ran for the trees, fragments that
## landed on the tree itself, screen pixels touched, and screen pixels in all.
func count_fragments(camera: Camera3D, size: Vector2i) -> Dictionary:
	follow(camera, size, false)
	_counter.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := _counter.get_texture().get_image()
	img.convert(Image.FORMAT_RGBAF)
	var f := img.get_data().to_float32_array()
	var run := 0.0
	var useful := 0.0
	var touched := 0
	for i in range(0, f.size(), 4):
		var r := f[i]
		if r > 0.0:
			run += r
			useful += f[i + 1]
			touched += 1
	return {"fragments": run * 64.0, "covering": useful * 64.0, "touched": touched, "pixels": size.x * size.y}
