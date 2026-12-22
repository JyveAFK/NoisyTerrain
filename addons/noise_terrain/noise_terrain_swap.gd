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

var style: int = 0 # A NoiseTerrain.SwapStyle.
var seconds: float = 0.5

var _shown: Dictionary = {} # Vector3i -> MeshInstance3D: the cells shown after the last update.
var _merging: Dictionary = {} # Big cell (Vector3i) -> clock time its smaller cells began easing into it.
var _still_merging: Dictionary = {} # The ones asked about since the last update.
var _was_merging: Dictionary = {} # _merging as it was at the last update.
var _eases: Dictionary = {} # Vector3i -> Ease, for the shown cells.
var _ghosts: Array[Ghost] = []


## Where a shown cell's shape is coming from and going to, in levels coarser than its own.
class Ease:
	var from: float = 0.0
	var to: float = 0.0
	var start: float = -100.0
	var edge_from: Vector4 = Vector4.ZERO
	var edge_to: Vector4 = Vector4.ZERO
	var edge_start: Vector4 = Vector4(-100.0, -100.0, -100.0, -100.0)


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
	if clock - float(_merging[big]) >= seconds:
		return false
	_still_merging[big] = true
	return true


## Whether smaller cells are still easing into this one (so it must not show yet).
func is_held(big: Vector3i) -> bool:
	return _still_merging.has(big)


## True when a merge has finished easing and the cells need sorting out again.
func is_due(clock: float) -> bool:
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


## Call once the shown cells are settled: starts the eases or fades for whatever changed.
func update(nodes: Dictionary, clock: float) -> void:
	if style == NoiseTerrain.SwapStyle.INSTANT:
		return
	var before: Dictionary = _shown
	_shown = {}
	for key: Vector3i in nodes:
		var cell: MeshInstance3D = nodes[key]
		if cell.visible:
			_shown[key] = cell
	if style == NoiseTerrain.SwapStyle.EASE:
		for big: Vector3i in _merging.keys():
			if not _still_merging.has(big):
				_merging.erase(big)
		_still_merging = {}
		_update_eases(before, clock)
		_was_merging = _merging.duplicate()
	else:
		_start_fades(before, clock)


# ---------------------------------------------------------------- ease

func _update_eases(before: Dictionary, clock: float) -> void:
	var sides: Array[Vector2i] = [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]
	var old: Dictionary = _eases
	_eases = {}
	for key: Vector3i in _shown:
		var is_new: bool = not old.has(key)
		var state: Ease = Ease.new() if is_new else old[key]
		_eases[key] = state
		var changed: bool = is_new
		var level: int = _shape_level(key, _shown, _merging)
		var to: float = _drop(key.x - level)
		var old_level: int = _shape_level(key, before, _was_merging)
		if is_new:
			state.from = _drop(key.x - old_level)
			state.to = to
			state.start = clock if state.from != to else -100.0
		elif state.to != to:
			state.start = _turn_time(state.from, state.to, to, state.start, clock)
			state.from = state.to
			state.to = to
			changed = true
		for e: int in 4:
			var beside: Vector3i = Vector3i(key.x, key.y + sides[e].x, key.z + sides[e].y)
			var edge: float = _drop(key.x - mini(level, _shape_level(beside, _shown, _merging)))
			if is_new:
				state.edge_from[e] = _drop(key.x - mini(old_level, _shape_level(beside, before, _was_merging)))
				state.edge_to[e] = edge
				state.edge_start[e] = clock if state.edge_from[e] != edge else -100.0
			elif state.edge_to[e] != edge:
				state.edge_start[e] = _turn_time(state.edge_from[e], state.edge_to[e], edge, state.edge_start[e], clock)
				state.edge_from[e] = state.edge_to[e]
				state.edge_to[e] = edge
				changed = true
		if changed:
			_send(_shown[key], state)


## The level whose shape the ground at `key` has (or is easing to): that of the shown cell
## there, or of the bigger cell it is merging into. Its own level if finer cells or none are there.
func _shape_level(key: Vector3i, shown: Dictionary, merging: Dictionary) -> int:
	var level: int = key.x
	var k: Vector3i = key
	while true:
		if shown.has(k) or merging.has(k):
			level = k.x
		if k.x == 0:
			return level
		k = NoiseTerrain._parent(k)
	return level


static func _drop(levels: int) -> float:
	return float(clampi(levels, 0, NoiseTerrain._MAX_EDGE_DROP))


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
	cell.set_instance_shader_parameter("edge_start", state.edge_start)
	var shape: Vector3 = Vector3(state.from, state.to, state.start)
	cell.set_instance_shader_parameter("cell_ease", shape)
	for child: Node in cell.get_children():
		if child is MultiMeshInstance3D: # Its trees ride on the moving ground.
			child.set_instance_shader_parameter("cell_ease", shape)


# ---------------------------------------------------------------- fade

func _start_fades(before: Dictionary, clock: float) -> void:
	var gone: Dictionary = {}
	for key: Vector3i in before:
		if not _shown.has(key):
			gone[key] = true
	var fresh: Dictionary = {}
	for key: Vector3i in _shown:
		if not before.has(key):
			fresh[key] = true
	var leaving: Dictionary = {}
	for key: Vector3i in fresh:
		var replaced: bool = false
		for other: Vector3i in gone:
			if _overlap(key, other):
				leaving[other] = true
				replaced = true
		var cell: MeshInstance3D = _shown[key]
		# x: 1 fading in, -1 fading out. y: when it began.
		cell.set_instance_shader_parameter("cell_fade", Vector2(1.0, clock) if replaced else Vector2(0.0, 0.0))
	for key: Vector3i in leaving:
		var cell: MeshInstance3D = before[key]
		var ghost: Ghost = Ghost.new()
		ghost.start = clock
		ghost.node = MeshInstance3D.new()
		ghost.node.mesh = cell.mesh
		ghost.node.position = cell.position
		ghost.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ghost.node.set_instance_shader_parameter("edge_drop", cell.get_meta("edge_drop", Vector4.ZERO))
		ghost.node.set_instance_shader_parameter("cell_fade", Vector2(-1.0, clock))
		cell.get_parent().add_child(ghost.node)
		_ghosts.append(ghost)


static func _overlap(a: Vector3i, b: Vector3i) -> bool:
	var fine: Vector3i = a if a.x >= b.x else b
	var big: Vector3i = b if a.x >= b.x else a
	var up: int = fine.x - big.x
	return (fine.y >> up) == big.y and (fine.z >> up) == big.z
