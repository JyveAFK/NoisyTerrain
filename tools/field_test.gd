extends SceneTree
## Headless checks of farm fields (NoiseTerrainFields) and the hedges and walls on their borders:
##  - the pattern turns back into world positions, and the ground shader has the same numbers in it,
##  - a cell holds exactly the hedges and walls of the four smaller cells in it, so none are missing or doubled,
##  - they stand on the drawn ground, only where field_cover() says, and as often as asked,
##  - without fields nothing is added.
## What it looks like: tools/screenshot.gd -- --fields
## Run: godot --headless --path . -s tools/field_test.gd


## Rolling farmland, with a road's width kept clear.
class Farmland extends NoiseTerrainSettings:
	func _noise_height(x: float, z: float) -> float:
		return 30.0 + sin(x * 0.01) * 4.0 + cos(z * 0.013) * 3.0

	func moisture(_x: float, _z: float) -> float:
		return 0.45

	func field_cover(x: float, _z: float, _h: float, _normal_y: float) -> float:
		return 0.0 if absf(x - 700.0) < 12.0 else 1.0


var _failures: int = 0


func _init() -> void:
	_run()


func _run() -> void:
	var fields: NoiseTerrainFields = NoiseTerrainFields.new()
	var worst: float = 0.0
	for i: int in 200:
		var at: Vector2 = Vector2(float(i) * 317.0 - 30000.0, float(i) * -211.0 + 9000.0)
		worst = maxf(worst, fields.from_field(fields.to_field(at)).distance_to(at))
	_check(worst < 0.05, "pattern and back: %.4f m off at most" % worst)

	var code: String = FileAccess.get_file_as_string("res://addons/noise_terrain/shaders/fields.gdshaderinc")
	var missing: PackedStringArray = PackedStringArray()
	for number: String in ["1597334677u", "3812015801u", "2654435769u", ">> 15u", ">> 13u", "0xFFFFu", "0.0080", "0.0170", "0.0490",
			"0.0290", "0.0165", "0.0090", "0.0270", "0.0500", "+ 3000.0, row + 7000.0", "- 7000.0, upper + 3000.0"]:
		if not code.contains(number):
			missing.append(number)
	_check(missing.is_empty(), "the shader has the same numbers %s" % ", ".join(missing))

	var hedges: int = 0
	var walls: int = 0
	for column: int in 100:
		for row: int in 100:
			var kind: NoiseTerrainFields.Kind = fields.side_kind(column, row)
			hedges += 1 if kind == NoiseTerrainFields.Kind.HEDGE else 0
			walls += 1 if kind == NoiseTerrainFields.Kind.WALL else 0
	_check(absi(hedges - 2000) < 200 and absi(walls - 1000) < 150, "of 10,000 borders %d have a hedge and %d a wall (2,000 and 1,000 wanted)" % [hedges, walls])

	var terrain: NoiseTerrain = await _make_terrain(fields)
	var big: Dictionary = _lengths(terrain, Vector3i(4, 2, 3))
	var small: Dictionary = {}
	var doubled: int = 0
	for z: int in 2:
		for x: int in 2:
			var part: Dictionary = _lengths(terrain, Vector3i(5, 4 + x, 6 + z))
			for spot: Vector2i in part:
				doubled += 1 if small.has(spot) else 0
				small[spot] = part[spot]
	var lost: int = 0
	var on_road: int = 0
	var off_ground: float = 0.0
	for spot: Vector2i in big:
		lost += 0 if small.has(spot) else 1
	for spot: Vector2i in small:
		on_road += 1 if absf(float(spot.x) * 0.1 - 700.0) < 10.0 else 0
		off_ground = maxf(off_ground, absf(float(small[spot]) - terrain.settings.height(float(spot.x) * 0.1, float(spot.y) * 0.1)))
	_check(big.size() > 100 and big.size() == small.size() and lost == 0 and doubled == 0,
			"%d lengths in a cell, %d in the four in it, %d lost, %d doubled" % [big.size(), small.size(), lost, doubled])
	_check(on_road == 0, "%d lengths where no fields are wanted" % on_road)
	_check(off_ground < 0.15, "at most %.2f m off the ground" % off_ground)
	terrain.free()

	terrain = await _make_terrain(null)
	terrain._build(Vector3i(5, 4, 6))
	_check(terrain._results[0].edge_mesh == null and terrain.get_field_material() == null, "nothing without fields")
	terrain.free()
	print("field test: %s" % ("PASSED" if _failures == 0 else "%d FAILED" % _failures))
	quit(0 if _failures == 0 else 1)


func _check(ok: bool, what: String) -> void:
	print("%s: %s" % ["ok" if ok else "WRONG", what])
	_failures += 0 if ok else 1


func _make_terrain(fields: NoiseTerrainFields) -> NoiseTerrain:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.trees = false
	terrain.settings = Farmland.new()
	terrain.fields = fields
	await terrain.settings.prepare()
	terrain._indices = NoiseTerrain._make_indices(terrain.cell_resolution)
	terrain._make_materials()
	return terrain


## The hedge and wall lengths in a cell: middle (world x, z in tenths of a metre) -> height of the ground there.
func _lengths(terrain: NoiseTerrain, key: Vector3i) -> Dictionary:
	terrain._results.clear()
	terrain._build(key)
	var result: Dictionary = terrain._results[0]
	var out: Dictionary = {}
	if result.edge_mesh == null:
		return out
	var arrays: Array = (result.edge_mesh as ArrayMesh).surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var last: int = -1
	for t: int in range(0, indices.size(), 6):
		var a: int = indices[t]
		var ring: int = 6 if colours[a].r > 0.5 else 10
		if a <= last or t + 1 >= indices.size() or indices[t + 1] != a + ring or colours[a].g > 0.01:
			continue # Not the first strip of a length.
		last = a
		var middle: Vector3 = (points[a] + points[a + ring - 1] + points[a + ring] + points[a + ring * 2 - 1]) * 0.25
		out[Vector2i(roundi((middle.x + float(result.x)) * 10.0), roundi((middle.z + float(result.z)) * 10.0))] = middle.y + NoiseTerrainFields._SINK
	return out
