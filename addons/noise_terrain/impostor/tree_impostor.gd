class_name TreeImpostor
extends Resource
## A baked octahedral tree impostor: an atlas of views (views x views directions over the upper
## hemisphere) and, for each card layout, the card's corners for every view. Made by
## TreeImpostorBaker.bake(). Draw it with make_mesh() and a material using
## tree_impostor.gdshaderinc (apply() fills in the uniforms).

enum Layout { FULL_QUAD, TIGHT_QUAD, BANDS, TRIANGLES }
const LAYOUT_NAMES: Array[String] = ["Full quad", "Tight quad", "Bands", "Triangles"]

@export var views: int = 8
@export var tile_size: int = 256
@export var center: Vector3 = Vector3(0.0, 0.5, 0.0)
@export var radius: float = 0.6
@export var height: float = 1.0
@export var slices: int = 8
@export var triangles: int = 4
@export var atlas: Texture2D
## The tree's surface normal for every view, packed to 0-1 (premultiplied like the atlas), or
## null if the bake skipped it. Lights the impostor leaf by leaf.
@export var normal_atlas: Texture2D
## Which parts the sun reaches, for every view (see TreeSunShade; packed and premultiplied like normal_atlas),
## or null if the bake skipped it.
@export var sun_atlas: Texture2D
## Light with normal_atlas when there is one (else as one flat card). Read by apply().
var use_normals: bool = true
## One entry per Layout: name, slots, corners (4 = quad, 3 = triangle), texture (the layout
## texture the shader reads), frames (per view, a PackedVector2Array of slots x 4 corners in
## tile space, 0-1 with v up).
@export var layouts: Array[Dictionary] = []
## Share of each view's tile the tree covers (0-1).
@export var opaque: PackedFloat32Array
## Seconds the bake took, or loading it from a TreeBakeCache.
@export var bake_seconds: float = 0.0


func frame_count() -> int:
	return views * views


## Average angle between neighbouring views, in degrees (hemisphere area shared out evenly).
func view_step_degrees() -> float:
	return rad_to_deg(sqrt(TAU / float(frame_count())))


## Memory for the atlas and, if baked, the normal and sun atlases, with mips.
func atlas_mb() -> float:
	var side: float = float(views * tile_size)
	return side * side * 4.0 * 1.333 / 1048576.0 * (1.0 + float(normal_atlas != null) + float(sun_atlas != null))


func triangle_count(layout: int) -> int:
	var info: Dictionary = layouts[layout]
	return int(info.slots) * (2 if int(info.corners) == 4 else 1)


## Mesh for one layout: every vertex carries (slot, corner) in UV; the shader places it.
func make_mesh(layout: int) -> ArrayMesh:
	var info: Dictionary = layouts[layout]
	# Clockwise as seen from the camera: Godot's front faces, so the card is lit from the front.
	var order: Array = [0, 2, 1, 0, 3, 2] if int(info.corners) == 4 else [0, 2, 1]
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	for s: int in int(info.slots):
		for c: int in order:
			verts.append(center)
			normals.append(Vector3.UP)
			uvs.append(Vector2(s, c))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(center - Vector3.ONE * radius, Vector3.ONE * radius * 2.0)
	return mesh


func apply(material: ShaderMaterial, layout: int, blend: bool) -> void:
	material.set_shader_parameter("impostor_atlas", atlas)
	material.set_shader_parameter("impostor_layout", layouts[layout].texture)
	material.set_shader_parameter("impostor_views", float(views))
	material.set_shader_parameter("impostor_center", center)
	material.set_shader_parameter("impostor_radius", radius)
	material.set_shader_parameter("impostor_blend", blend)
	material.set_shader_parameter("impostor_normal_atlas", normal_atlas)
	material.set_shader_parameter("impostor_normals", normal_atlas != null and use_normals)
	material.set_shader_parameter("impostor_sun_atlas", sun_atlas)
	material.set_shader_parameter("impostor_sun", sun_atlas != null)
	material.set_shader_parameter("slot_count", int(layouts[layout].slots))


