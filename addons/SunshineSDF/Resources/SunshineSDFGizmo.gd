@tool
extends EditorNode3DGizmoPlugin
## Where SunshineSDFEffectors and SunshineSDFOmniLights reach on the clouds, in the 3D viewport, at the size
## they're encoded with, with handles that drag it, with undo.
## - A SunshineSDFEffector's sphere (three circles at its radius, times its largest scale) or capsule
##   (along its Y axis: its radius times the larger of its X and Z scale, its height times its Y
##   scale), blue adding and red clearing, with where its falloff starts fainter. A radius handle on
##   its X axis, and a capsule's height handle at its top tip.
## - A SunshineSDFOmniLight's cloud_radius on its Y axis (Godot's own gizmo has omni_range on X), in a
##   warm yellow apart from the light's own range sphere.

const SEGMENTS := 64
const HANDLE_RADIUS := 0
const HANDLE_HEIGHT := 1

# Editor: the undo/redo manager handle drags are recorded with.
var undo_redo : EditorUndoRedoManager


func _init(p_undo_redo : EditorUndoRedoManager) -> void:
	undo_redo = p_undo_redo
	create_material("adding", Color(0.55, 0.8, 1.0))
	create_material("adding_falloff", Color(0.55, 0.8, 1.0, 0.3))
	create_material("clearing", Color(1.0, 0.5, 0.4))
	create_material("clearing_falloff", Color(1.0, 0.5, 0.4, 0.3))
	create_material("cloud_light", Color(1.0, 0.85, 0.4))
	create_handle_material("handles")


func _get_gizmo_name() -> String:
	return "SunshineSDF"


func _has_gizmo(node : Node3D) -> bool:
	return node is SunshineSDFEffector || node is SunshineSDFOmniLight


func _redraw(gizmo : EditorNode3DGizmo) -> void:
	gizmo.clear()
	var node := gizmo.get_node_3d()
	var effector := node as SunshineSDFEffector
	if effector == null:
		var light_radius : float = (node as SunshineSDFOmniLight).cloud_radius
		gizmo.add_lines(_sphere_lines(node, light_radius), get_material("cloud_light", gizmo))
		gizmo.add_handles(PackedVector3Array([_to_local(node, _handle_axis(node) * light_radius)]), get_material("handles", gizmo), PackedInt32Array([HANDLE_RADIUS]))
		return
	if node.global_transform.basis.determinant() == 0.0:
		return
	# At radius 0 its handle stays, to drag it out again.
	var radius := _effector_radius(effector)
	var half_length := _half_length(effector)
	var kind := "adding" if effector.strength >= 0.0 else "clearing"
	gizmo.add_lines(_shape_lines(node, radius, half_length), get_material(kind, gizmo))
	if effector.falloff > 0.0 && effector.falloff < 1.0:
		gizmo.add_lines(_shape_lines(node, radius * (1.0 - effector.falloff), half_length), get_material(kind + "_falloff", gizmo))
	var handles := PackedVector3Array([_to_local(node, _handle_axis(node) * radius)])
	var ids := PackedInt32Array([HANDLE_RADIUS])
	if _is_capsule(effector):
		handles.append(_to_local(node, _capsule_axis(node) * (half_length + radius)))
		ids.append(HANDLE_HEIGHT)
	gizmo.add_handles(handles, get_material("handles", gizmo), ids)


func _get_handle_name(gizmo : EditorNode3DGizmo, handle_id : int, _secondary : bool) -> String:
	if gizmo.get_node_3d() is SunshineSDFOmniLight:
		return "Cloud Radius"
	return "Height" if handle_id == HANDLE_HEIGHT else "Radius"


func _get_handle_value(gizmo : EditorNode3DGizmo, handle_id : int, _secondary : bool) -> Variant:
	var node := gizmo.get_node_3d()
	return node.get(_handle_property(node, handle_id))


# The radius (or a capsule's height) where the camera ray passes closest to the handle's axis.
func _set_handle(gizmo : EditorNode3DGizmo, handle_id : int, _secondary : bool, camera : Camera3D, screen_pos : Vector2) -> void:
	var node := gizmo.get_node_3d()
	var centre := node.global_position
	var axis := _capsule_axis(node) if handle_id == HANDLE_HEIGHT else _handle_axis(node)
	var ray_origin := camera.project_ray_origin(screen_pos)
	var ray_end := ray_origin + camera.project_ray_normal(screen_pos) * 1e7
	var closest := Geometry3D.get_closest_points_between_segments(centre - axis * 1e7, centre + axis * 1e7, ray_origin, ray_end)
	var reach := maxf((closest[0] - centre).dot(axis), 0.0)
	var scale := _handle_scale(node, handle_id)
	if scale <= 0.0:
		return
	if handle_id == HANDLE_HEIGHT:
		# The tip is half the height out from the centre.
		node.set(&"height", reach * 2.0 / scale)
	else:
		node.set(_handle_property(node, handle_id), reach / scale)


