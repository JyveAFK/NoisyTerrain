class_name NoiseTerrainSwap
extends RefCounted
## How NoiseTerrain replaces shown ground with finer or coarser cells (see NoiseTerrain.swap_style).
##
## EASE: the finer cells do all the moving, since only they have the points for it. When a cell
## splits, its smaller cells start in the big cell's shape and ease into their own. When they
## merge, they first ease into the big cell's shape and only then make way for it. Shared edges
## ease on both sides together, so no crack opens. NoiseTerrain._build() stores the shapes.
##
## FADE: the old ground stays a moment longer as a copy (a "ghost") that dissolves pixel by pixel
## while the new ground takes the pixels it gives up.
##
## A big, bare cell gives way in pieces, so either can happen to a part of it.

var style: int = 0 # A NoiseTerrain.SwapStyle.
var seconds: float = 0.5

var masks: bool = false # FADE: pieces of cells are switched off in the shader, not in the mesh.

# Of the last update: NoiseTerrain's _drawn (with the cells themselves in _shown), _cover and _mixed.
var _shown: Dictionary = {} # Vector3i -> MeshInstance3D.
var _drawn: Dictionary = {}
var _cover: Dictionary = {}
var _mixed: Dictionary = {}
var _roots: Dictionary = {} # EASE: the big cells with anything drawn in them.
var _merging: Dictionary = {} # Big cell (Vector3i) -> clock time its smaller cells began easing into it.
var _still_merging: Dictionary = {} # The ones asked about since the last update.
var _was_merging: Dictionary = {} # _merging as it was at the last update.
var _eases: Dictionary = {} # Vector3i -> Ease, for the shown cells.
var _next_free: float = INF # When the first of the cells found to be easing since the last update is done.
var _ghosts: Array[Ghost] = []


## Where a shown cell's shape is coming from and going to, in levels coarser than its own.
class Ease:
	var from: float = 0.0
	var to: float = 0.0
	var start: float = -100.0
	# The same for each eighth of its edges: 4 bits each, as edge_drop in terrain.gdshader.
	var edge_from: Vector4i = Vector4i.ZERO
	var edge_to: Vector4i = Vector4i.ZERO
	var edge_start: Array[Vector4] = [] # One for each eighth, with the four edges in it.
	var done: float = -100.0 # When all of it has arrived.

	func _init() -> void:
		for part: int in NoiseTerrain._EDGE_PARTS:
			edge_start.append(Vector4(-100.0, -100.0, -100.0, -100.0))


class Ghost:
	var node: MeshInstance3D
	var start: float


## EASE: whether smaller, shown cells must stay a little longer, easing into the built cell
## `big` that replaces them. Starts the ease the first time it is asked.
func holds_merge(big: Vector3i, clock: float) -> bool:
	if style != NoiseTerrain.SwapStyle.EASE:
		return false
	if not _merging.has(big):
		_merging[big] = clock
	if clock - float(_merging[big]) >= seconds and not _any_easing(big, clock):
		return false
	_still_merging[big] = true
	return true


## Whether any shown cell in a bigger one is still moving, as the cells beside it can start it off again.
func _any_easing(big: Vector3i, clock: float) -> bool:
	for key: Vector3i in _eases:
		if key.x > big.x and clock < _eases[key].done and _overlap(key, big):
			return true
	return false


## EASE: whether a shown cell or any of its edges is still moving. Nothing may replace it, or a part
## of it, until then: the new cells would start from a shape it does not have yet.
func is_easing(key: Vector3i, clock: float) -> bool:
	if not _eases.has(key) or clock >= _eases[key].done:
		return false
	_next_free = minf(_next_free, _eases[key].done)
	return true


## True when cells have finished easing and what is shown needs sorting out again.
func is_due(clock: float) -> bool:
	if clock >= _next_free:
		return true
	for big: Vector3i in _merging:
		if clock - float(_merging[big]) >= seconds:
			return true
	return false


## Call every frame: clears away ghosts that have dissolved.
func tick(clock: float) -> void:
	while not _ghosts.is_empty() and clock - _ghosts[0].start >= seconds:
		_ghosts[0].node.queue_free()
		_ghosts.pop_front()


## Moves the ghosts with the floating origin.
func shift(offset: Vector3) -> void:
	for ghost: Ghost in _ghosts:
		ghost.node.position -= offset


