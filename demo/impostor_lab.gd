extends Control
## Impostor lab: bake octahedral impostors from a tree with different settings and compare them.
## Single tree: the real mesh (left) beside the impostor (right) with its card outline, the atlas
## with every view's card drawn on it, and the shading cost of each layout. Forest: thousands of
## impostors with an overdraw heat map, fragment counts and GPU time per layout, and the option
## to drop the lower bands of trees inside the forest.
## Drag to turn the view, wheel to zoom.

const HEIGHTS: Array = [16, 32, 64, 128, 256]
const TILES: Array = [64, 128, 256, 512]

var _mesh: Mesh
var _imp: TreeImpostor
var _busy: bool = false
var _forest_mode: bool = false
var _results: Dictionary = {"quality": "", "sweep": "", "forest": ""}

var _tree_pick: OptionButton
var _file_dialog: FileDialog
var _views: SpinBox
var _views_note: Label
var _tile: OptionButton
var _slices: SpinBox
var _tris: SpinBox
var _collapse: CheckBox
var _blend: CheckBox
var _normals: CheckBox
var _layout: OptionButton
var _wire: CheckBox
var _fixed_atlas: CheckBox
var _count: SpinBox
var _spacing: SpinBox
var _tree_height: SpinBox
var _margin: SpinBox
var _drop: SpinBox
var _drop_distance: SpinBox
var _heat: CheckBox
var _status: Label
var _stats: RichTextLabel
var _atlas_view: TextureRect
var _atlas_overlay: Control
var _heat_rect: TextureRect
var _heat_legend: Label
var _buttons: Array[Button] = []

var _vp: SubViewport
var _cam: Camera3D
var _single: Node3D
var _source: MeshInstance3D
var _card: MeshInstance3D
var _card_wire: MeshInstance3D
var _card_mat: ShaderMaterial = ShaderMaterial.new()
var _wire_mat: ShaderMaterial = ShaderMaterial.new()
var _forest: ImpostorForest
var _yaw: float = 0.6
var _pitch: float = 0.15
var _dist: float = 2.6
var _target: Vector3 = Vector3(0.0, 0.5, 0.0)


