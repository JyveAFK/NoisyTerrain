extends SceneTree
## Renders test shots of the demo to user://shots. Run with a display:
## godot --path . -s tools/screenshot.gd
## Add "-- --quick" for a fast low-detail pass, or "-- --only=start,sky" to pick shots.
## "--clouds=off" and "--cloudheight=1500" test the cloud controls.
## "--view=name:x:y:z:pitch:yaw" renders your own views instead (repeatable).
## "--impostor=0..4" picks the distant tree cards (0 flat card, 3 bands, 4 triangles).
## "--tree-preset=0..6" and "--tree-draw=0..2" pick the built-in tree and how trees are drawn.
## "--tree-mix" mixes tall trees, small trees and shrubs in with it.
## "--surface" adds the detailed ground of demo/terrain_surfaces.tres; "--surface=1" shows its levels, "--surface=2" stand-in tiles.
## "--swap=0..2" picks how cells take over (instant, fade, ease).
## "--patches=1" adds broad patches of colour to the woods.
## "--fields" adds farm fields with hedgerows and stone walls.
## "--atmosphere" turns the atmosphere on, as H does; "--sun=5" sets how many degrees the sun is up.
## "--sdf-clouds" turns the SDF clouds on, as V does.
## "--web-clouds" turns the web clouds on, as B does.
## "--rain=1..4" has the web clouds rain, from drizzle to thunderstorms, as R does.
## "--simple-water" shows the terrain's own water instead of NoisyWater, as N does.
## "--no-text" hides the text of the demo.
## "--mesas" turns the mesas on, "--mesas=0.5" at half strength.
## "--canyons" does the same with canyons.
## "--hemisphere-trees" swaps in a few-sided hemisphere with its own material as tree_mesh.

var shots: Array = [
	["start", Vector3(600, 420, 1500), Vector3(-12, 15, 0)],
	["sky", Vector3(600, 420, 1500), Vector3(28, 15, 0)],
	["high", Vector3(600, 2600, 1500), Vector3(-25, 15, 0)],
	["special_cell", Vector3(2048, 900, 600), Vector3(-30, 0, 0)],
	["low", Vector3(900, -1, 300), Vector3(-4, 60, 0)],
	["far_away", Vector3(30000, 900, -22000), Vector3(-14, 200, 0)],
]


func _init() -> void:
	_run()


