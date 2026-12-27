extends SceneTree
## Building without worker threads, as on most web pages: a cell made a few rows at a time over many frames is exactly
## the one made in one go, and no frame spends much more than its budget on it. Fails with an exit code.
## Run: godot --headless --path . -s tools/no_threads_test.gd

const BUDGET_MS: float = 1.0
const MOST_MS: float = 6.0 ## One step can run over the budget, by a row of trees or by making the mesh. (3 ms or less when written.)
const KEYS: Array[Vector3i] = [Vector3i(0, 0, 0), Vector3i(2, 1, 1), Vector3i(4, 2, 5), Vector3i(5, 4, 6), Vector3i(5, 0, 11)]

var _failures: int = 0


func _init() -> void:
	_run.call_deferred()


func _expect(good: bool, what: String) -> void:
	print("%s: %s" % ["ok" if good else "WRONG", what])
	if not good:
		_failures += 1


func _run() -> void:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = load("res://demo/terrain_settings.tres")
	terrain.use_threads = false
	terrain.set_process(false)
	root.add_child(terrain)
	while terrain.start_stage < 3 or not terrain._started:
		await process_frame
	terrain._outline_built = true # Past the first cells, which may take longer.
	terrain.main_thread_budget_ms = BUDGET_MS
	var trees: int = 0
	var most_frames: int = 0
	var took: PackedFloat32Array = PackedFloat32Array()
	for key: Vector3i in KEYS:
		terrain._results.clear()
		terrain._build(key)
		_expect(terrain._results.size() == 1, "%s in one go is made at once" % key)
		var whole: Dictionary = terrain._results.pop_back()
		terrain._queue.append(key)
		var frames: int = 0
		while terrain._results.is_empty() and frames < 1000:
			var start: int = Time.get_ticks_usec()
			terrain._start_jobs()
			took.append(float(Time.get_ticks_usec() - start) / 1000.0)
			frames += 1
		var pieces: Dictionary = terrain._results.pop_back() if not terrain._results.is_empty() else {}
		_expect(not pieces.is_empty() and _same(whole, pieces), "%s in steps, over %d frames, is the same cell with %d trees" % [key, frames, whole.tree_count])
		trees += int(whole.tree_count)
		most_frames = maxi(most_frames, frames)
	_expect(trees > 0 and most_frames > 3, "the cells had trees, and took more than 3 frames")
	took.sort()
	var usual_worst: float = took[floori(float(took.size() - 1) * 0.95)] # (Not the very worst: the computer may be busy.)
	_expect(usual_worst < MOST_MS, "95%% of frames spent under %.1f ms building, with %.0f ms allowed; the worst %.1f ms" % [usual_worst, BUDGET_MS, took[took.size() - 1]])
	print("no threads test: %s" % ("PASSED" if _failures == 0 else "%d FAILED" % _failures))
	terrain.queue_free()
	quit(1 if _failures > 0 else 0)


func _same(one: Dictionary, other: Dictionary) -> bool:
	return var_to_bytes(one.mesh.surface_get_arrays(0)) == var_to_bytes(other.mesh.surface_get_arrays(0)) and one.tree_buffer == other.tree_buffer
