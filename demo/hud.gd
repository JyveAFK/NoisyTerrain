extends Label
## On-screen read-out: frame rate, position, cells on screen and streaming progress.

@export var terrain: NoiseTerrain
@export var camera: Camera3D

var _done: int = 0
var _total: int = 0


func _ready() -> void:
	if terrain != null:
		terrain.progress.connect(func(done: int, total: int) -> void:
			_done = done
			_total = total)


func _process(_delta: float) -> void:
	if terrain == null or camera == null:
		return
	var w: Vector3 = terrain.to_world(camera.global_position)
	var state: String = "ready"
	if terrain.is_loading():
		state = "building cells %d / %d (%d%%)" % [_done, _total, floori(100.0 * _done / maxi(_total, 1))]
	text = "%d fps   %s\nposition %.0f, %.0f   height %.0f m   speed %.0f m/s\ncells on screen %d   waiting %d   kept %d (%.0f MB)   built %d\nbuilding %d of %d at once (target %s)   late frames %d\nRight mouse or Tab: look   WASD QE: fly   Shift: fast   Wheel: speed" % [
		Engine.get_frames_per_second(), state, w.x, w.z, w.y, camera.speed,
		terrain.get_cell_count(), terrain.get_pending_count(), terrain.get_cached_count(), terrain.get_cache_mb(), terrain.get_build_count(),
		terrain.get_builder_count(), terrain.get_max_builders(),
		"%d fps" % terrain.target_fps if terrain.target_fps > 0 else "off", terrain.get_late_frame_count()]
