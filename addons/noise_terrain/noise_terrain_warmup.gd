class_name NoiseTerrainWarmup
extends RefCounted
## Has materials drawn once before the world shows, for the Compatibility renderer (web and phones). That
## renderer makes a material's shader the first time it is drawn, and in a browser each one can freeze the page
## for up to a second. Here they are drawn one at a time on something tiny in front of the camera, so the page
## can show a frame in between.
##
## They are drawn in the scene itself, with its sun, because the shader also depends on the lights. Lamps that
## first come near the land later, during play, can still bring a new one.

const AHEAD: float = 8.0 ## Metres in front of the camera, and how big the thing is.
const SIZE: float = 0.1

var _things: Array[GeometryInstance3D] = []


## many: as drawn by a MultiMesh, which takes a shader of its own; coloured: with a colour for each instance.
func add(material: Material, shadows: bool = true, many: bool = false, coloured: bool = false) -> void:
	if material == null:
		return
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3.ONE * SIZE
	var thing: GeometryInstance3D
	if many:
		var multi: MultiMesh = MultiMesh.new()
		multi.transform_format = MultiMesh.TRANSFORM_3D
		multi.use_colors = coloured
		multi.use_custom_data = true
		multi.mesh = box
		multi.instance_count = 1
		multi.set_instance_transform(0, Transform3D.IDENTITY)
		if coloured:
			multi.set_instance_color(0, Color.WHITE)
		thing = MultiMeshInstance3D.new()
		(thing as MultiMeshInstance3D).multimesh = multi
	else:
		thing = MeshInstance3D.new()
		(thing as MeshInstance3D).mesh = box
	thing.material_override = material
	thing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_things.append(thing)


## Draws them, one a frame. Does nothing without a camera: then there is nothing to draw with yet.
func run(host: Node3D) -> void:
	var started: int = Time.get_ticks_msec()
	var camera: Camera3D = host.get_viewport().get_camera_3d()
	var drawn: int = 0
	for thing: GeometryInstance3D in _things:
		if not is_instance_valid(camera) or not camera.is_inside_tree():
			thing.free()
			continue
		host.add_child(thing)
		thing.global_position = camera.global_position - camera.global_basis.z.normalized() * AHEAD
		await RenderingServer.frame_post_draw
		thing.queue_free()
		drawn += 1
	print("[NoiseTerrain] shaders: %d of %d materials drawn once, in %.2f s" % [drawn, _things.size(), float(Time.get_ticks_msec() - started) / 1000.0])
	_things.clear()
