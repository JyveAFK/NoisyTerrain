class_name TreeImpostorBaker
extends RefCounted
## Bakes a TreeImpostor from a mesh: renders it from views x views directions over the upper
## hemisphere (hemi-octahedral layout, as in UE's ImpostorBaker and Amplify Impostors) into one
## atlas, then fits four card layouts to every view's silhouette:
##   full quad   - the whole tile, the classic single card;
##   tight quad  - one quad cut to the silhouette's box;
##   bands       - `slices` stacked quads, each as wide as the silhouette in its rows;
##   triangles   - `triangles` triangles (1 or more), each fitted to a run of rows.
## The fits are per view, because the silhouette changes as the tree turns. Needs a display
## (it renders); call with await from a node in the scene tree.

signal progress(stage: String, done: int, total: int)

## Views along each side of the atlas: views x views directions over the hemisphere.
var views: int = 8
## Pixels per view.
var tile_size: int = 256
var slices: int = 8
var triangles: int = 4
## Bands with nothing in them get zero width (a free, never-drawn triangle) instead of the
## tree's full width.
var collapse_empty: bool = true
## Fit each view's layout around its neighbours' silhouettes too, so blending the three
## nearest views never shows past the card's edge. Needed when the shader blends.
var blend_padding: bool = true
## Extra margin around the fits, in atlas pixels.
var pad_px: float = 1.5
## Lighting for the bake: flat white ambient (plain colours, lit in the scene) as NoiseTerrain's
## card bake does.
var flat_light: bool = true
## Also bake a normal atlas (the tree's surface normal for every view), so the impostor is lit
## leaf by leaf like the model instead of as one flat card. Doubles the atlas memory.
var bake_normals: bool = true
## The numbers of TreeSunShade for this mesh. Given these, an atlas of them is baked too, so that the
## impostor's crown shades itself like the model's.
var sun_shade: Array[PackedFloat32Array] = []

## Milliseconds a frame for fitting the layouts, so that baking does not freeze the picture (or a web page).
## 0 = all at once.
var work_per_frame: float = 10.0

var _normal_image: Image
var _sun_image: Image
var _tree: SceneTree
var _work_from: int = 0 # When this frame's share of the work began, in microseconds.


func bake(mesh: Mesh, host: Node) -> TreeImpostor:
	var started: int = Time.get_ticks_msec()
	_tree = host.get_tree()
	var imp: TreeImpostor = TreeImpostor.new()
	imp.views = views
	imp.tile_size = tile_size
	imp.slices = slices
	imp.triangles = triangles
	var aabb: AABB = mesh.get_aabb()
	imp.center = aabb.get_center()
	imp.height = maxf(aabb.size.y, 0.001)
	imp.radius = _radius(mesh, imp.center) * 1.02
	var image: Image = await _render_atlas(mesh, host, imp)
	if image == null:
		return null
	progress.emit("fitting layouts", 0, 1)
	await _next_frame()
	var rows: Dictionary = await _silhouettes(image, imp)
	await _fit_layouts(rows, imp)
	await _next_frame()
	imp.atlas = ImageTexture.create_from_image(await _add_mipmaps(image, host))
	if _normal_image != null:
		imp.normal_atlas = ImageTexture.create_from_image(await _add_mipmaps(_normal_image, host))
		_normal_image = null
	if _sun_image != null:
		imp.sun_atlas = ImageTexture.create_from_image(await _add_mipmaps(_sun_image, host))
		_sun_image = null
	imp.bake_seconds = float(Time.get_ticks_msec() - started) / 1000.0
	progress.emit("done", 1, 1)
	return imp


## Waits for the next frame once this one has had its share of the work.
func _rest() -> void:
	if work_per_frame > 0.0 and float(Time.get_ticks_usec() - _work_from) > work_per_frame * 1000.0:
		await _next_frame()


func _next_frame() -> void:
	if work_per_frame > 0.0:
		await _tree.process_frame
	_work_from = Time.get_ticks_usec()


static func _radius(mesh: Mesh, center: Vector3) -> float:
	var r: float = 0.0
	for s: int in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(s)
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			r = maxf(r, v.distance_to(center))
	return maxf(r, 0.01)


static func oct_decode(uv: Vector2) -> Vector3:
	var p: Vector2 = uv * 2.0 - Vector2.ONE
	var x: float = (p.x + p.y) * 0.5
	var z: float = (p.x - p.y) * 0.5
	return Vector3(x, 1.0 - absf(x) - absf(z), z).normalized()