func _ready() -> void:
	_card_mat.shader = load("res://addons/noise_terrain/impostor/impostor_lab.gdshader")
	_wire_mat.shader = load("res://addons/noise_terrain/impostor/impostor_lab_wire.gdshader")
	_build_ui()
	_build_world()
	_mesh = ImpostorTestTrees.preset(0)
	_source.mesh = _mesh
	_update_views_note()
	if NoiseTerrain.is_compatibility_renderer():
		# No wireframe and no half-float counting there: outlines and overdraw need Forward+.
		_wire.set_pressed_no_signal(false)
		_wire.disabled = true
		_heat.disabled = true
		_status.text = "Compatibility renderer: card outlines and overdraw counts need Forward+."
	_bake()


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var row: HBoxContainer = HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(row)
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size.x = 320
	row.add_child(panel)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box: VBoxContainer = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)

	var tabs: TabBar = TabBar.new()
	tabs.add_tab("Single tree")
	tabs.add_tab("Forest")
	tabs.tab_changed.connect(_on_mode)
	box.add_child(tabs)

	_heading(box, "Tree")
	_tree_pick = OptionButton.new()
	for p: String in ImpostorTestTrees.PRESETS:
		_tree_pick.add_item(p)
	_tree_pick.add_item("Load a mesh or glTF...")
	_tree_pick.item_selected.connect(_on_tree)
	box.add_child(_tree_pick)
	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = PackedStringArray(["*.glb, *.gltf ; glTF", "*.tres, *.res, *.mesh, *.obj ; Mesh in this project"])
	_file_dialog.file_selected.connect(_on_file)
	add_child(_file_dialog)

	_heading(box, "Bake")
	_views = _spin(box, "Views per axis", 4, 16, 8, 1)
	_views.value_changed.connect(func(_v: float) -> void: _update_views_note())
	_views_note = Label.new()
	_views_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_views_note.add_theme_font_size_override("font_size", 12)
	box.add_child(_views_note)
	var tile_row: HBoxContainer = _row(box, "Pixels per view")
	_tile = OptionButton.new()
	for t: int in TILES:
		_tile.add_item(str(t))
	_tile.select(1)
	_tile.item_selected.connect(func(_i: int) -> void: _update_views_note())
	tile_row.add_child(_tile)
	_slices = _spin(box, "Bands", 1, 16, 8, 1)
	_tris = _spin(box, "Triangles", 1, 6, 4, 1)
	_collapse = _check(box, "Collapse empty bands to nothing", true)
	_blend = _check(box, "Blend the 3 nearest views", true)
	_normals = _check(box, "Normal map (light each leaf)", true)
	_normals.toggled.connect(_on_normals)
	_button(box, "Bake", _bake)

	_heading(box, "Show")
	var layout_row: HBoxContainer = _row(box, "Layout")
	_layout = OptionButton.new()
	for n: String in TreeImpostor.LAYOUT_NAMES:
		_layout.add_item(n)
	_layout.select(TreeImpostor.Layout.BANDS)
	_layout.item_selected.connect(func(_i: int) -> void: _apply_layout())
	layout_row.add_child(_layout)
	_wire = _check(box, "Show the card outline", true)
	_wire.toggled.connect(func(_on: bool) -> void: _apply_layout())

	_heading(box, "Quality")
	_button(box, "Compare with the real tree", _compare)
	_fixed_atlas = _check(box, "Sweep at a fixed 2048 px atlas", true)
	_button(box, "Sweep views per axis (4-16)", _sweep)

	_heading(box, "Forest")
	_count = _spin(box, "Trees", 100, 50000, 4000, 100)
	_spacing = _spin(box, "Spacing (m)", 2, 40, 6, 0.5)
	_tree_height = _spin(box, "Tree height (m)", 2, 60, 14, 1)
	_margin = _spin(box, "Interior: m inside the edge", 0, 500, 25, 5)
	_drop = _spin(box, "Drop bottom slots (interior)", 0, 15, 0, 1)
	_drop_distance = _spin(box, "...beyond (m)", 0, 2000, 40, 10)
	_drop.value_changed.connect(func(_v: float) -> void: _apply_drop())
	_drop_distance.value_changed.connect(func(_v: float) -> void: _apply_drop())
	_button(box, "Plant forest", _plant)
	_heat = _check(box, "Overdraw heat map", false)
	_heat.toggled.connect(func(_on: bool) -> void: _update_heat())
	var cams: HFlowContainer = HFlowContainer.new()
	for preset: String in ["Ground", "Canopy", "Aerial", "Far"]:
		var b: Button = Button.new()
		b.text = preset
		b.pressed.connect(_camera_preset.bind(preset))
		cams.add_child(b)
	box.add_child(cams)
	_button(box, "Measure every layout", _measure)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)

	var right: VBoxContainer = VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(right)
	var stack: Control = Control.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.size_flags_stretch_ratio = 2.0
	stack.clip_contents = true
	right.add_child(stack)
	var container: SubViewportContainer = SubViewportContainer.new()
	container.stretch = true
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.gui_input.connect(_on_view_input)
	stack.add_child(container)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_4X
	container.add_child(_vp)
	_heat_rect = TextureRect.new()
	_heat_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_heat_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_heat_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_heat_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var heat_mat: ShaderMaterial = ShaderMaterial.new()
	heat_mat.shader = load("res://demo/impostor_heat.gdshader")
	_heat_rect.material = heat_mat
	_heat_rect.visible = false
	stack.add_child(_heat_rect)
	_heat_legend = Label.new()
	_heat_legend.text = "Fragments per pixel:  1 blue   2 green   3-4 yellow   5-8 orange   9-16 red   17+ white"
	_heat_legend.position = Vector2(10, 8)
	_heat_legend.add_theme_color_override("font_outline_color", Color.BLACK)
	_heat_legend.add_theme_constant_override("outline_size", 4)
	_heat_legend.visible = false
	stack.add_child(_heat_legend)

	var bottom: HBoxContainer = HBoxContainer.new()
	bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(bottom)
	var atlas_box: Control = Control.new()
	atlas_box.custom_minimum_size = Vector2(300, 300)
	bottom.add_child(atlas_box)
	_atlas_view = TextureRect.new()
	_atlas_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_atlas_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_atlas_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	atlas_box.add_child(_atlas_view)
	_atlas_overlay = Control.new()
	_atlas_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_atlas_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_atlas_overlay.draw.connect(_draw_atlas_overlay)
	atlas_box.add_child(_atlas_overlay)
	_stats = RichTextLabel.new()
	_stats.bbcode_enabled = true
	_stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stats.selection_enabled = true
	bottom.add_child(_stats)


