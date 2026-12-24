class_name NoiseTerrainFields
extends Resource
## A patchwork of farm fields: how they are laid out, how their borders look, and how many of the
## borders have a hedgerow or a dry stone wall standing on them. Put one in NoiseTerrain's `fields`
## (empty = no fields). Where fields may be is up to NoiseTerrainSettings.field_cover().
##
## The ground is coloured by shaders/fields.gdshaderinc and the hedges and walls are built here, on
## the terrain's worker threads. Both work out the same borders from the world position, so the maths
## in to_field(), hash_of(), shift_of() and the two *_kind() functions has to stay in step with that file.

enum Kind { NONE, HEDGE, WALL }

@export_group("Layout")
## Metres across one field.
@export var size: Vector2 = Vector2(170.0, 115.0)
## How far the rows of fields are turned from the world's axes (degrees).
@export_range(-90.0, 90.0) var turn_degrees: float = -24.3
## How far the borders wander from straight lines (m).
@export_range(0.0, 20.0) var wander: float = 12.0

@export_group("Colours")
## Every field is somewhere between these two...
@export var color_a: Color = Color(0.25, 0.42, 0.11)
@export var color_b: Color = Color(0.40, 0.50, 0.19)
## ...except this share of them, which have a crop.
@export_range(0.0, 1.0) var crop_share: float = 0.2
@export var crop_color: Color = Color(0.62, 0.54, 0.27)
## Metres over which one field's colour runs into the next. 0 = a sharp change.
@export_range(0.0, 20.0) var color_blend: float = 3.0

@export_group("Plain borders")
## Width of the line along borders without a hedge or wall (m). 0 = no line.
@export_range(0.0, 10.0) var border_width: float = 1.5
## How much that line stands out: 0 = not at all, 1 = fully border_color.
@export_range(0.0, 1.0) var border_strength: float = 0.35
@export var border_color: Color = Color(0.10, 0.18, 0.06)

@export_group("Hedgerows")
## Share of the borders with a hedge.
@export_range(0.0, 1.0) var hedge_chance: float = 0.2
@export_range(0.5, 6.0) var hedge_height: float = 1.8
@export_range(0.5, 6.0) var hedge_width: float = 1.8
@export var hedge_color: Color = Color(0.20, 0.34, 0.11)

@export_group("Stone walls")
## Share of the borders with a wall.
@export_range(0.0, 1.0) var wall_chance: float = 0.1
@export_range(0.3, 4.0) var wall_height: float = 1.2
@export_range(0.2, 2.0) var wall_width: float = 0.6
@export var wall_color: Color = Color(0.52, 0.49, 0.43)

@export_group("Drawing hedges and walls")
## Metres away at which the models have faded out, leaving their line on the ground. Further costs
## more triangles and building time.
@export_range(100.0, 3000.0) var model_distance: float = 750.0
## Real shadows from hedges and walls (the light has to have shadows on as well).
@export var shadows: bool = true

const _STEP: float = 2.5 # Metres between two cross-sections.
const _SINK: float = 0.6 # Metres they reach into the ground, for slopes.
## One cross-section, as strips: across (in widths), up (in heights), and the normal, for each side of a strip.
const _HEDGE: Array[Vector4] = [
	Vector4(-0.42, 0.0, -1.0, 0.0), Vector4(-0.5, 0.55, -0.95, 0.3),
	Vector4(-0.5, 0.55, -0.95, 0.3), Vector4(-0.28, 0.95, -0.5, 0.85),
	Vector4(-0.28, 0.95, -0.5, 0.85), Vector4(0.28, 0.95, 0.5, 0.85),
	Vector4(0.28, 0.95, 0.5, 0.85), Vector4(0.5, 0.55, 0.95, 0.3),
	Vector4(0.5, 0.55, 0.95, 0.3), Vector4(0.42, 0.0, 1.0, 0.0),
]
const _WALL: Array[Vector4] = [
	Vector4(-0.5, 0.0, -1.0, 0.1), Vector4(-0.38, 1.0, -1.0, 0.1),
	Vector4(-0.38, 1.0, 0.0, 1.0), Vector4(0.38, 1.0, 0.0, 1.0),
	Vector4(0.38, 1.0, 1.0, 0.1), Vector4(0.5, 0.0, 1.0, 0.1),
]


