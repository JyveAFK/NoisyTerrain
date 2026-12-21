class_name ImpostorTestTrees
extends RefCounted
## The built-in trees (NoiseTerrain.tree_preset and the impostor lab use these), and loading
## your own: every mesh comes back 1 unit tall, base at the origin, centred, which is what
## NoiseTerrain.tree_mesh expects. Preset order matches NoiseTerrain.TreePreset.

const PRESETS: Array[String] = ["NoiseTerrain conifer", "Palm", "Broadleaf", "Tall pine"]


static func preset(index: int) -> Mesh:
	match index:
		1:
			return palm()
		2:
			return broadleaf()
		3:
			return tall_pine()
	return NoiseTerrain._make_tree_model()


static func _material(double_sided: bool) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.9
	if double_sided:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## A palm: bent trunk and fourteen drooping fronds of leaflets.
static func palm() -> Mesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top: Vector3 = Vector3(0.08, 0.72, 0.0)
	var sides: int = 6
	for k: int in 10:
		var t0: float = k / 10.0
		var t1: float = (k + 1) / 10.0
		var c0: Vector3 = Vector3(0.08 * t0 * t0, 0.72 * t0, 0.0)
		var c1: Vector3 = Vector3(0.08 * t1 * t1, 0.72 * t1, 0.0)
		var r0: float = lerpf(0.035, 0.022, t0)
		var r1: float = lerpf(0.035, 0.022, t1)
		st.set_color(Color(0.42, 0.36, 0.28))
		for i: int in sides:
			var a0: float = TAU * i / sides
			var a1: float = TAU * (i + 1) / sides
			var p00: Vector3 = c0 + Vector3(cos(a0), 0, sin(a0)) * r0
			var p01: Vector3 = c0 + Vector3(cos(a1), 0, sin(a1)) * r0
			var p10: Vector3 = c1 + Vector3(cos(a0), 0, sin(a0)) * r1
			var p11: Vector3 = c1 + Vector3(cos(a1), 0, sin(a1)) * r1
			st.add_vertex(p00)
			st.add_vertex(p01)
			st.add_vertex(p10)
			st.add_vertex(p01)
			st.add_vertex(p11)
			st.add_vertex(p10)
	var fronds: int = 14
	for f: int in fronds:
		var ang: float = TAU * f / fronds + 0.2 * sin(f * 2.3)
		var dir: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
		var side: Vector3 = Vector3(-dir.z, 0.0, dir.x)
		var length: float = 0.42 + 0.08 * sin(f * 1.7)
		var lift: float = 0.25 + 0.15 * cos(f * 2.9)
		var stations: int = 14
		for s: int in stations:
			var t: float = (s + 0.5) / stations
			var p: Vector3 = top + dir * t * length + Vector3.UP * (lift * t - 0.55 * t * t) * length
			var next: Vector3 = top + dir * (t + 0.05) * length + Vector3.UP * (lift * (t + 0.05) - 0.55 * (t + 0.05) * (t + 0.05)) * length
			var along: Vector3 = (next - p).normalized()
			var leaf: float = 0.11 * (1.0 - t * 0.55)
			var green: Color = Color(0.2 + 0.1 * t, 0.42 - 0.08 * t, 0.12)
			st.set_color(green)
			for sgn: float in [-1.0, 1.0]:
				var tip: Vector3 = p + side * sgn * leaf + Vector3.DOWN * leaf * 0.45 + along * leaf * 0.3
				st.add_vertex(p)
				st.add_vertex(p + along * 0.03)
				st.add_vertex(tip)
	st.generate_normals()
	st.set_material(_material(true))
	return normalize(st.commit())