## Call once the shown cells are settled: starts the eases or fades for whatever changed. drawn, cover and mixed
## are NoiseTerrain's, and must not change afterwards.
func update(nodes: Dictionary, drawn: Dictionary, cover: Dictionary, mixed: Dictionary, clock: float) -> void:
	if style == NoiseTerrain.SwapStyle.INSTANT:
		return
	var before: Dictionary = _shown
	var was_drawn: Dictionary = _drawn
	_shown = {}
	for key: Vector3i in drawn:
		_shown[key] = nodes[key]
	_drawn = drawn
	_next_free = INF
	if style == NoiseTerrain.SwapStyle.EASE:
		for big: Vector3i in _merging.keys():
			if not _still_merging.has(big):
				_merging.erase(big)
		_still_merging = {}
		if not is_same(cover, _cover) or _merging != _was_merging:
			_update_eases(cover, mixed, clock)
		_was_merging = _merging.duplicate()
	else:
		_start_fades(before, was_drawn, clock)
	_cover = cover
	_mixed = mixed


# ---------------------------------------------------------------- ease

func _update_eases(cover: Dictionary, mixed: Dictionary, clock: float) -> void:
	var old: Dictionary = _eases
	_eases = {}
	var roots: Dictionary = {}
	for key: Vector3i in _shown:
		roots[NoiseTerrain._root_of(key)] = true
	for key: Vector3i in _shown:
		var is_new: bool = not old.has(key)
		var state: Ease = Ease.new() if is_new else old[key]
		_eases[key] = state
		var changed: bool = is_new
		var to: float = _drop(key.x - _shape_level(key, cover, _merging))
		if is_new:
			state.from = _drop(key.x - _shape_level(key, _cover, _was_merging))
			state.to = to
			state.start = clock if state.from != to else -100.0
		elif state.to != to:
			state.start = _turn_time(state.from, state.to, to, state.start, clock)
			state.from = state.to
			state.to = to
			changed = true
		for e: int in 4:
			var next: int = _edge_shapes(key, e, cover, mixed, _merging)
			var was: int = _edge_shapes(key, e, _cover, _mixed, _was_merging) if is_new else state.edge_to[e]
			if is_new:
				state.edge_from[e] = was
				state.edge_to[e] = next
			if was == next:
				continue
			changed = true
			# Land that comes into view where there was none has its shape at once, so the edge must too.
			var from_nothing: bool = not is_new and not _roots.has(NoiseTerrain._root_of(key + NoiseTerrain._ACROSS[e]))
			for part: int in NoiseTerrain._EDGE_PARTS:
				var bit: int = part * 4
				var a: int = (was >> bit) & 15
				var b: int = (next >> bit) & 15
				if a == b:
					continue
				if is_new:
					state.edge_start[part][e] = clock
					continue
				var from: int = (state.edge_from[e] >> bit) & 15
				state.edge_start[part][e] = -100.0 if from_nothing else _turn_time(float(from), float(a), float(b), state.edge_start[part][e], clock)
				state.edge_from[e] = (state.edge_from[e] & ~(15 << bit)) | (a << bit)
				state.edge_to[e] = (state.edge_to[e] & ~(15 << bit)) | (b << bit)
		if changed:
			state.done = state.start
			for starts: Vector4 in state.edge_start:
				state.done = maxf(state.done, starts[starts.max_axis_index()])
			state.done += seconds
			_send(_shown[key], state)
	_roots = roots


## How many levels coarser than the cell the ground is (or is easing to) along each eighth of one of its edges:
## that of the cell itself or the one across, whichever is coarser. 4 bits each.
func _edge_shapes(key: Vector3i, e: int, cover: Dictionary, mixed: Dictionary, merging: Dictionary) -> int:
	var beside: Vector3i = key + NoiseTerrain._ACROSS[e]
	if not mixed.has(key) and not mixed.has(beside):
		return 0x11111111 * _edge_drop(key.x, _shape_level(key, cover, merging), _shape_level(beside, cover, merging))
	var out: int = 0
	for part: int in NoiseTerrain._EDGE_PARTS:
		var own: int = _shape_level(NoiseTerrain.part_square(key, e, part), cover, merging)
		var other: int = _shape_level(NoiseTerrain.part_square(beside, e ^ 1, part), cover, merging)
		out |= _edge_drop(key.x, own, other) << (part * 4)
	return out


static func _edge_drop(level: int, own: int, other: int) -> int:
	return clampi(level - mini(own, other), 0, NoiseTerrain._MAX_EDGE_DROP)


## The level whose shape the ground in a square has (or is easing to): that of the shown cell
## there, or of the bigger cell it is merging into. Its own level if finer cells or none are there.
func _shape_level(square: Vector3i, cover: Dictionary, merging: Dictionary) -> int:
	var level: int = square.x
	var k: Vector3i = square
	while true:
		if cover.has(k):
			level = cover[k].x
			if merging.is_empty():
				return level
		if merging.has(k):
			level = mini(level, k.x)
		if k.x == 0:
			return level
		k = NoiseTerrain._parent(k)
	return level