## A copy for one thread to use alone (see NoiseTerrainSettings.thread_copy()).
func thread_copy() -> NoiseTerrainFields:
	return duplicate() as NoiseTerrainFields


## Gives a ground material that includes fields.gdshaderinc these settings.
func apply_to(material: ShaderMaterial) -> void:
	var turn: float = deg_to_rad(turn_degrees)
	material.set_shader_parameter("fields_on", true)
	material.set_shader_parameter("field_size", size)
	material.set_shader_parameter("field_turn", Vector2(cos(turn), sin(turn)))
	material.set_shader_parameter("field_wander", wander)
	material.set_shader_parameter("field_color_a", color_a)
	material.set_shader_parameter("field_color_b", color_b)
	material.set_shader_parameter("field_crop_color", crop_color)
	material.set_shader_parameter("field_crop_share", crop_share)
	material.set_shader_parameter("field_color_blend", color_blend)
	material.set_shader_parameter("field_border_width", border_width)
	material.set_shader_parameter("field_border_strength", border_strength)
	material.set_shader_parameter("field_border_color", border_color)
	material.set_shader_parameter("field_hedge_chance", hedge_chance)
	material.set_shader_parameter("field_hedge_width", hedge_width)
	material.set_shader_parameter("field_hedge_color", hedge_color)
	material.set_shader_parameter("field_wall_chance", wall_chance)
	material.set_shader_parameter("field_wall_width", wall_width)
	material.set_shader_parameter("field_wall_color", wall_color)


## World position (x, z) -> position in the pattern, where the fields are plain rectangles.
func to_field(at: Vector2) -> Vector2:
	return at.rotated(deg_to_rad(-turn_degrees)) + _wander_at(at)


## The other way round. The wander is gentle, so a few rounds of correcting find it.
func from_field(p: Vector2) -> Vector2:
	var turn: Vector2 = Vector2.from_angle(deg_to_rad(turn_degrees))
	return _from_field_near(p, turn, _turned(p, turn))


## The same, starting from a guess: the closer that is, the quicker.
func _from_field_near(p: Vector2, turn: Vector2, guess: Vector2) -> Vector2:
	for i: int in 12:
		var at: Vector2 = _turned(p - _wander_at(guess), turn)
		if at.distance_squared_to(guess) < 0.00001:
			return at
		guess = at
	return guess


static func _turned(p: Vector2, turn: Vector2) -> Vector2:
	return Vector2(p.x * turn.x - p.y * turn.y, p.x * turn.y + p.y * turn.x)


func _wander_at(at: Vector2) -> Vector2:
	return Vector2(
			0.75 * sin(at.x * 0.0080 + at.y * 0.0170) + 0.25 * sin(at.x * 0.0490 - at.y * 0.0290),
			0.75 * sin(at.x * 0.0165 - at.y * 0.0090 + 2.0) + 0.25 * sin(at.x * 0.0270 + at.y * 0.0500 + 4.0)) * wander


## 0 to 1, always the same for the same cell.
static func hash_of(x: int, y: int) -> float:
	var h: int = ((x & 0xFFFFFFFF) * 1597334677 ^ (y & 0xFFFFFFFF) * 3812015801) & 0xFFFFFFFF
	h = ((h ^ (h >> 15)) * 2654435769) & 0xFFFFFFFF
	return float((h ^ (h >> 13)) & 0xFFFF) / 65535.0


## Rows of fields are staggered, like brickwork: metres this one is moved.
func shift_of(row: int) -> float:
	return hash_of(row, 77) * size.x


## What stands on the border at the low-x side of a field.
func side_kind(column: int, row: int) -> Kind:
	return _kind(hash_of(column + 3000, row + 7000))


