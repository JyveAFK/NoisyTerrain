class_name NoisyWaterObject
extends Node3D
## Makes an object disturb the water, and float in it if you like.
##
## Either attach this script to the object itself, or, if the object has a script already, add a NoisyWaterObject
## node as its child. Only objects with this script make ripples.

## The water it is in. Left empty, it finds the water at its position by itself.
@export var water: NoisyWater
## Metres from the middle to the outside. 0 = measure the object's meshes at the start.
@export_range(0.0, 20.0, 0.01, "or_greater") var radius: float = 0.0
## How strong its ripples are. 0 = none.
@export_range(0.0, 3.0, 0.01, "or_greater") var ripple_strength: float = 1.0

@export_group("Floating")
## Needs a RigidBody3D: this node, or its parent.
@export var floats: bool = false
## Upward push when fully under water, compared with its weight. 2 floats half under, 4 a quarter under.
@export_range(0.0, 10.0, 0.05, "or_greater") var buoyancy: float = 2.0
## How quickly the water slows it down.
@export_range(0.0, 10.0, 0.05, "or_greater") var drag: float = 3.0

const _LOOK_AGAIN: float = 0.5 # Seconds between searches for water.

var _body: RigidBody3D
var _found: NoisyWater
var _look_in: float = 0.0
var _was: Vector2 = Vector2.ZERO
var _was_amount: float = 0.0
var _seen: bool = false
var _gravity: float = 9.8


func _ready() -> void:
	add_to_group(NoisyWater.OBJECT_GROUP)
	var node: Node = self
	_body = node as RigidBody3D
	if _body == null:
		_body = get_parent() as RigidBody3D
	if floats and _body == null:
		push_warning("%s: floating needs a RigidBody3D, as this node or its parent." % get_path())
	if radius <= 0.0:
		radius = _measure()
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))


## The water this object is in now, or null.
func current_water() -> NoisyWater:
	if water != null:
		return water
	return _found if is_instance_valid(_found) else null


## Called by the water once for each ripple step: how much water is pushed aside, and where.
func push_ripples(ripples: NoisyWaterRipples, surface: float) -> void:
	var p: Vector3 = global_position
	var under: float = clampf((surface - (p.y - radius)) / (2.0 * radius), 0.0, 1.0)
	under *= clampf(1.5 - (surface - p.y) / (3.0 * radius), 0.0, 1.0) # Deep down it no longer shows at the surface.
	var amount: float = radius * under * ripple_strength * 0.25
	var now: Vector2 = Vector2(p.x, p.z)
	if _seen and now.distance_to(_was) < maxf(radius * 4.0, 2.0): # Not when it was moved by more than it could swim.
		ripples.push(_was, _was_amount, now, amount, radius)
	_was = now
	_was_amount = amount
	_seen = true


## Keeps the next ripples right after the whole scene was moved.
func shift_ripples(offset: Vector2) -> void:
	_was -= offset


func _physics_process(delta: float) -> void:
	_look_in -= delta
	if water == null and _look_in <= 0.0:
		_look_in = _LOOK_AGAIN
		var found: NoisyWater = NoisyWater.find_at(get_tree(), global_position)
		if found != _found:
			_found = found
			_seen = false
	if not floats or _body == null or _body.freeze:
		return
	var in_water: NoisyWater = current_water()
	if in_water == null or not in_water.covers(global_position):
		return
	# Four points round the middle, so it tilts with the waves.
	var wet: float = 0.0
	var weight: float = _body.mass * _gravity * _body.gravity_scale
	for i: int in 4:
		var side: Vector2 = Vector2.from_angle(TAU * (float(i) + 0.5) / 4.0) * radius * 0.6
		var point: Vector3 = global_position + global_basis.orthonormalized() * Vector3(side.x, 0.0, side.y)
		var under: float = clampf((in_water.get_water_height(point) - (point.y - radius)) / (2.0 * radius), 0.0, 1.0)
		wet += under * 0.25
		_body.apply_force(Vector3.UP * weight * buoyancy * under * 0.25, point - _body.global_position)
	if wet > 0.0:
		var slow: float = exp(-drag * wet * delta)
		_body.linear_velocity *= slow
		_body.angular_velocity *= slow


func _measure() -> float:
	var subject: Node = self
	if not (self as Node3D is VisualInstance3D) and get_child_count() == 0 and get_parent() is Node3D:
		subject = get_parent() # A node added only for this script.
	var most: float = 0.0
	var meshes: Array[Node] = subject.find_children("*", "VisualInstance3D", true, false)
	meshes.append(subject)
	for node: Node in meshes:
		var visual: VisualInstance3D = node as VisualInstance3D
		if visual != null and not (visual is Light3D):
			var size: Vector3 = visual.get_aabb().size * visual.global_basis.get_scale()
			most = maxf(most, (size.x + size.y + size.z) / 6.0)
	return most if most > 0.0 else 0.5