static func view_up(d: Vector3) -> Vector3:
	return Vector3(0.0, 0.0, -1.0) if absf(d.y) > 0.999 else Vector3.UP


func _render_atlas(mesh: Mesh, host: Node, imp: TreeImpostor) -> Image:
	var g: int = views
	var t: int = tile_size
	var world: World3D = World3D.new()
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0) # Clear to black: the atlas is premultiplied, so mips stay true.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	world.environment = env
	var holder: Node = Node.new()
	holder.name = "ImpostorBake"
	host.add_child(holder)
	var ports: Array[SubViewport] = []
	var cameras: Array[Camera3D] = []
	for i: int in g:
		var vp: SubViewport = SubViewport.new()
		vp.size = Vector2i(t, t)
		vp.world_3d = world
		vp.transparent_bg = true
		vp.msaa_3d = Viewport.MSAA_4X
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var cam: Camera3D = Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = imp.radius * 2.0
		cam.near = 0.01 * imp.radius
		cam.far = imp.radius * 4.0
		vp.add_child(cam)
		holder.add_child(vp)
		cam.current = true
		ports.append(vp)
		cameras.append(cam)
	var model: MeshInstance3D = MeshInstance3D.new()
	model.mesh = mesh
	if not flat_light:
		var sun: DirectionalLight3D = DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-50.0, 30.0, 0.0)
		ports[0].add_child(sun)
		env.ambient_light_energy = 0.5
	ports[0].add_child(model)
	var image: Image = await _render_views(ports, cameras, imp, "rendering views")
	if image != null and bake_normals:
		_set_pass_materials(model, mesh, "impostor_normal_bake")
		_normal_image = await _render_views(ports, cameras, imp, "rendering normals")
	if image != null and not sun_shade.is_empty():
		model.mesh = TreeSunShade.add_to(mesh, sun_shade)
		_set_pass_materials(model, mesh, "impostor_sun_bake")
		_sun_image = await _render_views(ports, cameras, imp, "rendering shade")
	holder.queue_free()
	return image


## Every view into one atlas, a row of views at a time (one viewport per column).
func _render_views(ports: Array[SubViewport], cameras: Array[Camera3D], imp: TreeImpostor, stage: String) -> Image:
	var g: int = views
	var t: int = tile_size
	var image: Image = Image.create(g * t, g * t, false, Image.FORMAT_RGBA8)
	for j: int in g:
		progress.emit(stage, j * g, g * g)
		for i: int in g:
			var d: Vector3 = oct_decode(Vector2((i + 0.5) / g, (j + 0.5) / g))
			cameras[i].look_at_from_position(imp.center + d * imp.radius * 2.0, imp.center, view_up(d))
			ports[i].render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		for i: int in g:
			var tile: Image = ports[i].get_texture().get_image()
			if tile == null or tile.is_empty():
				ports[0].get_parent().queue_free()
				push_warning("TreeImpostorBaker: render failed (no display?)")
				return null
			tile.convert(Image.FORMAT_RGBA8)
			image.blit_rect(tile, Rect2i(0, 0, t, t), Vector2i(i * t, j * t))
	return image


## The atlas with its smaller copies. Image.generate_mipmaps() averages sRGB values, which gives small impostors dark
## rims, so these are drawn with impostor_mips.gdshader. In Compatibility the atlas itself is drawn again too, because its
## smoothed edges are too dark as well.
func _add_mipmaps(image: Image, host: Node) -> Image:
	var compatibility: bool = NoiseTerrain.is_compatibility_renderer()
	var atlas: ImageTexture = ImageTexture.create_from_image(image)
	var holder: Node = Node.new()
	holder.name = "ImpostorMipmaps"
	host.add_child(holder)
	var ports: Array[SubViewport] = []
	var level: int = 0 if compatibility else 1
	while level == 0 or mini(image.get_width(), image.get_height()) >> level >= 4:
		var size: Vector2i = Vector2i(image.get_width() >> level, image.get_height() >> level)
		var port: SubViewport = SubViewport.new()
		port.size = size
		port.disable_3d = true
		port.transparent_bg = true
		port.render_target_update_mode = SubViewport.UPDATE_ONCE
		var material: ShaderMaterial = ShaderMaterial.new()
		material.shader = load("res://addons/noise_terrain/impostor/impostor_mips.gdshader")
		material.set_shader_parameter("atlas", atlas)
		material.set_shader_parameter("size_here", Vector2(size))
		material.set_shader_parameter("reads", 1 << level)
		material.set_shader_parameter("blended_as_srgb", compatibility)
		var sheet: ColorRect = ColorRect.new()
		sheet.size = Vector2(size)
		sheet.material = material
		port.add_child(sheet)
		holder.add_child(port)
		ports.append(port)
		level += 1
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var data: PackedByteArray = PackedByteArray()
	if not compatibility:
		data = image.get_data()
	for i: int in ports.size():
		var copy: Image = ports[i].get_texture().get_image()
		copy.convert(Image.FORMAT_RGBA8)
		if i == ports.size() - 1:
			copy.generate_mipmaps() # The last few, of a pixel or two, mix all the views anyway.
		data.append_array(copy.get_data())
	holder.queue_free()
	return Image.create_from_data(image.get_width(), image.get_height(), true, Image.FORMAT_RGBA8, data)