## A round broadleaf: trunk and fourteen low-poly leaf clumps (about 290 triangles).
static func broadleaf() -> Mesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	NoiseTerrain._cone(st, 0.0, 0.45, 0.05, 0.035, 6, Color(0.33, 0.24, 0.16))
	var t: float = (1.0 + sqrt(5.0)) * 0.5
	var ico: Array[Vector3] = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	var faces: Array[int] = [
		0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
	]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	# Rings of clumps: (height, distance out, count, size).
	var rings: Array = [[0.55, 0.17, 5, 0.14], [0.72, 0.15, 5, 0.14], [0.87, 0.09, 3, 0.12], [0.97, 0.0, 1, 0.11]]
	for ring_i: int in rings.size():
		var ring: Array = rings[ring_i]
		for c: int in int(ring[2]):
			var a: float = TAU * (c + 0.5 * ring_i) / float(ring[2]) + rng.randf_range(-0.25, 0.25)
			var r: float = ring[1] * rng.randf_range(0.85, 1.15)
			var centre: Vector3 = Vector3(cos(a) * r, float(ring[0]) + rng.randf_range(-0.03, 0.03), sin(a) * r)
			var size: float = ring[3] * rng.randf_range(0.85, 1.15) / ico[0].length()
			var squash: Vector3 = Vector3(size, size * 0.8, size)
			var turn: Basis = Basis(Vector3.UP, rng.randf() * TAU)
			st.set_color(Color(0.12 + rng.randf() * 0.08, 0.3 + rng.randf() * 0.12, 0.08))
			# Each face reversed (the list winds anticlockwise from outside; Godot's front is clockwise).
			for f: int in range(0, faces.size(), 3):
				for k: int in [0, 2, 1]:
					st.add_vertex(centre + turn * (ico[faces[f + k]] * squash))
	st.generate_normals()
	st.set_material(_material(false))
	return normalize(st.commit())


## A narrow pine with many thin tiers: a shape a single tall triangle should suit.
static func tall_pine() -> Mesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	NoiseTerrain._cone(st, 0.0, 0.2, 0.025, 0.02, 6, Color(0.25, 0.17, 0.1))
	for k: int in 7:
		var y0: float = 0.12 + k * 0.115
		var r0: float = 0.2 * (1.0 - k / 7.5)
		NoiseTerrain._cone(st, y0, y0 + 0.22, r0, 0.0, 9, Color(0.07 + 0.01 * k, 0.2 + 0.015 * k, 0.07))
	st.generate_normals()
	st.set_material(_material(false))
	return normalize(st.commit())


## Scales and moves a mesh to 1 unit tall, base at the origin, centred on x and z. Materials kept.
static func normalize(source: Mesh) -> ArrayMesh:
	var aabb: AABB = source.get_aabb()
	var scale: float = 1.0 / maxf(aabb.size.y, 0.0001)
	var shift: Vector3 = Vector3(-aabb.get_center().x, -aabb.position.y, -aabb.get_center().z)
	var out: ArrayMesh = ArrayMesh.new()
	for s: int in source.get_surface_count():
		var arrays: Array = source.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i: int in verts.size():
			verts[i] = (verts[i] + shift) * scale
		arrays[Mesh.ARRAY_VERTEX] = verts
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var m: Material = source.surface_get_material(s)
		if m == null and source is PrimitiveMesh:
			m = (source as PrimitiveMesh).material
		out.surface_set_material(s, m)
	return out


## Loads a tree: a Mesh resource (.tres, .res, an imported .obj in the project) or a glTF
## (.glb / .gltf, anywhere on disk; all its meshes are merged). Returns null on failure.
static func load_tree(path: String) -> Mesh:
	var ext: String = path.get_extension().to_lower()
	if ext == "glb" or ext == "gltf":
		var doc: GLTFDocument = GLTFDocument.new()
		var state: GLTFState = GLTFState.new()
		if doc.append_from_file(path, state) != OK:
			return null
		var scene: Node = doc.generate_scene(state)
		if scene == null:
			return null
		var merged: ArrayMesh = ArrayMesh.new()
		_merge(scene, Transform3D.IDENTITY, merged)
		scene.free()
		return normalize(merged) if merged.get_surface_count() > 0 else null
	var res: Resource = load(path)
	if res is Mesh:
		return normalize(res)
	if res is PackedScene:
		var node: Node = res.instantiate()
		var merged: ArrayMesh = ArrayMesh.new()
		_merge(node, Transform3D.IDENTITY, merged)
		node.free()
		return normalize(merged) if merged.get_surface_count() > 0 else null
	return null


static func _merge(node: Node, parent: Transform3D, into: ArrayMesh) -> void:
	var xform: Transform3D = parent
	if node is Node3D:
		xform = parent * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi: MeshInstance3D = node as MeshInstance3D
		for s: int in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i: int in verts.size():
				verts[i] = xform * verts[i]
			arrays[Mesh.ARRAY_VERTEX] = verts
			if arrays[Mesh.ARRAY_NORMAL] != null:
				var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				for i: int in normals.size():
					normals[i] = (xform.basis * normals[i]).normalized()
				arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_TANGENT] = null
			for k: int in [Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS]:
				arrays[k] = null
			into.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			into.surface_set_material(into.get_surface_count() - 1, mi.get_active_material(s))
	for child: Node in node.get_children():
		_merge(child, xform, into)
