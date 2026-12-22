extends SceneTree
## Counts tree "pops" while flying low over forest: a tree whose visibility jumps by more
## than a quarter in one frame (appearing, vanishing, or swapping between model and card).
## Smooth fades change a little each frame and are not counted.
## Run: godot --headless --path . -s tools/tree_pop_test.gd [-- --frames=600 --speed=2 --jobs=0]
## (speed is metres per frame at 60 fps: 2 = 120 m/s, 12 = 720 m/s; jobs 0 = automatic)
## Add --back to fly out for half the frames and back along the same line (reuses kept cells).
## Add --lag for deterministic build lag (no threads, about one cell built per frame).
## Add --fixed-fps 60 before -s so every frame is exactly 1/60 s of game time (time-based
## fade-ins are then judged per real frame; cells get more build time than in real play).

const RANGE: float = 1500.0 # Only trees this close to the target are checked.
const JUMP: float = 0.25

var _cache: Dictionary = {} # MultiMeshInstance3D id -> parsed trees


func _init() -> void:
	_run()


func _run() -> void:
	var frames: int = 600
	var speed: float = 2.0 # Metres per frame (120 m/s at 60 fps).
	var jobs: int = 0
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			frames = int(a.trim_prefix("--frames="))
		if a.begins_with("--speed="):
			speed = float(a.trim_prefix("--speed="))
		if a.begins_with("--jobs="):
			jobs = int(a.trim_prefix("--jobs="))
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.settings = load("res://demo/terrain_settings.tres")
	terrain.max_jobs = jobs
	if OS.get_cmdline_user_args().has("--lag"):
		# Deterministic build lag: no threads, about one cell built per frame.
		terrain.use_threads = false
		terrain.main_thread_budget_ms = 1.0
	var target: Node3D = Node3D.new()
	target.position = Vector3(600.0, 140.0, 1500.0)
	terrain.target = target
	root.add_child(target)
	root.add_child(terrain)
	await process_frame
	while terrain.is_loading():
		await process_frame
	for i: int in 90: # Let start-up fade-ins finish.
		await process_frame
	var fading: bool = terrain.has_method("tree_weights")
	print("tree fades: ", "yes" if fading else "no (old version)")

	var previous: Dictionary = {}
	var centre_now: Vector2 = Vector2.ZERO
	var centre_before: Vector2 = Vector2.ZERO
	var pops: int = 0
	var pop_frames: int = 0
	var peak: int = 0
	var checked: int = 0
	var appear: int = 0
	var vanish: int = 0
	var swap: int = 0
	var out_and_back: bool = OS.get_cmdline_user_args().has("--back")
	var halfway: int = floori(frames / 2.0)
	for f: int in frames:
		if f == halfway:
			print("halfway: %d cells waiting, %d built so far" % [terrain.get_pending_count(), terrain.get_build_count() if terrain.has_method("get_build_count") else -1])
		var direction: float = -1.0 if out_and_back and f >= halfway else 1.0
		target.position += Vector3(speed * 0.3, 0.0, -speed) * direction
		target.position.y = terrain.get_height(target.position.x, target.position.z) + 140.0
		await create_timer(0.0166).timeout
		var now: Dictionary = _visible_trees(terrain, target, fading)
		var w: Vector3 = terrain.to_world(target.position)
		centre_now = Vector2(w.x, w.z)
		var frame_pops: int = 0
		if f > 0:
			var keys: Dictionary = {}
			for k: Vector3i in now:
				keys[k] = true
			for k: Vector3i in previous:
				keys[k] = true
			for k: Vector3i in keys:
				var a: Vector2 = previous.get(k, Vector2.ZERO)
				var b: Vector2 = now.get(k, Vector2.ZERO)
				# Only judge trees well inside the range on both frames, so crossing its edge is not a pop.
				var p: Vector2 = Vector2(k.x, k.y)
				if p.distance_to(centre_before) > RANGE - 50.0 or p.distance_to(centre_now) > RANGE - 50.0:
					continue
				var jump: float = maxf(absf(b.x - a.x), absf(b.y - a.y))
				if jump > JUMP:
					frame_pops += 1
					if a.x + a.y < 0.01:
						appear += 1
					elif b.x + b.y < 0.01:
						vanish += 1
					else:
						swap += 1
			checked += keys.size()
		pops += frame_pops
		if frame_pops >= 20:
			print("frame %d: %d pops, %d cells waiting to build" % [f, frame_pops, terrain.get_pending_count()])
		peak = maxi(peak, frame_pops)
		if frame_pops > 0:
			pop_frames += 1
		previous = now
		centre_before = centre_now
		if f % 100 == 0:
			print("frame %d / %d: %d trees in range, %d pops so far" % [f, frames, now.size(), pops])
	print("RESULT: %d pops over %d frames (%d frames had pops, worst frame %d); appear %d, vanish %d, model/card swap %d; %d tree-frames checked" % [
		pops, frames, pop_frames, peak, appear, vanish, swap, checked])
	quit()


