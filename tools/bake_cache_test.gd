extends SceneTree
## Checks the cache of baked trees (NoiseTerrain.cache_tree_bakes, TreeBakeCache): a second start loads
## exactly what the first one baked, any change to the tree or the bake settings bakes again, and damaged
## files and blank renders are not used. Fails with an exit code. Needs a display (it renders).
## Run: godot --path . -s tools/bake_cache_test.gd

const FOLDER: String = "user://bake_cache_test"

var _failures: int = 0


func _init() -> void:
	_run.call_deferred()


func _expect(good: bool, what: String) -> void:
	print("%s: %s" % ["ok" if good else "WRONG", what])
	if not good:
		_failures += 1


func _clear() -> void:
	for file: String in DirAccess.get_files_at(FOLDER):
		DirAccess.remove_absolute(FOLDER.path_join(file))


func _files() -> int:
	return DirAccess.get_files_at(FOLDER).size()


## Starts a small terrain. Gives back its tree's impostor, its flat card and how long the trees took.
func _start(change: Callable = Callable()) -> Dictionary:
	var terrain: NoiseTerrain = NoiseTerrain.new()
	terrain.view_cells = 1
	terrain.max_lod = 1
	terrain._bake_cache.folder = FOLDER
	if change.is_valid():
		change.call(terrain)
	var out: Dictionary = {}
	root.add_child(terrain)
	while terrain.start_stage < 2:
		await process_frame
	var began: int = Time.get_ticks_msec()
	while terrain.start_stage < 3:
		await process_frame
	out.ms = Time.get_ticks_msec() - began
	out.impostor = terrain.get_tree_impostor()
	out.card = terrain._tree_kinds[0].card_material.get_shader_parameter("card_texture") # Null once an impostor took over.
	terrain.queue_free()
	await process_frame
	return out


func _same_image(a: Texture2D, b: Texture2D) -> bool:
	if a == null or b == null:
		return a == b
	var x: Image = a.get_image()
	var y: Image = b.get_image()
	return x.get_size() == y.get_size() and x.get_format() == y.get_format() and x.has_mipmaps() == y.has_mipmaps() and x.get_data() == y.get_data()


func _same(a: TreeImpostor, b: TreeImpostor) -> bool:
	for property: String in TreeBakeCache._PLAIN:
		if a.get(property) != b.get(property):
			return false
	if a.layouts.size() != b.layouts.size():
		return false
	for i: int in a.layouts.size():
		var one: Dictionary = a.layouts[i].duplicate()
		var two: Dictionary = b.layouts[i].duplicate()
		if not _same_image(one.texture, two.texture):
			return false
		one.erase("texture")
		two.erase("texture")
		if one != two:
			return false
	return _same_image(a.atlas, b.atlas) and _same_image(a.normal_atlas, b.normal_atlas) and _same_image(a.sun_atlas, b.sun_atlas)


func _dome(material: Material) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 8
	mesh.rings = 4
	mesh.is_hemisphere = true
	mesh.material = material
	return mesh


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		print("WRONG: this test needs a display")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(FOLDER)
	_clear()
	await _test_starts()
	_test_keys()
	_clear()
	DirAccess.remove_absolute(FOLDER)
	print("bake cache: %s" % ("all good" if _failures == 0 else "%d WRONG" % _failures))
	quit(1 if _failures > 0 else 0)


