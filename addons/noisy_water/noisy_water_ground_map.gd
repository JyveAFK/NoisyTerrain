class_name NoisyWaterGroundMap
extends RefCounted
## Water depth over the ground round the camera, kept in a small texture for the water shader and as numbers for
## floating objects. The texture wraps round: when the camera moves, only the new edge is read from the ground.

const CELLS: int = 128
const HALF: int = 64
const MOST: float = 100.0 ## Depths are kept within this many metres either way, where half floats are fine enough.

var cell: float = 2.0 ## Metres.
var texture: ImageTexture
var ready: bool = false

var _read: Callable # (world x, world z) -> depth
var _depths: PackedFloat32Array = PackedFloat32Array()
var _bytes: PackedByteArray = PackedByteArray()
var _corner: Vector2i = Vector2i.ZERO # World square of the lowest corner that is held.
var _filling: int = 0 # Next square of a full fill, or of the row or column being added.
var _adding: Vector2i = Vector2i.ZERO # Which way the row or column being added lies.
var _image: Image


func _init(cell_size: float, read: Callable) -> void:
	cell = cell_size
	_read = read
	_depths.resize(CELLS * CELLS)
	_bytes.resize(CELLS * CELLS * 2)
	_image = Image.create_from_data(CELLS, CELLS, false, Image.FORMAT_RH, _bytes)
	texture = ImageTexture.create_from_image(_image)


func size() -> float:
	return cell * float(CELLS)


## Centre of what is held, as a world position.
func centre() -> Vector2:
	return Vector2(float(_corner.x + HALF) * cell, float(_corner.y + HALF) * cell)


## Reads everything again, for when the water level or the ground has changed.
func refresh() -> void:
	ready = false
	_filling = 0


## Moves towards a world position, reading ground for at most budget_usec. Returns true if anything changed.
func follow(x: float, z: float, budget_usec: int) -> bool:
	var stop_at: int = Time.get_ticks_usec() + budget_usec
	var want: Vector2i = Vector2i(floori(x / cell) - HALF, floori(z / cell) - HALF)
	var off: Vector2i = want - _corner
	if absi(off.x) > HALF or absi(off.y) > HALF:
		refresh()
	if not ready:
		if _filling == 0:
			_corner = want
		while _filling < CELLS * CELLS:
			var row: int = floori(float(_filling) / float(CELLS))
			_store(_corner.x + _filling - row * CELLS, _corner.y + row)
			_filling += 1
			if (_filling & 15) == 0 and Time.get_ticks_usec() > stop_at:
				return false
		_filling = 0
		ready = true
		_upload()
		return true
	# One row or column at a time. The one it replaces is on the far side, where the map has already faded out.
	var changed: bool = false
	while (_corner != want or _filling > 0) and Time.get_ticks_usec() < stop_at:
		if _filling == 0: # One that was started is finished first, even if the camera has turned back.
			off = want - _corner
			_adding = Vector2i(signi(off.x), 0) if off.x != 0 else Vector2i(0, signi(off.y))
		var along_x: bool = _adding.x != 0
		var step: int = _adding.x + _adding.y
		var line: int = (_corner.x if along_x else _corner.y) + (CELLS if step > 0 else -1)
		while _filling < CELLS:
			if along_x:
				_store(line, _corner.y + _filling)
			else:
				_store(_corner.x + _filling, line)
			_filling += 1
			if (_filling & 15) == 0 and _filling < CELLS and Time.get_ticks_usec() > stop_at:
				if changed:
					_upload()
				return changed
		_filling = 0
		_corner += _adding
		changed = true
	if changed:
		_upload()
	return changed


## Depth at a world position, smoothed between squares as the texture is.
func depth(x: float, z: float) -> float:
	var u: float = x / cell - 0.5
	var v: float = z / cell - 0.5
	var i: int = floori(u)
	var j: int = floori(v)
	var fx: float = u - float(i)
	var fz: float = v - float(j)
	return lerpf(lerpf(_held(i, j), _held(i + 1, j), fx), lerpf(_held(i, j + 1), _held(i + 1, j + 1), fx), fz)


func _held(i: int, j: int) -> float:
	return _depths[posmod(j, CELLS) * CELLS + posmod(i, CELLS)]


func _store(i: int, j: int) -> void:
	var value: float = clampf(_read.call((float(i) + 0.5) * cell, (float(j) + 0.5) * cell), -MOST, MOST)
	var at: int = posmod(j, CELLS) * CELLS + posmod(i, CELLS)
	_depths[at] = value
	_bytes.encode_half(at * 2, value)


func _upload() -> void:
	_image.set_data(CELLS, CELLS, false, Image.FORMAT_RH, _bytes)
	texture.update(_image)