## What stands on the border at the low-y side of a field.
func end_kind(column: int, row: int) -> Kind:
	return _kind(hash_of(column - 7000, row + 3000))


func _kind(pick: float) -> Kind:
	if pick < hedge_chance:
		return Kind.HEDGE
	return Kind.WALL if pick < hedge_chance + wall_chance else Kind.NONE


## Builds the hedges and walls in one square of the world, on a worker thread. Each short length belongs to
## the square its middle is in, so squares next to each other join up. `ground` gives the height of the
## drawn ground at (x, z) in the square. Returns mesh arrays, empty if there is nothing.
func build_edges(recipe: NoiseTerrainSettings, corner: Vector2, width: float, ground: Callable) -> Array:
	if hedge_chance + wall_chance <= 0.0:
		return []
	var out: _Edges = _Edges.new()
	out.recipe = recipe
	out.square = Rect2(corner, Vector2(width, width))
	out.ground = ground
	# The rows and columns that can reach into the square.
	var reach: Rect2 = Rect2(corner.rotated(deg_to_rad(-turn_degrees)), Vector2.ZERO)
	for other: Vector2 in [Vector2(width, 0.0), Vector2(0.0, width), Vector2(width, width)]:
		reach = reach.expand((corner + other).rotated(deg_to_rad(-turn_degrees)))
	reach = reach.grow(wander + _STEP)
	for row: int in range(floori(reach.position.y / size.y), floori(reach.end.y / size.y) + 1):
		var shift: float = shift_of(row)
		for column: int in range(floori((reach.position.x + shift) / size.x), floori((reach.end.x + shift) / size.x) + 1):
			var from: Vector2 = Vector2(float(column) * size.x - shift, float(row) * size.y)
			_build_edge(out, side_kind(column, row), from, from + Vector2(0.0, size.y), hash(Vector3i(column, row, 0)))
			_build_edge(out, end_kind(column, row), from, from + Vector2(size.x, 0.0), hash(Vector3i(column, row, 1)))
	if out.vertices.is_empty():
		return []
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out.vertices
	arrays[Mesh.ARRAY_NORMAL] = out.normals
	arrays[Mesh.ARRAY_COLOR] = out.colours
	arrays[Mesh.ARRAY_TEX_UV] = out.uvs
	arrays[Mesh.ARRAY_INDEX] = out.indices
	return arrays


## One border, between two corners in the pattern.
func _build_edge(out: _Edges, kind: Kind, from: Vector2, to: Vector2, salt: int) -> void:
	if kind == Kind.NONE:
		return
	var middle: Vector2 = from_field((from + to) * 0.5)
	if not out.square.grow(from.distance_to(to) * 0.5 + wander * 2.0).has_point(middle):
		return
	var count: int = maxi(ceili(from.distance_to(to) / _STEP), 1)
	var points: PackedVector2Array = PackedVector2Array()
	points.resize(count + 3) # One more at each end, for the direction there.
	var turn: Vector2 = Vector2.from_angle(deg_to_rad(turn_degrees))
	var stride: Vector2 = (to - from) / float(count)
	var ahead: Vector2 = _turned(stride, turn)
	var guess: Vector2 = from_field(from - stride)
	points[0] = guess
	for i: int in range(1, count + 3):
		points[i] = _from_field_near(from + stride * float(i - 1), turn, guess + ahead)
		guess = points[i]
	var stands: Dictionary = {} # Length -> whether it is built, looked up only where needed.
	for i: int in count:
		if not out.square.has_point((points[i + 1] + points[i + 2]) * 0.5):
			continue
		if not _stands(out, points, i, count, stands):
			continue
		_add_length(out, kind, points, i, salt,
				not _stands(out, points, i - 1, count, stands), not _stands(out, points, i + 1, count, stands))


