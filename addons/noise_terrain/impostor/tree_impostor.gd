class_name TreeImpostor
extends Resource
## A baked octahedral tree impostor: an atlas of views (views x views directions over the upper
## hemisphere) and, for each card layout, the card's corners for every view. Made by
## TreeImpostorBaker.bake(). Draw it with make_mesh() and a material using
## tree_impostor.gdshaderinc (apply() fills in the uniforms).

enum Layout { FULL_QUAD, TIGHT_QUAD, BANDS, TRIANGLES }
const LAYOUT_NAMES: Array[String] = ["Full quad", "Tight quad", "Bands", "Triangles"]

@export var views := 8
@export var tile_size := 256
@export var center := Vector3(0.0, 0.5, 0.0)
@export var radius := 0.6
@export var height := 1.0
@export var slices := 8
@export var triangles := 4
@export var atlas: Texture2D
## The tree's surface normal for every view, packed to 0-1 (premultiplied like the atlas), or
## null if the bake skipped it. Lights the impostor leaf by leaf.
@export var normal_atlas: Texture2D
## Light with normal_atlas when there is one (else as one flat card). Read by apply().
var use_normals := true
## One entry per Layout: name, slots, corners (4 = quad, 3 = triangle), texture (the layout
## texture the shader reads), frames (per view, a PackedVector2Array of slots x 4 corners in
## tile space, 0-1 with v up).
@export var layouts: Array[Dictionary] = []
## Share of each view's tile the tree covers (0-1).
@export var opaque: PackedFloat32Array
## Seconds the bake took.
@export var bake_seconds := 0.0


func frame_count() -> int:
	return views * views


## Average angle between neighbouring views, in degrees (hemisphere area shared out evenly).
func view_step_degrees() -> float:
	return rad_to_deg(sqrt(TAU / float(frame_count())))


## Memory for the atlas and, if baked, the normal atlas, with mips.
func atlas_mb() -> float:
	var side := float(views * tile_size)
	return side * side * 4.0 * 1.333 / 1048576.0 * (2.0 if normal_atlas != null else 1.0)


func triangle_count(layout: int) -> int:
	var info: Dictionary = layouts[layout]
	return int(info.slots) * (2 if int(info.corners) == 4 else 1)


## Mesh for one layout: every vertex carries (slot, corner) in UV; the shader places it.
func make_mesh(layout: int) -> ArrayMesh:
	var info: Dictionary = layouts[layout]
	# Clockwise as seen from the camera: Godot's front faces, so the card is lit from the front.
	var order: Array = [0, 2, 1, 0, 3, 2] if int(info.corners) == 4 else [0, 2, 1]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	for s in int(info.slots):
		for c in order:
			verts.append(center)
			normals.append(Vector3.UP)
			uvs.append(Vector2(s, c))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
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
	material.set_shader_parameter("slot_count", int(layouts[layout].slots))


## What one tree costs to shade with each layout, at each height on screen (pixels), averaged
## over a spread of views. GPUs shade in 2x2 quads per triangle, so a thin sliver or a triangle
## edge still runs four lanes: "lanes" counts those, "pixels" the pixels the card covers and
## "opaque" the pixels the tree really covers. Returns one Dictionary per layout.
func shading_cost(heights_px: Array) -> Array:
	var out := []
	var frames := frame_count()
	var step := maxi(1, frames / 16)
	var samples := 0
	var opaque_sum := 0.0
	for f in range(0, frames, step):
		opaque_sum += opaque[f]
		samples += 1
	for l in layouts.size():
		var info: Dictionary = layouts[l]
		var quad := int(info.corners) == 4
		var lanes := []
		var pixels := []
		var covered := []
		for h in heights_px:
			var p := float(h) * 2.0 * radius / maxf(height, 0.001)
			var lane_sum := 0
			var pixel_sum := 0
			for f in range(0, frames, step):
				var cs: PackedVector2Array = info.frames[f]
				for s in int(info.slots):
					var a := cs[s * 4] * p
					var b := cs[s * 4 + 1] * p
					var c := cs[s * 4 + 2] * p
					var r := _raster(a, b, c)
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
	var pts := [a, b, c]
	var y0 := floori(minf(a.y, minf(b.y, c.y)))
	var y1 := ceili(maxf(a.y, maxf(b.y, c.y)))
	var lanes := 0
	var pixels := 0
	var quad_row := -(1 << 40)
	var lo := 0
	var hi := -1
	for y in range(y0, y1):
		var yc := float(y) + 0.5
		var x_min := INF
		var x_max := -INF
		for e in 3:
			var p: Vector2 = pts[e]
			var q: Vector2 = pts[(e + 1) % 3]
			if p.y == q.y or (p.y - yc) * (q.y - yc) > 0.0:
				continue
			var x := p.x + (yc - p.y) * (q.x - p.x) / (q.y - p.y)
			x_min = minf(x_min, x)
			x_max = maxf(x_max, x)
		if x_min > x_max:
			continue
		var k0 := ceili(x_min - 0.5)
		var k1 := ceili(x_max - 0.5) - 1
		if k1 < k0:
			continue
		pixels += k1 - k0 + 1
		var row := floori(y / 2.0)
		var c0 := floori(k0 / 2.0)
		var c1 := floori(k1 / 2.0)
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
