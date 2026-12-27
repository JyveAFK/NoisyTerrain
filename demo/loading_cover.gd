class_name DemoLoadingCover
extends CanvasLayer
## A loading screen for the web and phones (the Compatibility renderer): it stays until all the land in view is built and frames come
## steadily, so that nothing stutters once you fly. After the loading covers of BubbleCity and AWay. On the desktop's
## renderers it takes itself away at once.

@export var terrain: NoiseTerrain
@export var camera: Camera3D
## Seconds without a long frame before it goes, and the most it waits for that.
@export var settle: float = 1.5
@export var settle_most: float = 8.0
## It never stays longer than this, whatever is still missing.
@export var most: float = 90.0

const _BUDGET_MS: float = 30.0 # A frame, for building without threads: nothing else has to move.
const _FADE: float = 0.6
const _BUILDING: float = 0.25 # Where the bar is once building starts, and once all is built.
const _BUILT: float = 0.95

var _note: Label
var _bar: ProgressBar
var _waited: float = 0.0
var _ready_for: float = 0.0
var _steady_for: float = 0.0
var _usual: float = 0.0 # Seconds a frame.
var _built: bool = false
var _was_budget: float = 0.0
var _was_fps: int = 0
var _last: int = 0


func _enter_tree() -> void: # Before the terrain starts.
	if not NoiseTerrain.is_compatibility_renderer() or DisplayServer.get_name() == "headless":
		hide()
		set_process(false)
		queue_free()
		return
	layer = 100
	_was_budget = terrain.main_thread_budget_ms
	_was_fps = terrain.target_fps
	terrain.main_thread_budget_ms = maxf(_was_budget, _BUDGET_MS)
	terrain.target_fps = 0
	terrain.progress.connect(_on_progress)
	camera.process_mode = Node.PROCESS_MODE_DISABLED
	_make()


func _make() -> void:
	var back: ColorRect = ColorRect.new()
	back.color = Color(0.05, 0.08, 0.11)
	add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column: VBoxContainer = VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 18)
	back.add_child(column)
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var screen: Vector2 = get_viewport().get_visible_rect().size
	_note = Label.new()
	_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_note.add_theme_font_size_override("font_size", maxi(16, roundi(minf(screen.x, screen.y) * 0.03)))
	_note.text = "Loading"
	column.add_child(_note)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(minf(screen.x * 0.6, 420.0 * maxf(1.0, minf(screen.x, screen.y) / 900.0)), 10.0)
	_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_bar.show_percentage = false
	_bar.max_value = 1.0
	column.add_child(_bar)


func _on_progress(done: int, total: int) -> void:
	_fill(lerpf(_BUILDING, _BUILT, float(done) / float(maxi(total, 1))))


## The bar never goes back.
func _fill(share: float) -> void:
	_bar.value = maxf(_bar.value, share)


func _process(_delta: float) -> void:
	# The real clock: Godot cuts delta short after a long frame.
	var now: int = Time.get_ticks_usec()
	var passed: float = float(now - _last) / 1000000.0 if _last > 0 else 0.0
	_last = now
	_waited += passed
	if not _built:
		_note.text = terrain.start_stage_title if terrain.start_stage_title != "" else "Loading"
		if terrain.start_stage < 3:
			_fill(_BUILDING * float(terrain.start_stage) / 3.0)
		else: # All shaders are made: until the land is there, nothing needs drawing behind this.
			get_viewport().disable_3d = true
		if (terrain.start_stage == 3 and terrain.get_cell_count() > 0 and not terrain.is_loading()) or _waited > most:
			_built = true
			_fill(_BUILT)
			_note.text = "Nearly there"
			get_viewport().disable_3d = false
			terrain.main_thread_budget_ms = _was_budget
			terrain.target_fps = _was_fps
		return
	# Against the usual frame, not a fixed time, so that a slow device is not kept waiting.
	_ready_for += passed
	if _usual <= 0.0:
		_usual = passed
	_steady_for = 0.0 if passed > _usual * 2.0 + 0.02 else _steady_for + passed
	_usual = lerpf(_usual, passed, 0.1)
	if _steady_for >= settle or _ready_for >= settle_most:
		_go()


func _go() -> void:
	set_process(false)
	_bar.value = 1.0
	camera.process_mode = Node.PROCESS_MODE_INHERIT
	print("[Demo] loaded in %.1f s" % _waited)
	var back: Control = get_child(0) as Control
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fade: Tween = create_tween()
	fade.tween_property(back, "modulate:a", 0.0, _FADE)
	fade.tween_callback(queue_free)


func _exit_tree() -> void:
	if not _built and is_processing(): # Cut short.
		get_viewport().disable_3d = false