## Swaps every surface to the shaders of another pass, keeping its face culling and any alpha cut-out.
static func _set_pass_materials(model: MeshInstance3D, mesh: Mesh, shaders: String) -> void:
	var back: Shader = load("res://addons/noise_terrain/impostor/%s_back.gdshader" % shaders)
	var both: Shader = load("res://addons/noise_terrain/impostor/%s_disabled.gdshader" % shaders)
	for s: int in mesh.get_surface_count():
		var src: Material = mesh.surface_get_material(s)
		var m: ShaderMaterial = ShaderMaterial.new()
		m.shader = back
		if src is BaseMaterial3D:
			var b: BaseMaterial3D = src as BaseMaterial3D
			if b.cull_mode == BaseMaterial3D.CULL_DISABLED:
				m.shader = both
			if b.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR and b.albedo_texture != null:
				m.set_shader_parameter("albedo_texture", b.albedo_texture)
				m.set_shader_parameter("alpha_cut", b.alpha_scissor_threshold)
		model.set_surface_override_material(s, m)


## Each view's silhouette at a reduced size A: per row, the first and last column the tree
## touches (-1 if none). Also fills imp.opaque.
func _silhouettes(image: Image, imp: TreeImpostor) -> Dictionary:
	var g: int = views
	@warning_ignore("integer_division")
	var a: int = mini(tile_size, maxi(16, 1024 / g))
	var small: Image = image.duplicate() as Image
	if a != tile_size:
		small.resize(g * a, g * a, Image.INTERPOLATE_TRILINEAR)
	var data: PackedByteArray = small.get_data()
	var w: int = g * a
	var mins: Array = []
	var maxs: Array = []
	imp.opaque = PackedFloat32Array()
	imp.opaque.resize(g * g)
	for j: int in g:
		for i: int in g:
			await _rest()
			var mn: PackedInt32Array = PackedInt32Array()
			var mx: PackedInt32Array = PackedInt32Array()
			mn.resize(a)
			mx.resize(a)
			var solid: int = 0
			for r: int in a:
				var row_first: int = -1
				var row_last: int = -1
				var idx: int = ((j * a + r) * w + i * a) * 4 + 3
				for x: int in a:
					var al: int = data[idx + x * 4]
					if al > 12:
						if row_first < 0:
							row_first = x
						row_last = x
						if al > 127:
							solid += 1
				mn[r] = row_first
				mx[r] = row_last
			mins.append(mn)
			maxs.append(mx)
			imp.opaque[j * g + i] = float(solid) / float(a * a)
	return {"a": a, "min": mins, "max": maxs}


func _fit_layouts(rows: Dictionary, imp: TreeImpostor) -> void:
	var g: int = views
	var a: int = rows.a
	var pad: float = pad_px / float(tile_size)
	var full_frames: Array = []
	var tight_frames: Array = []
	var band_frames: Array = []
	var tri_frames: Array = []
	for j: int in g:
		progress.emit("fitting layouts", j * g, g * g)
		for i: int in g:
			await _rest()
			var mn: PackedInt32Array = PackedInt32Array()
			var mx: PackedInt32Array = PackedInt32Array()
			mn.resize(a)
			mx.resize(a)
			mn.fill(-1)
			mx.fill(-1)
			var reach: int = 1 if blend_padding else 0
			for nj: int in range(maxi(j - reach, 0), mini(j + reach, g - 1) + 1):
				for ni: int in range(maxi(i - reach, 0), mini(i + reach, g - 1) + 1):
					var fmn: PackedInt32Array = rows.min[nj * g + ni]
					var fmx: PackedInt32Array = rows.max[nj * g + ni]
					for r: int in a:
						if fmn[r] >= 0:
							mn[r] = fmn[r] if mn[r] < 0 else mini(mn[r], fmn[r])
							mx[r] = maxi(mx[r], fmx[r])
			full_frames.append(PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]))
			tight_frames.append(_fit_bands(mn, mx, a, 1, pad))
			band_frames.append(_fit_bands(mn, mx, a, slices, pad))
			tri_frames.append(_fit_triangles(mn, mx, a, triangles, pad))
	imp.layouts = [
		_pack("Full quad", 1, 4, full_frames),
		_pack("Tight quad", 1, 4, tight_frames),
		_pack("%d bands" % slices, slices, 4, band_frames),
		_pack("%d triangle%s" % [triangles, "" if triangles == 1 else "s"], triangles, 3, tri_frames),
	]


