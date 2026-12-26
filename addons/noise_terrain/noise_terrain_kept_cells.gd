class_name NoiseTerrainKeptCells
extends RefCounted
## Finished terrain cells, held outside the scene so that they outlive their NoiseTerrain: give the same one to the
## next terrain with the very same land (NoiseTerrain.kept_cells) and it loads quickly. In memory only.
##
## The first cells are the ones kept: those around the place where you start, which a loading screen waits for. Once
## max_mb is reached, no more are added.

## The most to hold, in megabytes of mesh and tree data (an estimate).
var max_mb: float = 100.0

var _cells: Dictionary = {} # Vector3i (lod, x, z) -> Dictionary, as NoiseTerrain._build() makes them.
var _sizes: Dictionary = {} # Vector3i -> bytes
var _bytes: int = 0


## The finished cell, or an empty Dictionary if it isn't here.
func get_cell(key: Vector3i) -> Dictionary:
	return _cells.get(key, {})


## Holds on to a finished cell, in place of an older one for the same spot, if there is room.
func keep(cell: Dictionary, bytes: int) -> void:
	var key: Vector3i = cell.key
	var total: int = _bytes - int(_sizes.get(key, 0)) + bytes
	if total > int(max_mb * 1048576.0):
		return
	_cells[key] = cell
	_sizes[key] = bytes
	_bytes = total


func get_count() -> int:
	return _cells.size()


func get_mb() -> float:
	return float(_bytes) / 1048576.0
