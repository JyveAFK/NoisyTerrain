extends SceneTree
## Checks that cells in front of the camera are built before those behind it.
## Starts the demo world with the camera looking one way and times how long until the
## ground just ahead (and just behind) has its finest cells, with view_priority off (1) and on.
## Run: godot --headless --path . -s tools/view_priority_test.gd


func _init() -> void:
	_run()


func _run() -> void:
	var results: Dictionary = {}
	for priority: float in [1.0, 3.0]:
		results[priority] = await _trial(priority)
	var off: Dictionary = results[1.0]
	var on: Dictionary = results[3.0]
	print("\nview_priority 1 (off): ahead ready after %d cells, behind after %d, all %d" % [off.ahead, off.behind, off.total])
	print("view_priority 3 (on):  ahead ready after %d cells, behind after %d, all %d" % [on.ahead, on.behind, on.total])
	var ok: bool = on.ahead < off.ahead and on.ahead < on.behind
	print("%s: the ground ahead is ready sooner with view priority on" % ("PASSED" if ok else "FAILED"))
	quit(0 if ok else 1)


func _trial(priority: float) -> Dictionary:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = load("res://demo/terrain_settings.tres")
	terrain.trees = false # Tree bakes need a GPU; the order of cells is what is tested.
	terrain.max_jobs = 2
	terrain.view_priority = priority
	# Stand-ins build every coarse cell of the big cell you are in first, ahead or behind (so
	# the big cell can step aside); turn them off to test the view order on its own.
	terrain.stand_in_levels = 0
	var camera: Camera3D = Camera3D.new()
	var at: Vector3 = Vector3(1500.0, 400.0, 1500.0)
	camera.look_at_from_position(at, at + Vector3(1.0, -0.25, 0.0)) # Looking along +x, a little down.
	root.add_child(camera)
	camera.current = true
	terrain.target = camera
	root.add_child(terrain)
	var order: Array = []
	var ahead: Vector2 = Vector2(1500.0 + 500.0, 1500.0)
	var behind: Vector2 = Vector2(1500.0 - 500.0, 1500.0)
	var found: Dictionary = {"ahead": -1, "behind": -1}
	while not terrain._started:
		await process_frame
	await process_frame
	while terrain.is_loading():
		for key: Vector3i in terrain._nodes:
			if not order.has(key):
				order.append(key)
		for name: String in ["ahead", "behind"]:
			if found[name] < 0:
				var p: Vector2 = ahead if name == "ahead" else behind
				var k: Vector3i = _finest_wanted(terrain, p)
				if terrain._nodes.has(k):
					found[name] = order.size()
		await process_frame
	var total: int = order.size()
	for name: String in found:
		if found[name] < 0:
			found[name] = total
	terrain.queue_free()
	camera.queue_free()
	await process_frame
	await process_frame
	return {"ahead": found.ahead, "behind": found.behind, "total": total}


## The wanted cell that covers world point p (the finest one, as wanted cells don't overlap).
func _finest_wanted(terrain: NoiseTerrain, p: Vector2) -> Vector3i:
	for key: Vector3i in terrain._desired:
		var size: float = terrain.settings.cell_size / float(1 << key.x)
		if p.x >= key.y * size and p.x < (key.y + 1) * size and p.y >= key.z * size and p.y < (key.z + 1) * size:
			return key
	return Vector3i(-1, 0, 0)
