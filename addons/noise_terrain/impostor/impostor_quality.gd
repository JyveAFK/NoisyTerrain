class_name ImpostorQuality
extends RefCounted
## How close an impostor looks to the real mesh: renders both (flat colours, as baked) from
## views that fall between the baked ones and compares them. "match" is the silhouette overlap
## (shared pixels / pixels either covers, 100% = identical outline); "colour_error" is the mean
## colour difference on shared pixels, in per cent.


static func measure(imp: TreeImpostor, mesh: Mesh, host: Node, layout: int, blend: bool, size := 160) -> Dictionary:
	var vp := SubViewport.new()
	vp.size = Vector2i(size, size)
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0) # Transparent black.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	vp.add_child(world_env)
	var source := MeshInstance3D.new()
	source.mesh = mesh
	source.layers = 1
	vp.add_child(source)
	var card := MeshInstance3D.new()
	card.mesh = imp.make_mesh(layout)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://addons/noise_terrain/impostor/impostor_lab_flat.gdshader")
	imp.apply(mat, layout, blend)
	card.material_override = mat
	card.layers = 2
	vp.add_child(card)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = imp.radius * 2.05
	cam.near = 0.01 * imp.radius
	cam.far = imp.radius * 5.0
	vp.add_child(cam)
	host.add_child(vp)
	cam.current = true
	var inter := 0
	var union := 0
	var colour_sum := 0.0
	for e in [4.0, 18.0, 35.0, 60.0]:
		for k in 3:
			var az: float = 0.37 + k * 2.1 + e * 0.05
			var el := deg_to_rad(e)
			var d := Vector3(cos(el) * cos(az), sin(el), cos(el) * sin(az))
			cam.look_at_from_position(imp.center + d * imp.radius * 2.5, imp.center, Vector3.UP)
			var shots := []
			for mask in [1, 2]:
				cam.cull_mask = mask
				vp.render_target_update_mode = SubViewport.UPDATE_ONCE
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				var img := vp.get_texture().get_image()
				img.convert(Image.FORMAT_RGBA8)
				shots.append(img.get_data())
			var a: PackedByteArray = shots[0]
			var b: PackedByteArray = shots[1]
			for i in range(0, a.size(), 4):
				var in_a := a[i + 3] > 127
				var in_b := b[i + 3] > 127
				if in_a or in_b:
					union += 1
				if in_a and in_b:
					inter += 1
					colour_sum += (absi(a[i] - b[i]) + absi(a[i + 1] - b[i + 1]) + absi(a[i + 2] - b[i + 2])) / 765.0
	vp.queue_free()
	return {
		"match": 100.0 * inter / maxf(union, 1.0),
		"colour_error": 100.0 * colour_sum / maxf(inter, 1.0),
	}