func _pack(label: String, slots: int, corners: int, frames: Array) -> Dictionary:
	var img: Image = Image.create(slots * 2, frames.size(), false, Image.FORMAT_RGBAF)
	for f: int in frames.size():
		var cs: PackedVector2Array = frames[f]
		for s: int in slots:
			img.set_pixel(s * 2, f, Color(cs[s * 4].x, cs[s * 4].y, cs[s * 4 + 1].x, cs[s * 4 + 1].y))
			img.set_pixel(s * 2 + 1, f, Color(cs[s * 4 + 2].x, cs[s * 4 + 2].y, cs[s * 4 + 3].x, cs[s * 4 + 3].y))
	return {"name": label, "slots": slots, "corners": corners, "frames": frames, "texture": ImageTexture.create_from_image(img)}


static func _row_range(mn: PackedInt32Array) -> Vector2i:
	var top: int = -1
	var bottom: int = -1
	for r: int in mn.size():
		if mn[r] >= 0:
			if top < 0:
				top = r
			bottom = r
	return Vector2i(top, bottom)


## n stacked quads from the bottom of the silhouette to its top (slot 0 = bottom).
func _fit_bands(mn: PackedInt32Array, mx: PackedInt32Array, a: int, n: int, pad: float) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	var span: Vector2i = _row_range(mn)
	if span.x < 0:
		for k: int in n * 4:
			out.append(Vector2(0.5, 0.5))
		return out
	var all_lo: int = a
	var all_hi: int = -1
	for r: int in range(span.x, span.y + 1):
		if mn[r] >= 0:
			all_lo = mini(all_lo, mn[r])
			all_hi = maxi(all_hi, mx[r])
	var vb: float = 1.0 - float(span.y + 1) / a
	var vt: float = 1.0 - float(span.x) / a
	for k: int in n:
		var v0: float = vb + (vt - vb) * k / n
		var v1: float = vb + (vt - vb) * (k + 1) / n
		var r_lo: int = clampi(floori((1.0 - v1) * a + 0.0001), span.x, span.y)
		var r_hi: int = clampi(ceili((1.0 - v0) * a - 0.0001) - 1, span.x, span.y)
		var lo: int = a
		var hi: int = -1
		for r: int in range(r_lo, r_hi + 1):
			if mn[r] >= 0:
				lo = mini(lo, mn[r])
				hi = maxi(hi, mx[r])
		if k == 0:
			v0 -= pad
		if k == n - 1:
			v1 += pad
		v0 = clampf(v0, 0.0, 1.0)
		v1 = clampf(v1, 0.0, 1.0)
		if hi < 0:
			if collapse_empty:
				var mid: Vector2 = Vector2(0.5, (v0 + v1) * 0.5)
				out.append_array([mid, mid, mid, mid])
				continue
			lo = all_lo
			hi = all_hi
		var u0: float = clampf(float(lo) / a - pad, 0.0, 1.0)
		var u1: float = clampf(float(hi + 1) / a + pad, 0.0, 1.0)
		out.append_array([Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1)])
	return out