## What one tree costs to shade with each layout, at each height on screen (pixels), averaged
## over a spread of views. GPUs shade in 2x2 quads per triangle, so a thin sliver or a triangle
## edge still runs four lanes: "lanes" counts those, "pixels" the pixels the card covers and
## "opaque" the pixels the tree really covers. Returns one Dictionary per layout.
func shading_cost(heights_px: Array) -> Array:
	var out: Array = []
	var frames: int = frame_count()
	@warning_ignore("integer_division")
	var step: int = maxi(1, frames / 16)
	var samples: int = 0
	var opaque_sum: float = 0.0
	for f: int in range(0, frames, step):
		opaque_sum += opaque[f]
		samples += 1
	for l: int in layouts.size():
		var info: Dictionary = layouts[l]
		var quad: bool = int(info.corners) == 4
		var lanes: Array = []
		var pixels: Array = []
		var covered: Array = []
		for h: float in heights_px:
			var p: float = float(h) * 2.0 * radius / maxf(height, 0.001)
			var lane_sum: int = 0
			var pixel_sum: int = 0
			for f: int in range(0, frames, step):
				var cs: PackedVector2Array = info.frames[f]
				for s: int in int(info.slots):
					var a: Vector2 = cs[s * 4] * p
					var b: Vector2 = cs[s * 4 + 1] * p
					var c: Vector2 = cs[s * 4 + 2] * p
					var r: Vector2i = _raster(a, b, c)
					if quad:
						r += _raster(a, c, cs[s * 4 + 3] * p)
					lane_sum += r.x
					pixel_sum += r.y
			lanes.append(float(lane_sum) / samples)
			pixels.append(float(pixel_sum) / samples)
			covered.append(opaque_sum / samples * p * p)
		out.append({"name": info.name, "triangles": triangle_count(l), "lanes": lanes, "pixels": pixels, "opaque": covered})
	return out


## Lanes (4 per 2x2 quad touched) and pixels for one triangle, by scanlines through pixel centres.
static func _raster(a: Vector2, b: Vector2, c: Vector2) -> Vector2i:
	if absf((b - a).cross(c - a)) < 1e-6:
		return Vector2i.ZERO
	var pts: Array = [a, b, c]
	var y0: int = floori(minf(a.y, minf(b.y, c.y)))
	var y1: int = ceili(maxf(a.y, maxf(b.y, c.y)))
	var lanes: int = 0
	var pixels: int = 0
	var quad_row: int = -(1 << 40)
	var lo: int = 0
	var hi: int = -1
	for y: int in range(y0, y1):
		var yc: float = float(y) + 0.5
		var x_min: float = INF
		var x_max: float = -INF
		for e: int in 3:
			var p: Vector2 = pts[e]
			var q: Vector2 = pts[(e + 1) % 3]
			if p.y == q.y or (p.y - yc) * (q.y - yc) > 0.0:
				continue
			var x: float = p.x + (yc - p.y) * (q.x - p.x) / (q.y - p.y)
			x_min = minf(x_min, x)
			x_max = maxf(x_max, x)
		if x_min > x_max:
			continue
		var k0: int = ceili(x_min - 0.5)
		var k1: int = ceili(x_max - 0.5) - 1
		if k1 < k0:
			continue
		pixels += k1 - k0 + 1
		var row: int = floori(y / 2.0)
		var c0: int = floori(k0 / 2.0)
		var c1: int = floori(k1 / 2.0)
		if row == quad_row and c0 <= hi + 1 and c1 >= lo - 1:
			lo = mini(lo, c0)
			hi = maxi(hi, c1)
		else:
			if hi >= lo:
				lanes += 4 * (hi - lo + 1)
			quad_row = row
			lo = c0
			hi = c1
	if hi >= lo:
		lanes += 4 * (hi - lo + 1)
	return Vector2i(lanes, pixels)