func _run() -> void:
	var scene: Node = load("res://demo/demo.tscn").instantiate()
	if OS.get_cmdline_user_args().has("--hemisphere-trees"):
		# Test: a few-sided hemisphere with its own material, as a custom tree_mesh.
		var dome: SphereMesh = SphereMesh.new()
		dome.radius = 0.5
		dome.height = 1.0
		dome.radial_segments = 4
		dome.rings = 1
		dome.is_hemisphere = true
		var olive: StandardMaterial3D = StandardMaterial3D.new()
		olive.albedo_color = Color(0.45, 0.4, 0.1)
		dome.material = olive
		scene.get_node("NoiseTerrain").tree_mesh = dome
	scene.get_node("LoadingCover").free()
	root.add_child(scene)
	var terrain: NoiseTerrain = scene.get_node("NoiseTerrain")
	var camera: Camera3D = scene.get_node("FlyCamera")
	camera.set_process(false)
	camera.set_process_unhandled_input(false)
	terrain.max_jobs = 2
	if OS.get_cmdline_user_args().has("--nothreads"):
		terrain.use_threads = false
	var clouds: NoiseTerrainSky = scene.get_node("NoiseTerrainSky")
	var tag: String = ""
	var slow_clouds: Node = null # The SDF clouds or the web clouds: both have switch().
	for a: String in OS.get_cmdline_user_args():
		if a == "--clouds=off":
			clouds.clouds_enabled = false
			tag = "_clouds_off"
		if a.begins_with("--cloudheight="):
			clouds.cloud_height = float(a.trim_prefix("--cloudheight="))
			tag = "_height_" + a.trim_prefix("--cloudheight=")
	var custom: Array = []
	for a: String in OS.get_cmdline_user_args():
		# --view=name:x:y:z:pitch:yaw (world position, degrees); can be given more than once.
		if a.begins_with("--view="):
			var v: PackedStringArray = a.trim_prefix("--view=").split(":")
			custom.append([v[0], Vector3(float(v[1]), float(v[2]), float(v[3])), Vector3(float(v[4]), float(v[5]), 0.0)])
	if not custom.is_empty():
		shots = custom
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			var wanted: PackedStringArray = a.trim_prefix("--only=").split(",")
			shots = shots.filter(func(shot: Array) -> bool: return shot[0] in wanted)
		if a.begins_with("--impostor="):
			# 0 = flat card, 1 full quad, 2 tight quad, 3 bands, 4 triangles.
			terrain.impostor_layout = int(a.trim_prefix("--impostor=")) as NoiseTerrain.ImpostorLayout
			tag += "_impostor" + a.trim_prefix("--impostor=")
		if a.begins_with("--tree-preset="):
			# 0 conifer, 1 palm, 2 broadleaf, 3 tall pine, 4 tall broadleaf, 5 small tree, 6 shrub.
			terrain.tree_preset = int(a.trim_prefix("--tree-preset=")) as NoiseTerrain.TreePreset
			tag += "_tree" + a.trim_prefix("--tree-preset=")
		if a.begins_with("--tree-draw="):
			# 0 models then cards, 1 models only, 2 cards only.
			terrain.tree_draw = int(a.trim_prefix("--tree-draw=")) as NoiseTerrain.TreeDraw
			tag += "_draw" + a.trim_prefix("--tree-draw=")
		if a == "--tree-mix":
			for kind: Array in [[NoiseTerrain.TreePreset.TALL_BROADLEAF, 0.2, 21.0], [NoiseTerrain.TreePreset.SMALL_TREE, 0.25, 7.0], [NoiseTerrain.TreePreset.SHRUB, 0.25, 2.5]]:
				var more: NoiseTerrainTree = NoiseTerrainTree.new()
				more.preset = kind[0]
				more.share = kind[1]
				more.height = kind[2]
				terrain.tree_mix.append(more)
			tag += "_mix"
		if a.begins_with("--patches="):
			terrain.tree_patches = float(a.trim_prefix("--patches="))
			tag += "_patches" + a.trim_prefix("--patches=")
		if a == "--fields":
			terrain.fields = NoiseTerrainFields.new()
			tag += "_fields"
		if a.begins_with("--surface"):
			terrain.surface = load("res://demo/terrain_surfaces.tres")
			terrain.surface.debug_view = int(a.trim_prefix("--surface").trim_prefix("=")) as NoiseTerrainSurface.DebugView
			tag += "_surface" + a.trim_prefix("--surface").trim_prefix("=")
		if a == "--atmosphere":
			(scene.get_node("Atmosphere") as DemoAtmosphere).switch()
			tag += "_atmosphere"
		if a == "--sdf-clouds":
			slow_clouds = scene.get_node("SdfClouds")
			tag += "_sdf_clouds"
		if a == "--web-clouds":
			slow_clouds = scene.get_node("WebClouds")
			tag += "_web_clouds"
		if a.begins_with("--rain="):
			DemoWebClouds._rain = int(a.trim_prefix("--rain="))
			slow_clouds = scene.get_node("WebClouds")
			tag += "_rain" + a.trim_prefix("--rain=")
		if a.begins_with("--sun="):
			(scene.get_node("Sun") as DirectionalLight3D).rotation_degrees.x = -float(a.trim_prefix("--sun="))
			tag += "_sun" + a.trim_prefix("--sun=")
		if a == "--simple-water":
			(scene.get_node("NoisyWater") as NoisyWater).visible = false
			tag += "_simple_water"
		if a == "--no-text":
			scene.get_node("HUD").visible = false
		if a.begins_with("--mesas"):
			terrain.settings.mesa_strength = float(a.trim_prefix("--mesas=")) if a.contains("=") else 1.0
			tag += "_mesas"
		if a.begins_with("--canyons"):
			terrain.settings.canyon_strength = float(a.trim_prefix("--canyons=")) if a.contains("=") else 1.0
			tag += "_canyons"
		if a.begins_with("--swap="):
			terrain.swap_style = int(a.trim_prefix("--swap=")) as NoiseTerrain.SwapStyle
			tag += "_swap" + a.trim_prefix("--swap=")
		if a == "--no-normals":
			terrain.impostor_normal_map = false
			tag += "_flatlit"
		if a == "--quick":
			terrain.view_cells = 2
			terrain.max_lod = 3
			terrain.tree_grid = 10
			terrain.max_jobs = 2
	DirAccess.make_dir_recursive_absolute("user://shots")
	for i: int in 5:
		await process_frame
	for shot: Array in shots:
		var p: Vector3 = shot[1]
		# Positions are given in world space; convert for the floating origin.
		var o: Vector2 = terrain.get_origin()
		camera.global_position = Vector3(p.x - o.x, p.y, p.z - o.y)
		camera.rotation_degrees = shot[2]
		await process_frame
		o = terrain.get_origin()
		if p.y < 0.0:
			camera.global_position.y = maxf(terrain.get_height(camera.global_position.x, camera.global_position.z), 0.0) + 12.0
		var t: int = Time.get_ticks_msec()
		for i: int in 4:
			await process_frame
		while terrain.is_loading():
			await process_frame
		for i: int in 6:
			await process_frame
		if slow_clouds != null: # Off while the land loads, as they are slow without a graphics card.
			slow_clouds.switch()
			for i: int in 30: # They are gathered over several frames.
				await process_frame
		var tiles: SurfaceStream = terrain.get_surface_stream()
		for i: int in (400 if tiles != null else 0):
			await process_frame
			if tiles.is_settled() and i > 30:
				break
		if tiles != null:
			print("ground tiles: %d wanted, %d missing, %.2f levels coarser, %d baked, %.2f ms to choose" % [tiles.objPages.intWanted,
				tiles.objPages.get_missing_count(), tiles.objPages.fltCoarser, tiles.objPages.intBaked, tiles.fltPickMs])
		var image: Image = root.get_texture().get_image()
		image.save_png("user://shots/%s%s.png" % [shot[0], tag])
		if slow_clouds != null:
			slow_clouds.switch()
		print("shot %s: %d cells, loaded in %.1f s, origin %s" % [shot[0], terrain.get_cell_count(), (Time.get_ticks_msec() - t) / 1000.0, terrain.get_origin()])
	quit()