## k triangles (or fewer, the rest left empty), each covering a run of rows, chosen to keep the
## total area (what gets shaded, overlaps counted twice) as small as possible. Slot 0 = bottom.
func _fit_triangles(mn: PackedInt32Array, mx: PackedInt32Array, a: int, k: int, pad: float) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	var span: Vector2i = _row_range(mn)
	if span.x < 0:
		for i: int in k * 4:
			out.append(Vector2(0.5, 0.5))
		return out
	# Groups of rows, bottom first, each as one padded rectangle (four points).
	var n: int = span.y - span.x + 1
	var groups: int = mini(n, maxi(8, k * 2))
	var rects: Array = [] # Rect2 in tile space, or null for an empty group.
	for gi: int in groups:
		@warning_ignore("integer_division")
		var r1: int = span.y + 1 - n * gi / groups
		@warning_ignore("integer_division")
		var r0: int = span.y + 1 - n * (gi + 1) / groups
		var lo: int = a
		var hi: int = -1
		for r: int in range(r0, r1):
			if mn[r] >= 0:
				lo = mini(lo, mn[r])
				hi = maxi(hi, mx[r])
		if hi < 0:
			rects.append(null)
			continue
		var u0: float = float(lo) / a - pad
		var u1: float = float(hi + 1) / a + pad
		var v0: float = 1.0 - float(r1) / a - (pad if gi == 0 else 0.0)
		var v1: float = 1.0 - float(r0) / a + (pad if gi == groups - 1 else 0.0)
		rects.append(Rect2(u0, v0, u1 - u0, v1 - v0))
	# Best triangle for every run of groups.
	var fits: Dictionary = {}
	for s: int in groups:
		for e: int in range(s + 1, groups + 1):
			var pts: PackedVector2Array = PackedVector2Array()
			for gi: int in range(s, e):
				if rects[gi] != null:
					var rc: Rect2 = rects[gi]
					pts.append_array([rc.position, Vector2(rc.end.x, rc.position.y), rc.end, Vector2(rc.position.x, rc.end.y)])
			fits[Vector2i(s, e)] = _best_triangle(pts)
	# Fewest-area split into at most k runs.
	var inf: float = 1e30
	var best: Array = [] # best[c][e] = area of the first e groups in c runs
	var back: Array = []
	for c: int in k + 1:
		var row: Array = []
		row.resize(groups + 1)
		row.fill(inf)
		best.append(row)
		var brow: Array = []
		brow.resize(groups + 1)
		brow.fill(0)
		back.append(brow)
	best[0][0] = 0.0
	for c: int in range(1, k + 1):
		for e: int in range(1, groups + 1):
			for s: int in range(0, e):
				if best[c - 1][s] >= inf:
					continue
				var v: float = best[c - 1][s] + fits[Vector2i(s, e)].area
				if v < best[c][e]:
					best[c][e] = v
					back[c][e] = s
	var used: int = 1
	for c: int in range(1, k + 1):
		if best[c][groups] < best[used][groups] - 1e-9:
			used = c
	var runs: Array = []
	var e: int = groups
	for c: int in range(used, 0, -1):
		var s: int = back[c][e]
		runs.push_front(Vector2i(s, e))
		e = s
	for run: Vector2i in runs:
		var tri: Dictionary = fits[run]
		if tri.area <= 0.0:
			out.append_array([Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5)])
		else:
			out.append_array([tri.a, tri.b, tri.c, tri.c])
	for i: int in k - runs.size():
		out.append_array([Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5)])
	return out


## Smallest triangle with a level base (point up, or base on top and point down) that holds
## all the points, by a small search over the tip's place.
static func _best_triangle(pts: PackedVector2Array) -> Dictionary:
	if pts.is_empty():
		return {"area": 0.0}
	var x0: float = INF
	var x1: float = -INF
	var y0: float = INF
	var y1: float = -INF
	for p: Vector2 in pts:
		x0 = minf(x0, p.x)
		x1 = maxf(x1, p.x)
		y0 = minf(y0, p.y)
		y1 = maxf(y1, p.y)
	var h: float = maxf(y1 - y0, 0.02)
	var best: Dictionary = {"area": INF}
	for up: bool in [true, false]:
		var base: float = y0 if up else y1
		for s: float in [0.08, 0.2, 0.35, 0.55, 0.8, 1.2, 1.8, 3.0]:
			var tip_y: float = (y1 + h * s) if up else (y0 - h * s)
			var tall: float = absf(tip_y - base)
			for ti: int in 9:
				var tip_x: float = lerpf(x0, x1, ti / 8.0)
				var left: float = INF
				var right: float = -INF
				for p: Vector2 in pts:
					var x: float = tip_x + (p.x - tip_x) * tall / absf(tip_y - p.y)
					left = minf(left, x)
					right = maxf(right, x)
				var area: float = (right - left) * tall * 0.5
				if area < best.area:
					# a, c, b must run clockwise (Godot's front face) whichever way the tip points,
					# or the card is lit from behind: swap the base ends for a downward tip.
					var a: Vector2 = Vector2(left, base) if up else Vector2(right, base)
					var b: Vector2 = Vector2(right, base) if up else Vector2(left, base)
					best = {"area": area, "a": a, "b": b, "c": Vector2(tip_x, tip_y)}
	return best