static func _drop(levels: int) -> float:
	return float(clampi(levels, 0, NoiseTerrain._MAX_SHAPE_DROP))


## Start time for a new state. Turning back half way carries on from where the shape is now.
func _turn_time(from: float, to: float, next: float, start: float, clock: float) -> float:
	var done: float = clock - start
	if next == from and from != to and done < seconds:
		return clock - (seconds - done)
	return clock


func _send(cell: MeshInstance3D, state: Ease) -> void:
	cell.set_meta("edge_drop", state.edge_to)
	cell.set_instance_shader_parameter("edge_drop", state.edge_to)
	cell.set_instance_shader_parameter("edge_from", state.edge_from)
	for part: int in state.edge_start.size():
		cell.set_instance_shader_parameter("edge_start_%d" % part, state.edge_start[part])
	var shape: Vector3 = Vector3(state.from, state.to, state.start)
	cell.set_instance_shader_parameter("cell_ease", shape)
	for child: Node in cell.get_children():
		if child is MultiMeshInstance3D: # Its trees ride on the moving ground.
			child.set_instance_shader_parameter("cell_ease", shape)


# ---------------------------------------------------------------- fade

## Draws only these pieces of a cell (see NoiseTerrain._pieces), in the shader.
func mask(cell: MeshInstance3D, part: PackedByteArray) -> void:
	var words: PackedInt32Array = PackedInt32Array() # The shader always has 16 x 16.
	words.resize(8)
	var side: int = roundi(sqrt(part.size()))
	var each: int = roundi(16.0 / side)
	for i: int in 256:
		@warning_ignore("integer_division")
		if part[(i >> 4) / each * side + (i & 15) / each] == 1:
			words[i >> 5] |= 1 << (i & 31)
	cell.set_instance_shader_parameter("pieces_low", Vector4i(words[0], words[1], words[2], words[3]))
	cell.set_instance_shader_parameter("pieces_high", Vector4i(words[4], words[5], words[6], words[7]))
	cell.set_instance_shader_parameter("piece_size", 0.0 if part.count(0) == 0 else cell.mesh.custom_aabb.size.x / 16.0)


func _start_fades(before: Dictionary, was_drawn: Dictionary, clock: float) -> void:
	var gone: Dictionary = {} # Cell -> which of its pieces are no longer drawn.
	for key: Vector3i in before:
		var part: PackedByteArray = was_drawn[key]
		if _drawn.has(key):
			var now: PackedByteArray = _drawn[key]
			if now == part:
				continue
			part = part.duplicate()
			for i: int in part.size():
				part[i] &= 1 - now[i]
		gone[key] = part
	var leaving: Dictionary = {} # The same, but only the pieces a new cell takes over.
	for key: Vector3i in _shown:
		if before.has(key):
			continue
		var replaced: bool = false
		for other: Vector3i in gone:
			if not _overlap(key, other):
				continue
			var part: PackedByteArray = gone[other]
			var taken: PackedByteArray = part.duplicate()
			if key.x > other.x and part.size() > 1:
				var side: int = roundi(sqrt(part.size()))
				taken.fill(0)
				NoiseTerrain.mark_pieces(taken, roundi(log(side) / log(2.0)), other, key)
				for i: int in part.size():
					taken[i] &= part[i]
			if not taken.has(1):
				continue
			replaced = true
			if leaving.has(other):
				for i: int in part.size():
					taken[i] |= leaving[other][i]
			leaving[other] = taken
		var cell: MeshInstance3D = _shown[key]
		# x: 1 fading in, -1 fading out. y: when it began.
		cell.set_instance_shader_parameter("cell_fade", Vector2(1.0, clock) if replaced else Vector2(0.0, 0.0))
	for key: Vector3i in leaving:
		var cell: MeshInstance3D = before[key]
		if leaving[key].has(0) and not masks:
			continue # The mesh no longer has the triangles.
		var ghost: Ghost = Ghost.new()
		ghost.start = clock
		ghost.node = MeshInstance3D.new()
		ghost.node.mesh = cell.mesh
		ghost.node.position = cell.position
		ghost.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ghost.node.set_instance_shader_parameter("edge_drop", cell.get_meta("edge_drop", Vector4i.ZERO))
		ghost.node.set_instance_shader_parameter("cell_fade", Vector2(-1.0, clock))
		if masks:
			mask(ghost.node, leaving[key])
		cell.get_parent().add_child(ghost.node)
		_ghosts.append(ghost)


static func _overlap(a: Vector3i, b: Vector3i) -> bool:
	var fine: Vector3i = a if a.x >= b.x else b
	var big: Vector3i = b if a.x >= b.x else a
	var up: int = fine.x - big.x
	return (fine.y >> up) == big.y and (fine.z >> up) == big.z