func _heading(box: VBoxContainer, text: String) -> void:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 17)
	box.add_child(HSeparator.new())
	box.add_child(l)


func _row(box: VBoxContainer, text: String) -> HBoxContainer:
	var r: HBoxContainer = HBoxContainer.new()
	var l: Label = Label.new()
	l.text = text
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(l)
	box.add_child(r)
	return r


func _spin(box: VBoxContainer, text: String, lo: float, hi: float, value: float, step: float) -> SpinBox:
	var s: SpinBox = SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	_row(box, text).add_child(s)
	return s


func _check(box: VBoxContainer, text: String, on: bool) -> CheckBox:
	var c: CheckBox = CheckBox.new()
	c.text = text
	c.button_pressed = on
	box.add_child(c)
	return c


func _button(box: VBoxContainer, text: String, action: Callable) -> void:
	var b: Button = Button.new()
	b.text = text
	b.pressed.connect(action)
	box.add_child(b)
	_buttons.append(b)


func _set_busy(on: bool, text: String = "") -> void:
	_busy = on
	for b: Button in _buttons:
		b.disabled = on
	if text != "":
		_status.text = text


func _update_views_note() -> void:
	var g: int = int(_views.value)
	var t: int = TILES[_tile.selected]
	var mb: float = pow(g * t, 2.0) * 4.0 * 1.333 / 1048576.0 * (2.0 if _normals.button_pressed else 1.0)
	_views_note.text = "%d views, about %.0f° apart (%d around the horizon). Atlas %d px, %.1f MB%s." % [
		g * g, rad_to_deg(sqrt(TAU / float(g * g))), 4 * g - 4, g * t, mb, " with the normal map" if _normals.button_pressed else ""]


# ---------------------------------------------------------------- 3D

func _build_world() -> void:
	var env: Environment = Environment.new()
	var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
	var sky: Sky = Sky.new()
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_env: WorldEnvironment = WorldEnvironment.new()
	world_env.environment = env
	_vp.add_child(world_env)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	_vp.add_child(sun)
	_cam = Camera3D.new()
	_cam.cull_mask = 1
	_cam.near = 0.02
	_cam.far = 5000.0
	_vp.add_child(_cam)
	_cam.current = true
	_single = Node3D.new()
	_vp.add_child(_single)
	_source = MeshInstance3D.new()
	_source.position = Vector3(-0.6, 0.0, 0.0)
	_single.add_child(_source)
	_card = MeshInstance3D.new()
	_card.position = Vector3(0.6, 0.0, 0.0)
	_card.material_override = _card_mat
	_single.add_child(_card)
	_card_wire = MeshInstance3D.new()
	_card_wire.position = _card.position
	_card_wire.material_override = _wire_mat
	_single.add_child(_card_wire)
	_forest = ImpostorForest.new()
	_forest.visible = false
	_vp.add_child(_forest)
	_place_camera()


func _place_camera() -> void:
	var offset: Vector3 = Vector3(cos(_pitch) * sin(_yaw), sin(_pitch), cos(_pitch) * cos(_yaw)) * _dist
	_cam.look_at_from_position(_target + offset, _target, Vector3.UP)


