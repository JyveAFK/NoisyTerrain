extends SceneTree
## Checks that small impostors keep the tree's colour and light up to their edges: a tree of one colour and with gaps is
## baked, and every smaller copy of its atlases has to give that colour, and normals of full length, wherever the card is drawn.
## Fails with an exit code. Needs a display (it renders).
## Run: godot --path . -s tools/impostor_mips_test.gd [--rendering-method gl_compatibility]

const COLOUR: Color = Color(0.3, 0.55, 0.2)

var _failures: int = 0


func _init() -> void:
	_run.call_deferred()


func _expect(good: bool, what: String) -> void:
	print("%s: %s" % ["ok" if good else "WRONG", what])
	if not good:
		_failures += 1


## Many small loose leaves, all facing up.
func _leaves() -> ArrayMesh:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = COLOUR
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 4
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(material)
	for i: int in 500:
		var middle: Vector3 = Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0.05, 0.95), rng.randf_range(-0.4, 0.4))
		for corner: int in 3:
			var turn: float = TAU * float(corner) / 3.0 + float(i)
			st.set_normal(Vector3.UP)
			st.add_vertex(middle + Vector3(cos(turn), 0.6 * sin(turn * 2.0), sin(turn)) * 0.05)
	return st.commit()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		print("WRONG: this test needs a display")
		quit(1)
		return
	var baker: TreeImpostorBaker = TreeImpostorBaker.new()
	baker.tile_size = 128
	var imp: TreeImpostor = await baker.bake(_leaves(), root)
	var colours: Image = imp.atlas.get_image()
	var normals: Image = imp.normal_atlas.get_image()
	_expect(colours.has_mipmaps() and normals.has_mipmaps(), "both atlases have smaller copies")
	var size: int = colours.get_width()
	var level: int = 0
	while size >= baker.views * 4: # Smaller ones have under four pixels to a view.
		var worst: float = 0.0
		var worst_normal: float = 0.0
		var edges: int = 0
		var here: Image = _level(colours, level, size)
		var normals_here: Image = _level(normals, level, size)
		for y: int in size:
			for x: int in size:
				var c: Color = here.get_pixel(x, y)
				if c.a < 0.5: # Not drawn.
					continue
				edges += int(c.a < 0.99)
				var light: Color = c.srgb_to_linear()
				var found: Color = Color(light.r / c.a, light.g / c.a, light.b / c.a).linear_to_srgb()
				worst = maxf(worst, maxf(absf(found.r - COLOUR.r), maxf(absf(found.g - COLOUR.g), absf(found.b - COLOUR.b))))
				var n: Color = normals_here.get_pixel(x, y).srgb_to_linear()
				# Seen from below, a leaf's normal is turned round, so x and z are what must stay at nothing.
				worst_normal = maxf(worst_normal, maxf(absf(n.r / c.a * 2.0 - 1.0), absf(n.b / c.a * 2.0 - 1.0)))
		_expect(edges > 0 and worst < 0.03 and worst_normal < 0.06, "copy %d (%d px, %d edge pixels): colour off by %.3f, normal by %.3f at most" % [
			level, size, edges, worst, worst_normal])
		level += 1
		size >>= 1
	print("impostor mips: %s" % ("all good" if _failures == 0 else "%d WRONG" % _failures))
	quit(1 if _failures > 0 else 0)


func _level(image: Image, level: int, size: int) -> Image:
	var bytes: int = size * size * 4
	var start: int = image.get_mipmap_offset(level)
	return Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, image.get_data().slice(start, start + bytes))
