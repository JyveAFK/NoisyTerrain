extends SceneTree
## Impostor benchmark: bakes a tree, prints the shading cost of each card layout, counts the
## fragments a test forest really runs from a few camera spots, and sweeps views per axis
## against image quality. Needs a display (it renders):
##   godot --path . -s tools/impostor_bench.gd -- [--tree=0..3 | --tree=res://my_tree.tres]
##        [--views=8] [--tile=128] [--slices=8] [--tris=4] [--count=4000] [--no-sweep]
## Trees: 0 NoiseTerrain conifer, 1 palm, 2 broadleaf, 3 tall pine. GPU times are only printed
## with --gpu (they mean nothing on a software renderer).

var opts: Dictionary = {"tree": "1", "views": 8, "tile": 128, "slices": 8, "tris": 4, "count": 4000, "sweep": true, "gpu": false}


func _init() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a == "--no-sweep":
			opts.sweep = false
		elif a == "--gpu":
			opts.gpu = true
		elif a.begins_with("--") and a.contains("="):
			var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
			opts[kv[0]] = kv[1] if kv[0] == "tree" else int(kv[1])
	_run.call_deferred()


func _tree() -> Mesh:
	var t: String = opts.tree
	if t.is_valid_int():
		return ImpostorTestTrees.preset(int(t))
	return ImpostorTestTrees.load_tree(t)


func _bake(mesh: Mesh, views: int, tile: int, triangles: int) -> TreeImpostor:
	var baker: TreeImpostorBaker = TreeImpostorBaker.new()
	baker.views = views
	baker.tile_size = tile
	baker.slices = opts.slices
	baker.triangles = triangles
	return await baker.bake(mesh, root)


func _run() -> void:
	var mesh: Mesh = _tree()
	if mesh == null:
		print("Could not load the tree ", opts.tree)
		quit(1)
		return
	print("== Tree: %s, %d views per axis, %d px tiles, %d bands, %d triangles" % [
		ImpostorTestTrees.PRESETS[int(opts.tree)] if String(opts.tree).is_valid_int() else opts.tree,
		opts.views, opts.tile, opts.slices, opts.tris])
	var imp: TreeImpostor = await _bake(mesh, opts.views, opts.tile, opts.tris)
	if imp == null:
		print("Bake failed (needs a display).")
		quit(1)
		return
	print("Baked in %.2f s: atlas %d px (%.1f MB with mips), %d views, about %.0f degrees apart" % [
		imp.bake_seconds, imp.views * imp.tile_size, imp.atlas_mb(), imp.frame_count(), imp.view_step_degrees()])

	# Shading cost per tree, by height on screen.
	var heights: Array = [16, 32, 64, 128, 256]
	print("\n== Shading cost of one tree (2x2-quad lanes the GPU runs; % of the full quad in brackets)")
	print("Layout            tris   16 px        32 px        64 px        128 px        256 px     tree covers")
	var costs: Array = imp.shading_cost(heights)
	var full: Dictionary = costs[0]
	for c: Dictionary in costs:
		var line: String = "%-16s %4d " % [c.name, c.triangles]
		for h: int in heights.size():
			line += " %7.0f (%3.0f%%)" % [c.lanes[h], 100.0 * c.lanes[h] / full.lanes[h]]
		line += "   %.0f%% of lanes at 64 px" % [100.0 * c.opaque[2] / maxf(c.lanes[2], 1.0)]
		print(line)
	# One triangle as a layout of its own.
	if opts.tris != 1:
		var one: TreeImpostor = await _bake(mesh, opts.views, opts.tile, 1)
		var c1: Dictionary = one.shading_cost(heights)[TreeImpostor.Layout.TRIANGLES]
		var line: String = "%-16s %4d " % [c1.name, c1.triangles]
		for h: int in heights.size():
			line += " %7.0f (%3.0f%%)" % [c1.lanes[h], 100.0 * c1.lanes[h] / full.lanes[h]]
		print(line)

	if NoiseTerrain.is_compatibility_renderer():
		print("\n(Fragment counts need the Forward+ renderer; skipped.)")
	else:
		await _forest_counts(imp)
	await _sweep(mesh)
	quit()