func _test_starts() -> void:
	var first: Dictionary = await _start()
	_expect(first.impostor != null and _files() == 2, "the first start bakes and keeps a card and an impostor (%d ms)" % first.ms)
	var times: Dictionary = {}
	for file: String in DirAccess.get_files_at(FOLDER):
		times[file] = FileAccess.get_sha256(FOLDER.path_join(file))
	var second: Dictionary = await _start()
	_expect(_same(first.impostor, second.impostor), "the second start has exactly the same impostor (%d ms)" % second.ms)
	_expect(_files() == 2, "and keeps nothing new")
	var only_card: Callable = func(t: NoiseTerrain) -> void: t.impostor_layout = NoiseTerrain.ImpostorLayout.OFF
	var loaded: Dictionary = await _start(only_card)
	var baked: Dictionary = await _start(func(t: NoiseTerrain) -> void:
		only_card.call(t)
		t.cache_tree_bakes = false)
	_expect(baked.card != null and _same_image(baked.card, loaded.card), "the flat card from the cache is exactly the baked one")
	# One change at a time: each has to end in a new impostor file.
	var changes: Dictionary = {
		"impostor_views": 6, "impostor_tile_size": 64, "impostor_slices": 5, "impostor_triangles": 2,
		"impostor_collapse_empty": false, "impostor_blend": false, "impostor_normal_map": false}
	for setting: String in changes:
		var before: int = _files()
		await _start(func(t: NoiseTerrain) -> void: t.set(setting, changes[setting]))
		_expect(_files() == before + 1, "changing %s bakes a new impostor and no new card" % setting)
	var sunny: Callable = func(t: NoiseTerrain) -> void: t.tree_sun_shade = true
	var bare: int = _files()
	var shaded: Dictionary = await _start(sunny)
	_expect(_files() == bare + 2 and shaded.impostor.sun_atlas != null, "tree_sun_shade bakes how the tree shades itself, and an impostor with it (%d ms)" % shaded.ms)
	var again: Dictionary = await _start(sunny)
	_expect(_files() == bare + 2 and _same(shaded.impostor, again.impostor), "the next start has exactly the same (%d ms)" % again.ms)
	var count: int = _files()
	await _start(func(t: NoiseTerrain) -> void: t.impostor_layout = NoiseTerrain.ImpostorLayout.TRIANGLES)
	_expect(_files() == count, "changing only the layout needs no new bake")
	await _start(func(t: NoiseTerrain) -> void: t.tree_preset = NoiseTerrain.TreePreset.PALM)
	_expect(_files() == count + 2, "another tree is baked")
	# Damage every file: cut short, or with one byte changed.
	_clear()
	await _start()
	for file: String in DirAccess.get_files_at(FOLDER):
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(FOLDER.path_join(file))
		if bytes.size() % 2 == 0:
			bytes.resize(bytes.size() - 100)
		else:
			bytes[bytes.size() - 50] ^= 255
		var out: FileAccess = FileAccess.open(FOLDER.path_join(file), FileAccess.WRITE)
		out.store_buffer(bytes)
		out.close()
	var mended: Dictionary = await _start()
	_expect(_same(first.impostor, mended.impostor), "damaged files are baked again")
	var whole: bool = true
	for file: String in DirAccess.get_files_at(FOLDER):
		whole = whole and times.get(file, "") == FileAccess.get_sha256(FOLDER.path_join(file))
	_expect(whole, "and replaced by good ones")
	_clear()
	await _start(func(t: NoiseTerrain) -> void: t.cache_tree_bakes = false)
	_expect(_files() == 0, "with cache_tree_bakes off nothing is kept")
	# A blank view, as from a failed render, is not kept.
	var cache: TreeBakeCache = TreeBakeCache.new()
	cache.folder = FOLDER
	var imp: TreeImpostor = first.impostor
	var atlas: Image = imp.atlas.get_image()
	atlas.clear_mipmaps()
	atlas.fill_rect(Rect2i(imp.tile_size * 3, imp.tile_size * 2, imp.tile_size, imp.tile_size), Color(0.0, 0.0, 0.0, 0.0))
	atlas.generate_mipmaps()
	imp.atlas = ImageTexture.create_from_image(atlas)
	cache.save_impostor("blank", imp)
	_expect(_files() == 0, "a bake with a blank view is not kept")
	# The limit on disk space.
	cache.max_mb = 0.0
	cache.save_card("one", atlas)
	cache.save_card("two", atlas)
	_expect(DirAccess.get_files_at(FOLDER) == PackedStringArray(["two.bake"]), "over the size limit older files go, the newest stays")


func _test_keys() -> void:
	var cache: TreeBakeCache = TreeBakeCache.new()
	var picture: Image = Image.create(8, 8, false, Image.FORMAT_RGBA8)
	picture.fill(Color.OLIVE)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(picture)
	var mesh: SphereMesh = _dome(material)
	var key: String = cache.key("x", mesh, {})
	_expect(key.length() == 64 and key == cache.key("x", _dome(material.duplicate() as Material), {}), "an equal tree has the same key")
	material.albedo_color = Color(1.0, 1.0, 0.99)
	var recoloured: String = cache.key("x", mesh, {})
	_expect(recoloured != key, "a new material colour changes the key")
	picture.set_pixel(3, 3, Color.RED)
	material.albedo_texture = ImageTexture.create_from_image(picture)
	var repainted: String = cache.key("x", mesh, {})
	_expect(repainted != recoloured, "one new texture pixel changes the key")
	mesh.radius = 0.51
	_expect(cache.key("x", mesh, {}) != repainted, "a new shape changes the key")
	var own: ShaderMaterial = ShaderMaterial.new()
	own.shader = Shader.new()
	_expect(cache.key("x", _dome(own), {}).is_empty(), "a tree with its own shader is not cached")