func _on_view_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT)) != 0:
		_yaw -= event.relative.x * 0.008
		_pitch = clampf(_pitch + event.relative.y * 0.006, -1.2, 1.5)
		_place_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist *= 0.9
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist *= 1.1
		_place_camera()


func _process(_delta: float) -> void:
	if _forest_mode and _heat.button_pressed:
		_forest.follow(_cam, _vp.size, true)


func _on_mode(tab: int) -> void:
	_forest_mode = tab == 1
	_single.visible = not _forest_mode
	_forest.visible = _forest_mode
	_wire.set_pressed_no_signal(not _forest_mode and not _wire.disabled)
	_apply_layout()
	if _forest_mode:
		if _forest.tree_count == 0:
			_plant()
		_camera_preset("Canopy")
	else:
		_target = Vector3(0.0, 0.5, 0.0)
		_dist = 2.6
		_pitch = 0.15
		_place_camera()
	_update_heat()


func _camera_preset(which: String) -> void:
	var r: float = _forest.radius
	var h: float = _tree_height.value
	match which:
		"Ground":
			_target = Vector3(r * 0.2, 1.7, 0.0)
			_dist = 0.3
			_pitch = -0.05
		"Canopy":
			_target = Vector3(0.0, h, 0.0)
			_dist = r * 1.15
			_pitch = 0.08
		"Aerial":
			_target = Vector3.ZERO
			_dist = r * 1.4
			_pitch = 0.75
		"Far":
			_target = Vector3(0.0, h * 0.6, 0.0)
			_dist = r * 3.0
			_pitch = 0.03
	_place_camera()


func _update_heat() -> void:
	var on: bool = _forest_mode and _heat.button_pressed
	_heat_rect.visible = on
	_heat_legend.visible = on
	_heat_rect.texture = _forest.counter_texture() if on else null
	if not on:
		_forest.follow(_cam, _vp.size, false)


# ---------------------------------------------------------------- actions

func _on_tree(index: int) -> void:
	if index == ImpostorTestTrees.PRESETS.size():
		_file_dialog.popup_centered_ratio(0.7)
		return
	_mesh = ImpostorTestTrees.preset(index)
	_source.mesh = _mesh
	_bake()


func _on_file(path: String) -> void:
	var m: Mesh = ImpostorTestTrees.load_tree(path)
	if m == null:
		_status.text = "Could not load a mesh from %s" % path
		return
	_mesh = m
	_source.mesh = _mesh
	_bake()


func _baker(views: int, tile: int) -> TreeImpostorBaker:
	var b: TreeImpostorBaker = TreeImpostorBaker.new()
	b.views = views
	b.tile_size = tile
	b.slices = int(_slices.value)
	b.triangles = int(_tris.value)
	b.collapse_empty = _collapse.button_pressed
	b.blend_padding = _blend.button_pressed
	b.bake_normals = _normals.button_pressed
	b.progress.connect(func(stage: String, done: int, total: int) -> void:
		_status.text = "Baking: %s %d / %d" % [stage, done, total])
	return b


func _bake() -> void:
	if _busy:
		return
	_set_busy(true, "Baking...")
	var imp: TreeImpostor = await _baker(int(_views.value), TILES[_tile.selected]).bake(_mesh, self)
	_set_busy(false)
	if imp == null:
		_status.text = "The bake failed (it needs a display)."
		return
	_imp = imp
	_results.quality = ""
	_results.forest = ""
	_drop.max_value = maxi(_imp.slices, _imp.triangles) - 1
	_atlas_view.texture = _imp.atlas
	_apply_layout()
	_status.text = "Baked %d views in %.1f s." % [_imp.frame_count(), _imp.bake_seconds]
	if _forest.tree_count > 0:
		_forest.use(_imp, _layout.selected, _blend.button_pressed)
	_show_stats()


## Lights the impostor with its normal map or as a flat card; bakes the map if it is missing.
func _on_normals(on: bool) -> void:
	_update_views_note()
	if _imp == null:
		return
	if on and _imp.normal_atlas == null:
		_bake()
		return
	_imp.use_normals = on
	_apply_layout()


