@tool
extends Resource
class_name SunshineSDFEffectorSettings
## How one of a [SunshineSDFDriver]'s effectors (any Node3D) changes the clouds: a sphere or a
## capsule around it that adds coverage to every layer it reaches (or takes it away), so clouds grow
## or clear there within the layers' own shapes. A [SunshineSDFEffector] has these on itself, used in
## place of these.

enum Shape {
	## A sphere of radius around the effector.
	SPHERE,
	## A capsule along the effector's local Y axis: radius around a segment, height long tip to tip
	## (as Godot's CapsuleShape3D).
	CAPSULE,
}

## Its shape. A capsule runs along the effector's local Y axis; rotate the node to point it.
@export var shape : Shape = Shape.SPHERE:
	set(value):
		shape = value
		notify_property_list_changed()
		emit_changed()
## How far it reaches (m): a sphere's times the effector's largest scale, a capsule's times the larger
## of its X and Z scale.
@export_range(0.0, 100000.0, 1.0, "or_greater", "suffix:m") var radius : float = 1000.0:
	set(value):
		radius = value
		emit_changed()
## A capsule's full length tip to tip (m), rounded ends included, times the effector's Y scale. At
## most twice the radius, it's a sphere.
@export_range(0.0, 100000.0, 1.0, "or_greater", "suffix:m") var height : float = 4000.0:
	set(value):
		height = value
		emit_changed()
## Coverage added at its centre: 1 fills the layers, -1 clears them. Beyond either holds that out
## further towards the edge.
@export_range(-1.0, 1.0, 0.01, "or_greater", "or_less") var strength : float = 1.0:
	set(value):
		strength = value
		emit_changed()
## How much of the radius it fades out over, from its edge in: 0 = a hard edge, 1 = from the centre
## (a capsule's centre line).
@export_range(0.0, 1.0, 0.01) var falloff : float = 0.5:
	set(value):
		falloff = value
		emit_changed()


func _validate_property(property : Dictionary) -> void:
	if property.name == "height" && shape != Shape.CAPSULE:
		property.usage = PROPERTY_USAGE_STORAGE