## Trees within RANGE of the target -> Vector2(model visibility, card visibility), keyed by
## world position to the nearest metre, so the same tree in two cells counts as one.
func _visible_trees(terrain: NoiseTerrain, target: Node3D, fading: bool) -> Dictionary:
	var out: Dictionary = {}
	var centre: Vector3 = terrain.to_world(target.position)
	var altitude: float = 0.0
	if fading:
		altitude = terrain.get_lod_altitude()
	for cell: Node in terrain.get_children():
		if not (cell is MeshInstance3D) or not cell.visible or cell.is_queued_for_deletion():
			continue
		var cell_world: Vector3 = terrain.to_world(cell.position)
		for child: Node in cell.get_children():
			if not (child is MultiMeshInstance3D):
				continue
			var trees: Array = _parse(child)
			var fresh_rank: float = 2.0
			var fresh_age: float = 1.0
			if fading:
				fresh_rank = float(child.get_instance_shader_parameter("fresh_rank")) if child.get_instance_shader_parameter("fresh_rank") != null else 2.0
				var born: Variant = child.get_instance_shader_parameter("fresh_time")
				fresh_age = clampf((terrain.get_tree_clock() - float(born)) / 0.35, 0.0, 1.0) if born != null else 1.0
			var is_model: bool = child.material_override == null # Cards (flat or impostor) carry the card material.
			for t: Array in trees:
				var wx: float = cell_world.x + t[0]
				var wz: float = cell_world.z + t[1]
				var dx: float = wx - centre.x
				var dz: float = wz - centre.z
				if dx * dx + dz * dz > RANGE * RANGE:
					continue
				var key: Vector3i = Vector3i(roundi(wx), roundi(wz), 0)
				var w: Vector2 = out.get(key, Vector2.ZERO)
				if fading:
					var weights: Vector2 = terrain.tree_weights(sqrt(dx * dx + dz * dz + altitude * altitude), t[2])
					if t[2] >= fresh_rank:
						weights *= fresh_age
					# Judge what is drawn: dissolved share x drawn area compared with the full tree
					# (see tree_fade_cover and tree_fade_scale in the shader).
					weights = Vector2(_drawn(weights.x), _drawn(weights.y))
					w += Vector2(weights.x, 0.0) if is_model else Vector2(0.0, weights.y)
				else:
					w += Vector2(1.0, 0.0) if is_model else Vector2(0.0, 1.0)
				out[key] = w
	return out


static func _drawn(visibility: float) -> float:
	var size: float = lerpf(0.7, 1.0, visibility)
	return smoothstep(0.0, 0.6, visibility) * size * size


func _parse(instance: MultiMeshInstance3D) -> Array:
	var id: int = instance.get_instance_id()
	if _cache.has(id):
		return _cache[id]
	var mm: MultiMesh = instance.multimesh
	var stride: int = 12 + (4 if mm.use_colors else 0) + (4 if mm.use_custom_data else 0)
	var buffer: PackedFloat32Array = mm.buffer
	var trees: Array = []
	for i: int in mm.instance_count:
		var b: int = i * stride
		var rank: float = buffer[b + stride - 4] if mm.use_custom_data else 0.0
		trees.append([buffer[b + 3], buffer[b + 11], rank])
	_cache[id] = trees
	return trees
