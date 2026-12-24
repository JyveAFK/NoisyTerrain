extends RefCounted
## For the tests: looks at which pieces of which cells are really switched on, not at what NoiseTerrain planned, and
## finds land that is drawn twice or not at all.


## x = squares drawn twice, y = big cells that are built but not covered from edge to edge, z = cells drawn in part.
static func find_faults(terrain: NoiseTerrain) -> Vector3i:
	var doubles: int = 0
	var in_part: int = 0
	var area: Dictionary = {} # Big cell -> how much of it is covered: 1 = all.
	for key: Vector3i in terrain._nodes:
		var cell: MeshInstance3D = terrain._nodes[key]
		if not cell.visible:
			continue
		var root: Vector3i = NoiseTerrain._root_of(key)
		var squares: Array[Vector3i] = _drawn_squares(terrain, key)
		in_part += int(squares[0] != key)
		area[root] = area.get(root, 0.0) + squares.size() / pow(4.0, squares[0].x)
		var k: Vector3i = key
		while k.x > 0:
			k = NoiseTerrain._parent(k)
			if not terrain._nodes.has(k) or not terrain._nodes[k].visible:
				continue
			for square: Vector3i in squares:
				doubles += int(_draws_in(terrain, k, square))
	var holes: int = 0
	for root: Vector3i in terrain._base:
		holes += int(terrain._nodes.has(root) and not is_equal_approx(area.get(root, 0.0), 1.0))
	return Vector3i(doubles, holes, in_part)


## The cell drawn at a place, in metres from the world's origin, or (-1, 0, 0).
static func cell_at(terrain: NoiseTerrain, x: float, z: float) -> Vector3i:
	var found: Array[Vector3i] = cells_at(terrain, x, z)
	return Vector3i(-1, 0, 0) if found.is_empty() else found[-1]


## Every cell drawn at a place, coarsest first. There should be one.
static func cells_at(terrain: NoiseTerrain, x: float, z: float) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for level: int in terrain.max_lod + 1:
		var size: float = terrain.settings.cell_size / float(1 << level)
		var key: Vector3i = Vector3i(level, floori(x / size), floori(z / size))
		if terrain._nodes.has(key) and terrain._nodes[key].visible:
			var finer: float = size / float(1 << terrain._cuts)
			if _draws_in(terrain, key, Vector3i(level + terrain._cuts, floori(x / finer), floori(z / finer))):
				out.append(key)
	return out


## The cell itself if all of it is drawn, or else each piece that is.
static func _drawn_squares(terrain: NoiseTerrain, key: Vector3i) -> Array[Vector3i]:
	var pieces: PackedByteArray = terrain._nodes[key].get_meta("pieces", terrain._all_pieces)
	if pieces == terrain._all_pieces:
		return [key]
	var out: Array[Vector3i] = []
	for i: int in pieces.size():
		if pieces[i] == 1:
			out.append(Vector3i(key.x + terrain._cuts, (key.y << terrain._cuts) + (i & ((1 << terrain._cuts) - 1)), (key.z << terrain._cuts) + (i >> terrain._cuts)))
	return out


## Whether a cell is drawn anywhere in a smaller square.
static func _draws_in(terrain: NoiseTerrain, key: Vector3i, square: Vector3i) -> bool:
	var pieces: PackedByteArray = terrain._nodes[key].get_meta("pieces", terrain._all_pieces)
	if pieces == terrain._all_pieces:
		return true
	var d: int = square.x - key.x - terrain._cuts
	for piece: Vector3i in _drawn_squares(terrain, key):
		if (d >= 0 and Vector3i(piece.x, square.y >> d, square.z >> d) == piece) or (d < 0 and Vector3i(square.x, piece.y >> -d, piece.z >> -d) == square):
			return true
	return false