## Whether fields reach this length of a border: none on a road, in a wood, on a steep bank...
func _stands(out: _Edges, points: PackedVector2Array, i: int, count: int, known: Dictionary) -> bool:
	if i < 0 or i >= count:
		return false
	if not known.has(i):
		var at: Vector2 = (points[i + 1] + points[i + 2]) * 0.5
		var h: float = out.recipe.height(at.x, at.y)
		var slope_x: float = out.recipe.height(at.x + 15.0, at.y) - h
		var slope_z: float = out.recipe.height(at.x, at.y + 15.0) - h
		known[i] = out.recipe.field_cover(at.x, at.y, h, 15.0 / sqrt(slope_x * slope_x + slope_z * slope_z + 225.0)) > 0.5
	return known[i]


func _add_length(out: _Edges, kind: Kind, points: PackedVector2Array, i: int, salt: int, starts: bool, ends: bool) -> void:
	var hedge: bool = kind == Kind.HEDGE
	var profile: Array[Vector4] = _HEDGE if hedge else _WALL
	var wide: float = hedge_width if hedge else wall_width
	var high: float = hedge_height if hedge else wall_height
	var uneven: float = 0.2 if hedge else 0.06
	var first: int = out.vertices.size()
	for end: int in 2:
		var at: Vector2 = points[i + 1 + end]
		var along: Vector2 = (points[i + 2 + end] - points[i + end]).normalized()
		var across: Vector2 = Vector2(-along.y, along.x)
		var seen_at: int = salt + i + end # The two lengths that meet here get the same numbers.
		var w: float = wide * (1.0 + uneven * (hash_of(seen_at, 5) * 2.0 - 1.0))
		var h: float = high * (1.0 + uneven * (hash_of(seen_at, 6) * 2.0 - 1.0))
		var spot: Vector2 = at - out.square.position
		var base: float = out.ground.call(spot.x, spot.y)
		for k: int in profile.size():
			var p: Vector4 = profile[k]
			var side: Vector2 = spot + across * p.x * w
			out.vertices.append(Vector3(side.x, base + (p.y * h if p.y > 0.0 else -_SINK), side.y))
			out.normals.append(Vector3(across.x * p.z, p.w, across.y * p.z).normalized())
			out.colours.append(Color(0.0 if hedge else 1.0, p.y, 0.0))
			# Metres along the border and round the cross-section.
			var up: float = p.y * h if p.y > 0.0 else -_SINK
			if k == profile.size() >> 1: # The far side of the top.
				up += (p.x - profile[k - 1].x) * w
			out.uvs.append(Vector2(float(i + end) * _STEP, up))
	var ring: int = profile.size()
	for strip: int in range(0, ring, 2):
		var a: int = first + strip
		var b: int = a + ring
		out.indices.append_array([a, b, a + 1, a + 1, b, b + 1])
	if starts:
		_add_cap(out, first, ring, -1.0)
	if ends:
		_add_cap(out, first + ring, ring, 1.0)


## Closes an open end with the cross-section there.
func _add_cap(out: _Edges, from: int, ring: int, way: float) -> void:
	var across: Vector3 = (out.vertices[from + ring - 1] - out.vertices[from]).normalized()
	var facing: Vector3 = across.cross(Vector3.UP).normalized() * -way
	var first: int = out.vertices.size()
	var from_side: Vector3 = out.vertices[from]
	for k: int in ring:
		out.vertices.append(out.vertices[from + k])
		out.normals.append(facing)
		out.colours.append(out.colours[from + k])
		out.uvs.append(Vector2(from_side.distance_to(Vector3(out.vertices[from + k].x, from_side.y, out.vertices[from + k].z)), out.vertices[from + k].y - from_side.y - _SINK))
	for k: int in range(1, ring - 1):
		if way > 0.0:
			out.indices.append_array([first, first + k + 1, first + k])
		else:
			out.indices.append_array([first, first + k, first + k + 1])


## What build_edges() fills in as it goes.
class _Edges:
	var recipe: NoiseTerrainSettings
	var square: Rect2
	var ground: Callable
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colours: PackedColorArray = PackedColorArray()
	var uvs: PackedVector2Array = PackedVector2Array()
	var indices: PackedInt32Array = PackedInt32Array()