## Real fragment counts in a forest, from a few camera spots.
func _forest_counts(imp: TreeImpostor) -> void:
	var view: SubViewport = SubViewport.new()
	view.size = Vector2i(960, 540)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var forest: ImpostorForest = ImpostorForest.new()
	view.add_child(forest)
	forest.plant(opts.count, 6.0, 14.0, 25.0)
	var cam: Camera3D = Camera3D.new()
	cam.cull_mask = 1
	cam.far = 4000.0
	view.add_child(cam)
	cam.current = true
	var r: float = forest.radius
	var spots: Dictionary = {
		"ground, inside": [Vector3(r * 0.2, 1.7, 0.0), Vector3(-r, 4.0, r * 0.3)],
		"over the canopy": [Vector3(-r * 1.1, 30.0, -r * 0.2), Vector3(0, 0, 0)],
		"aerial": [Vector3(-r * 0.8, r * 1.0, -r * 0.4), Vector3(0, 0, 0)],
		"far, low": [Vector3(-r * 3.0, 20.0, 0.0), Vector3(0, 10.0, 0)],
	}
	var configs: Array = [
		[TreeImpostor.Layout.FULL_QUAD, 0], [TreeImpostor.Layout.TIGHT_QUAD, 0],
		[TreeImpostor.Layout.BANDS, 0], [TreeImpostor.Layout.BANDS, 2],
		[TreeImpostor.Layout.TRIANGLES, 0],
	]
	print("\n== Forest of %d trees (%d interior), %.0f m across, 960x540. Fragments run for the trees, in thousands; %% of the full quad; share that lands on the tree" % [
		forest.tree_count, forest.interior_count, r * 2.0])
	var rid: RID = view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for spot: String in spots:
		cam.look_at_from_position(spots[spot][0], spots[spot][1], Vector3.UP)
		print("-- %s" % spot)
		var base: float = 0.0
		for cfg: Array in configs:
			forest.use(imp, cfg[0], true)
			forest.set_drop(cfg[1], 40.0)
			var res: Dictionary = await forest.count_fragments(cam, view.size)
			if base == 0.0:
				base = res.fragments
			var gpu: String = ""
			if opts.gpu:
				var ms: float = 0.0
				for f: int in 30:
					await RenderingServer.frame_post_draw
					ms += RenderingServer.viewport_get_measured_render_time_gpu(rid)
				gpu = ", GPU %.2f ms" % (ms / 30.0)
			print("   %-26s %8.0fk  (%3.0f%%)  on tree %3.0f%%, %4.1f layers per touched pixel%s" % [
				imp.layouts[cfg[0]].name + (" + drop %d interior" % cfg[1] if cfg[1] > 0 else ""),
				res.fragments / 1000.0, 100.0 * res.fragments / base,
				100.0 * res.covering / maxf(res.fragments, 1.0), res.fragments / maxf(res.touched, 1.0), gpu])
	view.queue_free()


func _sweep(mesh: Mesh) -> void:
	if opts.sweep:
		print("\n== Views per axis: bake, memory and how close it looks to the real tree (blended, %d bands)" % opts.slices)
		print("views  frames  step   tile  atlas      MB   bake s   match   colour err   (fixed 2048 atlas)")
		for g: int in [4, 6, 8, 10, 12, 16]:
			var tile: int = floori(2048.0 / g)
			var sweep: TreeImpostor = await _bake(mesh, g, tile, opts.tris)
			var q: Dictionary = await ImpostorQuality.measure(sweep, mesh, root, TreeImpostor.Layout.BANDS, true)
			var qn: Dictionary = await ImpostorQuality.measure(sweep, mesh, root, TreeImpostor.Layout.BANDS, false)
			print("%5d  %6d  %4.0f°  %4d  %5d  %6.1f   %6.2f   %5.1f%%   %5.1f%%      nearest only: %5.1f%% / %4.1f%%" % [
				g, g * g, sweep.view_step_degrees(), tile, g * tile, sweep.atlas_mb(), sweep.bake_seconds,
				q.match, q.colour_error, qn.match, qn.colour_error])
