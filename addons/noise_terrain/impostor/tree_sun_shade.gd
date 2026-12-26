class_name TreeSunShade
extends RefCounted
## Works out how a tree shades itself, once, for any place of the sun: which parts the sun reaches and which
## lie behind the rest of the crown. It stands in for real shadows on trees too far away to have them.
##
## For every point of the mesh, rays go out all over the sky, and the answer is kept as three numbers:
## sun reaching it = x + y * sun.x + z * sun.z, with sun the direction towards the sun in the tree's own space.
## That is soft, but it follows the sun as the time of day changes, and each tree however it is turned.
## The numbers go in the mesh's CUSTOM0 for the models (tree.gdshader), and TreeImpostorBaker draws them into an
## atlas for the impostors, so both agree. Its cost is all at the bake; TreeBakeCache keeps the answer.

## How high the sun is taken to be (degrees), and from how many sides, for meshes up to _MANY points.
const _HEIGHTS: Array[float] = [8.0, 25.0, 45.0, 65.0]
const _SIDES: Array[int] = [8, 8, 7, 5]
## Meshes with more points than this get half as many rays for each.
const _MANY: int = 8000
## Keeps the answer level where few rays decide it.
const _CALM: float = 0.08


## The three numbers for every point of every surface: one array of 3 floats a point for each surface.
static func bake(mesh: Mesh) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	var solid: TriangleMesh = mesh.generate_triangle_mesh()
	var box: AABB = mesh.get_aabb()
	var far: float = box.size.length() * 1.1
	var lift: float = box.size.length() * 0.003 # Off the face it starts from.
	var points: int = 0
	for s: int in mesh.get_surface_count():
		points += (mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var suns: PackedVector3Array = _suns(2 if points > _MANY else 1)
	for s: int in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(s)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = PackedVector3Array()
		if arrays[Mesh.ARRAY_NORMAL] != null:
			normals = arrays[Mesh.ARRAY_NORMAL]
		var middles: PackedVector3Array = _middles(vertices, arrays[Mesh.ARRAY_INDEX])
		var material: Material = mesh.surface_get_material(s)
		var both_sides: bool = material is BaseMaterial3D and (material as BaseMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED
		var shade: PackedFloat32Array = PackedFloat32Array()
		shade.resize(vertices.size() * 3)
		for v: int in vertices.size():
			var normal: Vector3 = normals[v] if not normals.is_empty() else Vector3.UP
			var from: Vector3 = vertices[v].lerp(middles[v], 0.15) # Off the edge, which other faces share.
			var fit: Vector3 = _fit(solid, from, normal, both_sides, suns, lift, far)
			shade[v * 3] = fit.x
			shade[v * 3 + 1] = fit.y
			shade[v * 3 + 2] = fit.z
		out.append(shade)
	return out


## A copy of the mesh with the numbers in CUSTOM0, and the same materials.
static func add_to(mesh: Mesh, shade: Array[PackedFloat32Array]) -> ArrayMesh:
	var out: ArrayMesh = ArrayMesh.new()
	for s: int in mesh.get_surface_count():
		add_surface(out, mesh.surface_get_arrays(s), shade[s])
		out.surface_set_material(s, mesh.surface_get_material(s))
	return out


static func add_surface(to: ArrayMesh, arrays: Array, shade: PackedFloat32Array) -> void:
	arrays[Mesh.ARRAY_CUSTOM0] = shade
	to.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)


## The directions towards the sun that are tried.
static func _suns(fewer: int) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	for h: int in _HEIGHTS.size():
		var up: float = deg_to_rad(_HEIGHTS[h])
		var sides: int = ceili(float(_SIDES[h]) / float(fewer))
		for i: int in sides:
			var around: float = TAU * (float(i) + 0.37 * float(h)) / float(sides)
			out.append(Vector3(cos(around) * cos(up), sin(up), sin(around) * cos(up)))
	return out


## For each point, the middle of a triangle it belongs to.
static func _middles(vertices: PackedVector3Array, index: Variant) -> PackedVector3Array:
	var out: PackedVector3Array = vertices.duplicate()
	var corners: PackedInt32Array = PackedInt32Array()
	if index != null:
		corners = index
	var count: int = corners.size() if not corners.is_empty() else vertices.size()
	for t: int in range(0, count - 2, 3):
		var a: int = corners[t] if not corners.is_empty() else t
		var b: int = corners[t + 1] if not corners.is_empty() else t + 1
		var c: int = corners[t + 2] if not corners.is_empty() else t + 2
		var middle: Vector3 = (vertices[a] + vertices[b] + vertices[c]) / 3.0
		out[a] = middle
		out[b] = middle
		out[c] = middle
	return out


## Sends the rays for one point and fits the three numbers to what they found (least squares). Only the suns
## in front of the face count: light from behind it never shows.
static func _fit(solid: TriangleMesh, from: Vector3, normal: Vector3, both_sides: bool, suns: PackedVector3Array, lift: float, far: float) -> Vector3:
	var n: float = 0.0001 # Sums of weight, weight * x, weight * x * x and so on.
	var x: float = 0.0
	var z: float = 0.0
	var xx: float = _CALM
	var zz: float = _CALM
	var xz: float = 0.0
	var lit: float = 0.0001
	var lit_x: float = 0.0
	var lit_z: float = 0.0
	for sun: Vector3 in suns:
		var facing: float = normal.dot(sun)
		var weight: float = absf(facing) if both_sides else facing
		if weight <= 0.02:
			continue
		n += weight
		x += weight * sun.x
		z += weight * sun.z
		xx += weight * sun.x * sun.x
		zz += weight * sun.z * sun.z
		xz += weight * sun.x * sun.z
		var start: Vector3 = from + normal * (lift if facing > 0.0 else -lift)
		if solid.intersect_segment(start, start + sun * far).is_empty():
			lit += weight
			lit_x += weight * sun.x
			lit_z += weight * sun.z
	# (Three equations; a Basis solves them.)
	return Basis(Vector3(n, x, z), Vector3(x, xx, xz), Vector3(z, xz, zz)).inverse() * Vector3(lit, lit_x, lit_z)