func _commit_handle(gizmo : EditorNode3DGizmo, handle_id : int, _secondary : bool, restore : Variant, cancel : bool) -> void:
	var node := gizmo.get_node_3d()
	var property := _handle_property(node, handle_id)
	if cancel:
		node.set(property, restore)
		return
	var action := "Change Cloud Radius" if node is SunshineSDFOmniLight else ("Change Effector Height" if handle_id == HANDLE_HEIGHT else "Change Effector Radius")
	undo_redo.create_action(action)
	undo_redo.add_do_property(node, property, node.get(property))
	undo_redo.add_undo_property(node, property, restore)
	undo_redo.commit_action()


func _handle_property(node : Node3D, handle_id : int) -> StringName:
	if node is SunshineSDFOmniLight:
		return &"cloud_radius"
	return &"height" if handle_id == HANDLE_HEIGHT else &"radius"


func _is_capsule(effector : SunshineSDFEffector) -> bool:
	return effector.shape == SunshineSDFEffectorSettings.Shape.CAPSULE


# What a handle's property is multiplied by on the clouds. A light's range ignores its scale, as
# Godot's own does. An effector's radius: its largest scale (a sphere), or the larger of its X and Z
# scale (a capsule); a capsule's height: its Y scale.
func _handle_scale(node : Node3D, handle_id : int) -> float:
	if node is SunshineSDFOmniLight:
		return 1.0
	var scale := node.global_transform.basis.get_scale().abs()
	if handle_id == HANDLE_HEIGHT:
		return scale.y
	if _is_capsule(node as SunshineSDFEffector):
		return maxf(scale.x, scale.z)
	return maxf(scale.x, maxf(scale.y, scale.z))


# An effector's radius as the clouds use it (world units).
func _effector_radius(effector : SunshineSDFEffector) -> float:
	return effector.radius * _handle_scale(effector, HANDLE_RADIUS)


# Half a capsule's axis segment (world units): half its scaled height less its radius. 0 for a
# sphere.
func _half_length(effector : SunshineSDFEffector) -> float:
	if !_is_capsule(effector):
		return 0.0
	return maxf(effector.height * 0.5 * _handle_scale(effector, HANDLE_HEIGHT) - _effector_radius(effector), 0.0)


func _handle_axis(node : Node3D) -> Vector3:
	var basis := node.global_transform.basis
	return (basis.y if node is SunshineSDFOmniLight else basis.x).normalized()


func _capsule_axis(node : Node3D) -> Vector3:
	var axis := node.global_transform.basis.y
	return axis.normalized() if axis.length_squared() > 0.0 else Vector3.UP


# A sphere (half_length 0) or a capsule along the node's Y axis, as line segments in its local space
# (its scale undone, so they stay round): three circles for a sphere; for a capsule a circle at each
# end of its segment, its four sides, and its rounded ends in the two planes along its axis.
func _shape_lines(node : Node3D, radius : float, half_length : float) -> PackedVector3Array:
	if half_length <= 0.0:
		return _sphere_lines(node, radius)
	var basis := node.global_transform.basis.orthonormalized()
	var up := _capsule_axis(node)
	var side := basis.x.normalized()
	side = (side - up * side.dot(up)).normalized()
	if side.length_squared() < 0.5:
		side = up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var front := side.cross(up).normalized()
	var lines := PackedVector3Array()
	for end : float in [-1.0, 1.0]:
		var centre := up * half_length * end
		_add_arc(node, lines, centre, side, front, radius, 0.0, TAU)
		# The rounded end: half circles from side round over the tip, in both planes.
		_add_arc(node, lines, centre, side, up * end, radius, 0.0, PI)
		_add_arc(node, lines, centre, front, up * end, radius, 0.0, PI)
	for direction : Vector3 in [side, -side, front, -front]:
		lines.append(_to_local(node, direction * radius - up * half_length))
		lines.append(_to_local(node, direction * radius + up * half_length))
	return lines


# An arc of radius around centre (world offsets from the node) from angle start to finish, in the
# plane of a (at angle 0) and b (at a quarter turn).
func _add_arc(node : Node3D, lines : PackedVector3Array, centre : Vector3, a : Vector3, b : Vector3, radius : float, start : float, finish : float) -> void:
	var steps := maxi(roundi(SEGMENTS * (finish - start) / TAU), 1)
	var previous := _to_local(node, centre + a * radius * cos(start) + b * radius * sin(start))
	for i in range(1, steps + 1):
		var angle := lerpf(start, finish, float(i) / steps)
		var point := _to_local(node, centre + (a * cos(angle) + b * sin(angle)) * radius)
		lines.append(previous)
		lines.append(point)
		previous = point


# Three circles of radius (world units) around the node, in the planes of its axes, as line segments
# in its local space (its scale undone, so they stay round).
func _sphere_lines(node : Node3D, radius : float) -> PackedVector3Array:
	var basis := node.global_transform.basis.orthonormalized()
	var planes := [[basis.x, basis.y], [basis.y, basis.z], [basis.z, basis.x]]
	var lines := PackedVector3Array()
	for plane : Array in planes:
		_add_arc(node, lines, Vector3.ZERO, plane[0], plane[1], radius, 0.0, TAU)
	return lines


# A world space offset from the node in its local space.
func _to_local(node : Node3D, offset : Vector3) -> Vector3:
	return node.global_transform.basis.inverse() * offset