func _apply_layout() -> void:
	if _imp == null:
		return
	var l: int = _layout.selected
	var mesh: ArrayMesh = _imp.make_mesh(l)
	_card.mesh = mesh
	_card_wire.mesh = mesh
	_card_wire.visible = _wire.button_pressed
	_imp.apply(_card_mat, l, _blend.button_pressed)
	_imp.apply(_wire_mat, l, _blend.button_pressed)
	if _forest.tree_count > 0:
		_forest.use(_imp, l, _blend.button_pressed)
		_forest.show_wire(_wire.button_pressed)
		_apply_drop()
	_atlas_overlay.queue_redraw()


func _apply_drop() -> void:
	_forest.set_drop(int(_drop.value), _drop_distance.value)


func _draw_atlas_overlay() -> void:
	if _imp == null:
		return
	var box: Vector2 = _atlas_overlay.size
	var side: float = minf(box.x, box.y)
	var origin: Vector2 = (box - Vector2(side, side)) * 0.5
	var g: int = _imp.views
	var info: Dictionary = _imp.layouts[_layout.selected]
	var quad: bool = int(info.corners) == 4
	for j: int in g:
		for i: int in g:
			var cs: PackedVector2Array = info.frames[j * g + i]
			for s: int in int(info.slots):
				var pts: PackedVector2Array = PackedVector2Array()
				for c: int in (4 if quad else 3):
					var uv: Vector2 = cs[s * 4 + c]
					pts.append(origin + Vector2((i + uv.x) / g, (j + 1.0 - uv.y) / g) * side)
				pts.append(pts[0])
				_atlas_overlay.draw_polyline(pts, Color(0.5, 1.0, 0.6, 0.8), 1.0)


func _plant() -> void:
	_forest.plant(int(_count.value), _spacing.value, _tree_height.value, _margin.value)
	if _imp != null:
		_forest.use(_imp, _layout.selected, _blend.button_pressed)
		_forest.show_wire(_wire.button_pressed)
		_apply_drop()
	_status.text = "%d trees, %d interior, %.0f m across." % [_forest.tree_count, _forest.interior_count, _forest.radius * 2.0]


func _compare() -> void:
	if _busy or _imp == null:
		return
	_set_busy(true, "Comparing with the real tree...")
	var rows: String = ""
	for l: int in TreeImpostor.LAYOUT_NAMES.size():
		var q: Dictionary = await ImpostorQuality.measure(_imp, _mesh, self, l, _blend.button_pressed)
		rows += _cells([_imp.layouts[l].name, "%.1f%%" % q.match, "%.1f%%" % q.colour_error])
	_results.quality = "[b]Against the real tree[/b] (12 views between the baked ones, flat colours)\n" + _table(3, _cells(["Layout", "Outline match", "Colour error"]) + rows)
	_set_busy(false, "Compared.")
	_show_stats()


func _sweep() -> void:
	if _busy:
		return
	_set_busy(true, "Sweeping views per axis...")
	var rows: String = ""
	for g: int in [4, 6, 8, 10, 12, 16]:
		var tile: int = floori(2048.0 / g) if _fixed_atlas.button_pressed else TILES[_tile.selected]
		var imp: TreeImpostor = await _baker(g, tile).bake(_mesh, self)
		if imp == null:
			break
		var q: Dictionary = await ImpostorQuality.measure(imp, _mesh, self, _layout.selected, _blend.button_pressed)
		rows += _cells([str(g), str(g * g), "%.0f°" % imp.view_step_degrees(), str(tile), "%.1f" % imp.atlas_mb(),
				"%.1f" % imp.bake_seconds, "%.1f%%" % q.match, "%.1f%%" % q.colour_error])
	_results.sweep = "[b]Views per axis[/b] (%s, %s)\n" % [TreeImpostor.LAYOUT_NAMES[_layout.selected], "blended" if _blend.button_pressed else "nearest view"] + _table(8,
			_cells(["Views", "Frames", "Step", "Tile px", "MB", "Bake s", "Match", "Colour err"]) + rows)
	_set_busy(false, "Sweep done.")
	_show_stats()


func _measure() -> void:
	if _busy or _imp == null:
		return
	if not _forest_mode:
		_status.text = "Switch to the Forest tab first."
		return
	if NoiseTerrain.is_compatibility_renderer():
		_status.text = "Measuring needs the Forward+ renderer."
		return
	_set_busy(true, "Measuring...")
	var configs: Array = []
	for l: int in TreeImpostor.LAYOUT_NAMES.size():
		configs.append([l, 0])
	if _drop.value > 0:
		configs.append([TreeImpostor.Layout.BANDS, int(_drop.value)])
		configs.append([TreeImpostor.Layout.TRIANGLES, int(_drop.value)])
	var rid: RID = _vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var rows: String = ""
	var base: float = 0.0
	for cfg: Array in configs:
		_forest.use(_imp, cfg[0], _blend.button_pressed)
		_forest.set_drop(cfg[1], _drop_distance.value)
		for f: int in 10:
			await RenderingServer.frame_post_draw
		var ms: float = 0.0
		for f: int in 30:
			await RenderingServer.frame_post_draw
			ms += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		var res: Dictionary = await _forest.count_fragments(_cam, _vp.size)
		if base == 0.0:
			base = res.fragments
		var label: String = _imp.layouts[cfg[0]].name + (" + drop %d" % cfg[1] if cfg[1] > 0 else "")
		rows += _cells([label, str(_imp.triangle_count(cfg[0])), "%.0fk" % (res.fragments / 1000.0),
				"%.0f%%" % (100.0 * res.fragments / base), "%.0f%%" % (100.0 * res.covering / maxf(res.fragments, 1.0)),
				"%.1f" % (res.fragments / maxf(res.touched, 1.0)), "%.2f" % (ms / 30.0)])
	RenderingServer.viewport_set_measure_render_time(rid, false)
	_results.forest = "[b]Forest, this view[/b] (%d trees, %dx%d): fragments the trees ran, share landing on a tree, layers per pixel touched, GPU ms for the whole view\n" % [
			_forest.tree_count, _vp.size.x, _vp.size.y] + _table(7,
			_cells(["Layout", "Tris", "Fragments", "vs full", "On tree", "Layers", "GPU ms"]) + rows)
	_apply_layout()
	_set_busy(false, "Measured.")
	_show_stats()


# ---------------------------------------------------------------- stats

func _cells(values: Array) -> String:
	var s: String = ""
	for v: Variant in values:
		s += "[cell]%s   [/cell]" % str(v)
	return s


func _table(columns: int, body: String) -> String:
	return "[table=%d]%s[/table]\n\n" % [columns, body]


func _show_stats() -> void:
	if _imp == null:
		return
	var text: String = "[b]%d x %d views[/b] (%d, about %.0f° apart), %d px each: atlas %d px, %.1f MB, baked in %.1f s.\n\n" % [
		_imp.views, _imp.views, _imp.frame_count(), _imp.view_step_degrees(), _imp.tile_size,
		_imp.views * _imp.tile_size, _imp.atlas_mb(), _imp.bake_seconds]
	var costs: Array = _imp.shading_cost(HEIGHTS)
	var full: Dictionary = costs[0]
	var body: String = _cells(["Shading cost per tree", "Tris", "16 px", "32 px", "64 px", "128 px", "256 px", "On tree"])
	for c: Dictionary in costs:
		var row: Array = [c.name, c.triangles]
		for h: int in HEIGHTS.size():
			row.append("%.0f%%" % (100.0 * c.lanes[h] / full.lanes[h]))
		row.append("%.0f%%" % (100.0 * c.opaque[2] / maxf(c.lanes[2], 1.0)))
		body += _cells(row)
	text += "Pixel-shader work for one tree by its height on screen, as a share of the full quad (2x2 quads counted, so thin slivers cost extra). On tree: share of that work that lands on the tree at 64 px.\n"
	text += _table(8, body)
	text += _results.quality + _results.sweep + _results.forest
	_stats.text = text
