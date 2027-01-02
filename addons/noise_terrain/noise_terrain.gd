class_name NoiseTerrain
extends Node3D
## Endless height-based terrain streamed in cells around a target (camera or player).
##
## The world is a grid of big cells (settings.cell_size). Each cell splits into four smaller
## cells as the target gets close, again and again up to max_lod, so detail arrives where you
## are and far land stays cheap. Every cell uses the same number of triangles whatever its size.
## Cells are built on worker threads. A big cell gives way piece by piece as the smaller ones in
## it are ready, so there are no holes. Trees are placed per cell: models up close, flat cards further out.

## Sent after a floating-origin shift: everything in the world moved by -offset.
signal origin_shifted(offset: Vector3)
## Sent as cells finish building: done and total for the current batch.
signal progress(done: int, total: int)
## Sent as each start-up stage begins (1 to 3 of 3), with a short name for a loading screen:
## preparing the terrain (noise, curves, the settings' own set-up), preparing the trees
## (materials, tree models and their bakes), then building the world (streaming cells).
## A frame is drawn after each, so a loading screen can show it before the work starts.
signal stage_started(step: int, total: int, title: String)

@export var settings: NoiseTerrainSettings
## The node the terrain follows. Leave empty to follow the current camera.
@export var target: Node3D

@export_group("Detail")
## How many big cells are drawn in each direction (view distance = this x cell_size).
@export_range(1, 12) var view_cells: int = 5
## How many times a cell can split. Smallest cell = cell_size / 2^max_lod.
@export_range(0, 7) var max_lod: int = 5
## A cell splits when the target is nearer than this many cell widths. Higher = more detail further out.
@export_range(0.8, 4.0) var lod_distance: float = 1.7
## Squares along one side of every cell. A multiple of 16 lets big cells give way in the smallest pieces.
@export_range(8, 128) var cell_resolution: int = 48

@export_group("Platform")
## FULL = everything exactly as set on this node. LIGHT = the lighter values below.
## AUTO = FULL everywhere except web builds, which get LIGHT. Forward+ on desktop is never reduced.
@export var profile: Profile = Profile.AUTO
## LIGHT profile: upper limits applied to view_cells, cell_resolution and tree_grid.
@export_range(1, 12) var light_view_cells: int = 3
@export_range(8, 128) var light_cell_resolution: int = 32
@export_range(4, 64) var light_tree_grid: int = 14
## LIGHT profile: keep the detailed ground (`surface`), with less memory, fewer samples and fewer tiles a frame
## (NoiseTerrainSurface.get_light()). Off = plain ground there.
@export var light_surface: bool = true
## Build cells on worker threads. Switched off by itself where threads are not available
## (web exports without thread support); cells are then built on the main thread within the budget below.
@export var use_threads: bool = true
## Without threads: milliseconds per frame spent building cells. Lower = smoother, slower to fill in.
## (The first big cells get more: there is nothing to look at until they are in.)
@export_range(1.0, 30.0) var main_thread_budget_ms: float = 5.0
## Compatibility only (web and phones): draw every material once before the world shows. That renderer makes a
## material's shader when it is first drawn, which would otherwise freeze the picture as land and trees come in.
@export var warm_up_shaders: bool = true

@export_group("Streaming")
## The frame rate to protect while cells build. When frames come late, fewer cells are built at
## once and finished ones are added less often; it speeds up again when there is room. The big
## cells always come first, so only detail arrives later. OFF = always build at full speed.
## This does not cap the frame rate: for a steady 30, also set Engine.max_fps to 30.
@export_enum("Off:0", "30 fps:30", "60 fps:60") var target_fps: int = 60
## Most cells built at the same time. 0 = pick from the processor count.
@export var max_jobs: int = 0
## Finished cells added to the scene per frame.
@export_range(1, 32) var cells_per_frame: int = 6
## Print a progress line for every streaming batch, not only the big ones.
@export var log_all_batches: bool = false
## A cell merges back into its bigger parent only once you are this many times further than
## the distance it split at, so hovering near the boundary does not flicker. 1 = no margin.
@export_range(1.0, 2.0) var merge_margin: float = 1.15
## Cells you move away from are kept, hidden, instead of being thrown away, so coming back
## shows them at once with no rebuild. A cell is only dropped once you are this many times
## further than where it stops being shown (its parent's merge distance), so it scales with
## cell size. 1 = drop as soon as it stops being shown.
@export_range(1.0, 10.0) var keep_distance_factor: float = 3.0
## Upper limit on the kept (hidden) cells, in megabytes of mesh and tree data (an estimate).
## Past it, the furthest kept cells are dropped first.
@export var cache_memory_mb: float = 100.0
## Re-centre the world when the target is this far from the origin (0 = never).
@export var shift_distance: float = 8192.0
## Move the target back with the world when the origin shifts.
@export var move_target_on_shift: bool = true
## Build cells in front of the camera first. Once the big safety-net cells are done, a cell
## straight ahead counts as this many times closer than it is, one beside the view as its
## true distance, and one behind as view_priority times further. 1 = distance only.
@export_range(1.0, 8.0) var view_priority: float = 3.0
## Re-order the waiting cells when the camera turns this many degrees, even standing still.
@export_range(5.0, 90.0) var view_resort_degrees: float = 15.0
## Where only much coarser land shows (start-up, or land you have not been near), cells this many
## levels above the finest are built first and shown until the finest are ready, so the ground
## under and ahead of you sharpens early. 0 = no stand-ins.
@export_range(0, 4) var stand_in_levels: int = 1

@export_group("Swapping cells")
## How new ground takes over from old when a cell splits or merges. INSTANT: in one step.
## FADE: the old dissolves into the new. EASE: the old shape moves smoothly into the new one.
## EASE makes cells a little slower to build. Set it before the terrain starts.
@export var swap_style: SwapStyle = SwapStyle.INSTANT
## How long a FADE or EASE takes, in seconds.
@export_range(0.05, 2.0) var swap_seconds: float = 0.5

@export_group("Water")
@export var water: bool = true

@export_group("Trees")
@export var trees: bool = true
@export var tree_height: float = 16.0
## Tree positions tried along one side of every cell (so trees thin out with distance).
@export_range(4, 64) var tree_grid: int = 32
## Cells this size or smaller get trees.
@export var tree_max_cell_size: float = 1024.0
## Cells this size or smaller get tree models; larger ones get flat cards.
@export var tree_model_cell_size: float = 256.0
## Which built-in tree to use when tree_mesh is empty.
@export var tree_preset: TreePreset = TreePreset.CONIFER
## How trees are drawn. MODELS_THEN_CARDS: models up close, dissolving into cards (impostors, see
## the Tree impostors group) further out. MODELS_ONLY: models at every distance (costly far out).
## CARDS_ONLY: cards everywhere, even up close.
@export var tree_draw: TreeDraw = TreeDraw.MODELS_THEN_CARDS
## Optional replacement for the built-in tree model: about 1 unit tall, base at the origin.
## Its materials are used (StandardMaterial3D colour, texture, vertex colours, roughness,
## UV scale, alpha scissor), and distant cards are baked from it at start-up.
@export var tree_mesh: Mesh
## More kinds of tree in the same woods, such as small trees and shrubs under the tall ones. Empty = one kind.
## Set it before the terrain starts.
@export var tree_mix: Array[NoiseTerrainTree] = []
## Bake the distant tree cards from the tree model (needs a display). Off = drawn conifer shape.
@export var bake_tree_cards: bool = true
## Keep the baked cards and impostors on disk (user://noise_terrain_cache) and load them at the next start
## when neither the trees nor the bake settings have changed. Off = bake at every start.
@export var cache_tree_bakes: bool = true
## Pushes the tree thinning further out: mid-distance cells hold the trees of cells this
## many levels finer. 1 = twice as far before trees thin (about 4x the trees in mid-range
## cells, more building work); 0 = thin as soon as the cells allow. The LIGHT profile uses 0.
@export_range(0, 2) var tree_detail_boost: int = 1
## Ground colour under trees, also the colour trees start from as they fade in. Left fully
## transparent (the default) it is read from the tree in use: darker green under green trees,
## brown under bare ones. Set a solid colour to choose your own.
@export var forest_floor_color: Color = Color(0.0, 0.0, 0.0, 0.0)
## How much distant trees grow to make up for being fewer (0 = all the same size).
@export_range(0.0, 1.0) var tree_grow_rate: float = 0.25
## How much trees differ in colour, near and far alike: 0 = only a little lighter or darker, 1 = from dark to
## light and from yellowish to bluish green. Can be changed while running.
@export_range(0.0, 1.0) var tree_variety: float = 1.0:
	set(value):
		tree_variety = value
		if not _tree_fade.is_empty():
			for m: ShaderMaterial in _fade_materials():
				m.set_shader_parameter("tree_variety", tree_variety)
## Trial: broad patches of darker, lighter, yellower and bluer trees across the woods, near and far alike. 0 = none.
@export_range(0.0, 1.0) var tree_patches: float = 0.0
## Metres across a patch.
@export_range(20.0, 2000.0) var tree_patch_size: float = 250.0
## Real shadows from the tree models (the light has to have shadows on as well). The biggest cost of
## forests, so keep the light's shadow distance short: the shade below takes over where it ends.
@export var tree_shadows: bool = true

@export_group("Shade under trees")
## How much the ground is darkened round each tree, to stand in for real shadows. 0 = off. It is part
## of the ground's own colour, so it adds no triangles, and it works under models and cards alike.
## A NoiseTerrainSky with its sun set blends it in where the sun's shadows end; see set_tree_shadow_range().
@export_range(0.0, 1.0) var tree_shade_strength: float = 0.8
## How wide the dark patch is: 1 = as wide as the tree's crown.
@export_range(0.25, 3.0) var tree_shade_size: float = 1.5
## Metres away at which it has faded out. Further out the ground's points are wider apart, so patches
## get softer, and more cells have to work it out as they are built.
@export_range(50.0, 4000.0) var tree_shade_distance: float = 1500.0
## Metres in front of the camera from which the shade shows. -1 = where the sun's real shadows end, so the
## ground is never darkened twice. 0 = always there, with real shadows on top of it (darker close by).
## Can be changed while running. For the look only: it makes no real difference to speed.
@export_range(-1.0, 1000.0, 1.0, "or_greater") var tree_shade_near: float = -1.0

@export_group("Fake shadows far away")
## Long shadows of the trees on the ground, away from the sun, past where real shadows end. How dark: 1 = no
## sunlight gets through, like a real shadow. 0 = off. Like the shade above they are part of the ground, so they
## add nothing to draw, but building cells takes longer, most of all with a low sun. When the sun has moved a few
## degrees the ground is worked out again in the background. Needs a NoiseTerrainSky with its sun set, or your own
## calls of set_tree_sun(). Can be changed while running. A ground shader of your own needs tree_cast_light().
@export_range(0.0, 1.0) var tree_cast_strength: float = 0.0:
	set(value):
		tree_cast_strength = value
		_push_fake_shadows()
## The longest these shadows get, in heights of their tree, as the sun goes down.
@export_range(1.0, 10.0) var tree_cast_longest: float = 5.0
## Bake how each tree shades itself (see TreeSunShade), for models past the real shadows and for impostors.
## One bake does for every time of day. Set it before the terrain starts. The impostors need impostor_layout
## and impostor_normal_map; without those only the models have it.
@export var tree_sun_shade: bool = false
## How dark that shade is: 1 = no sunlight gets through. Can be changed while running.
@export_range(0.0, 1.0) var tree_sun_shade_strength: float = 1.0:
	set(value):
		tree_sun_shade_strength = value
		_push_fake_shadows()

@export_group("Fields")
## A patchwork of farm fields, with hedgerows and stone walls on some of the borders. Empty = none.
## Where they are is up to field_cover() in the settings. Set it before the terrain starts.
@export var fields: NoiseTerrainFields

@export_group("Ground detail")
## Detailed ground close by: loose rock, gravel, stone slabs and so on, with bumps the sun shows up. Empty = off, and
## then it costs nothing. What the surfaces are, where they go, how far they reach and what they may cost is set in
## the resource. Set it before the terrain starts, or call set_surface() to change it while running.
@export var surface: NoiseTerrainSurface

@export_group("Tree impostors")
## Distant trees as octahedral impostors baked from the tree model at start-up: views x views
## views over the upper hemisphere, each drawn on a card cut to that view's silhouette (see
## TreeImpostorBaker and demo/impostor_lab.tscn). They turn with each tree and show it from above.
## OFF = the single side-view card. Needs a display; headless runs use the card.
@export var impostor_layout: ImpostorLayout = ImpostorLayout.BANDS
## Views along each side of the impostor atlas. 8 = 64 views about 18 degrees apart.
@export_range(4, 16) var impostor_views: int = 8
## Pixels per view (the atlas is impostor_views x this, square).
@export_range(32, 512) var impostor_tile_size: int = 128
## Bands for the BANDS layout.
@export_range(1, 16) var impostor_slices: int = 8
## Triangles for the TRIANGLES layout (1 suits cone-shaped trees).
@export_range(1, 6) var impostor_triangles: int = 4
## Bands with nothing in them in a view take no space (zero-area triangles, never drawn).
@export var impostor_collapse_empty: bool = true
## Blend the three nearest views (smooth turning; 3 texture reads). Off = nearest view only.
@export var impostor_blend: bool = true
## Bake a normal map with the impostor so distant trees are lit leaf by leaf, like the models,
## instead of as one flat card. Doubles the atlas memory and adds three texture reads.
@export var impostor_normal_map: bool = true

@export_group("Materials")
@export var terrain_material: ShaderMaterial
@export var water_material: ShaderMaterial

## Set this before the terrain starts, to load the same land quickly later on: finished cells are put here as they
## are built, and taken from here instead of being built again. Hold on to it yourself and give it to the next
## NoiseTerrain (after a change of scene, say). Only for the very same land: start a new one when the settings,
## the trees, the fields or the detail change. Another place of the sun is fine. Null = off.
var kept_cells: NoiseTerrainKeptCells

enum Profile { AUTO, FULL, LIGHT }
enum ImpostorLayout { OFF, FULL_QUAD, TIGHT_QUAD, BANDS, TRIANGLES }
enum TreePreset { CONIFER, PALM, BROADLEAF, TALL_PINE, TALL_BROADLEAF, SMALL_TREE, SHRUB }


## One kind of tree, ready to draw.
class TreeKind:
	var model: Mesh
	var card: Mesh
	var card_material: ShaderMaterial
	var impostor: TreeImpostor # Null when its distant trees use the flat card.
	var height: float = 16.0
	var shadows: bool = true
	var until: float = 1.0 # A tree is the first kind whose `until` is above its dice roll.
	var shade_reach: float = 0.0 # Metres of ground darkened round a tree, for each metre of its height.
	var crown: Vector3 = Vector3.ZERO # Middle, half its height and its radius, for each metre of the tree's height.
	var sun_shade: Array[PackedFloat32Array] = [] # See TreeSunShade. Empty = none.

enum SwapStyle { INSTANT, FADE, EASE }
enum TreeDraw { MODELS_THEN_CARDS, MODELS_ONLY, CARDS_ONLY }

signal _build_go_on # Without threads: the half-built cell may go on (see _pause_build()).

const _SHADERS: String = "res://addons/noise_terrain/shaders/"
const _MAX_EDGE_DROP: int = 8 # Edges are stitched to neighbours up to this many levels coarser.
const _MAX_SHAPE_DROP: int = 4 # swap_style EASE: a cell can take the whole shape of one this many levels coarser.
const _EDGE_PARTS: int = 8 # Each edge can meet a different cell along every eighth of it.
const _EDGE_SPAN: float = 0.875 # Below 1, and exact in a float. terrain.gdshader has it too.
# Across each edge of a cell: low z, high z, low x, high x.
const _ACROSS: Array[Vector3i] = [Vector3i(0, 0, -1), Vector3i(0, 0, 1), Vector3i(0, -1, 0), Vector3i(0, 1, 0)]
const _MOST_CUTS: int = 4 # A piece is at least a sixteenth of its cell wide.
const _BARE_LATER: float = 2.0 # Cells too big to have trees wait as if they were this many times further away.
const _FIRST_BUDGET_MS: float = 40.0 # Without threads: at least this many milliseconds a frame until the first big cells are in.
const _FINER_LATER: float = 2.0 # The same for cells that only add detail where there are trees, or soon will be.

var _nodes: Dictionary = {} # Vector3i(lod, x, z) -> MeshInstance3D, built and in the scene
var _desired: Dictionary = {} # Vector3i -> distance, the cells we want on screen
var _base: Dictionary = {} # Every big cell in range. These are always built and kept as a safety net.
var _stand_ins: Dictionary = {} # Vector3i -> distance: middle-sized cells covering a first build (stand_in_levels).
# What is drawn, as squares of the cells' grid that together cover the ground exactly once (see _resolve()).
var _cover: Dictionary = {} # Vector3i square -> Vector3i: the cell drawn there. The same, or a bigger one.
var _drawn: Dictionary = {} # Each cell drawn -> which of its pieces (_pieces) are.
var _mixed: Dictionary = {} # Squares only partly covered by a cell bigger than they are.
var _over: Dictionary = {} # Squares with smaller squares of _cover in them (only for swap_style EASE).
var _inner: Dictionary = {} # Squares outside _was_split with built cells somewhere inside them.
var _missing: Array[Vector3i] = [] # While planning: squares with nothing built yet to draw there.
var _planned: Array[Vector3i] = [] # While planning: square, cell, square, cell...
var _cache: Dictionary = {} # Vector3i -> MeshInstance3D: built cells no longer wanted, kept hidden for reuse.
var _cache_bytes: int = 0
var _was_split: Dictionary = {} # Cells split on the last selection (for the merge margin).
var _build_count: int = 0
var _select_at: Vector3 = Vector3.ZERO # World x, z and altitude term of the last selection.
var _queue: Array[Vector3i] = []
var _view_at: Array = [Vector3.ZERO, Vector3.ZERO] # Camera position and direction at the last sort.
var _running: Dictionary = {} # Cells handed to the builders and not collected yet.
var _handoff: Array[Vector3i] = [] # The ones no builder has picked up yet, most urgent first (_mutex).
var _tasks: Array[int] = [] # WorkerThreadPool ids of the builders at work.
var _builders: int = 0 # Builders at work and how many may be: the extra ones stop after their cell (_mutex).
var _builders_allowed: int = 1
var _pacer: NoiseTerrainPacer = NoiseTerrainPacer.new()
var _frame_at: int = 0 # When the last frame started, in microseconds.
var _was_building: bool = false
var _outline_built: bool = false # Every big cell of the first build is in: pacing starts.
var _display_fps: float = 0.0
var _round_wait: int = 0 # Frames until finished cells are added again.
var _results: Array = []
var _mutex: Mutex = Mutex.new()
var _indices: PackedInt32Array = PackedInt32Array()
var _cuts: int = 0 # Times a cell can be cut in two both ways, to draw only some of its pieces.
var _pieces: Array[PackedByteArray] = [] # The triangles of each piece, as the mesh stores them.
var _all_pieces: PackedByteArray = PackedByteArray() # A one for each.
var _all_indices: PackedByteArray = PackedByteArray() # All of _pieces in a row.
var _square_at: PackedInt32Array = PackedInt32Array() # Where in _indices each square's two triangles start.
var _turns_squares: bool = false # Whether squares may be split along the other diagonal. See _turned().
var _origin_x: float = 0.0
var _origin_z: float = 0.0
var _last_select: Vector3 = Vector3(INF, INF, INF)
var _started: bool = false
var _batch_total: int = 0
var _batch_done: int = 0
var _batch_start: int = 0
var _batch_logged: int = -1
var _tree_kinds: Array[TreeKind] = [TreeKind.new()] # The terrain's own tree, then those in tree_mix.
var _tree_quick_skip: bool = true # Skip dry tree squares by their centre (not with your own tree_moisture()).
var _tree_stride: int = 16 # Floats per tree in the tree buffer: transform, then custom data.
var _tree_ground: Dictionary = {} # Ground colours read from the tree (ImpostorTestTrees.ground_colours()).
var _bake_cache: TreeBakeCache = TreeBakeCache.new()
var _tree_materials: Array[ShaderMaterial] = [] # Card and every model surface: all get the fade values.
var _field_material: ShaderMaterial # Hedges and walls; null without fields.
var _field_lod: int = 100 # The coarsest cell level with hedges and walls.
var _water_node: MeshInstance3D
var _tree_top_lod: int = 0 # The coarsest cell level that gets trees.
var _tree_top_level: int = 0 # The tree level those cells hold (_tree_top_lod + boost).
var _tree_shade_lod: int = 100 # The coarsest cell level whose ground is darkened by trees.
var _tree_tallest: float = 0.0 # The greatest height of any kind.
var _sun_now: Vector3 = Vector3.ZERO # Towards the sun, from set_tree_sun(). Zero = not known.
var _cast_sun: Vector3 = Vector3.ZERO # The sun that new cells have the long shadows of. Zero = none (_mutex).
var _stale: Dictionary = {} # Built cells with the shadows of another sun, to be built again (_cast_sun).
var _tree_fade: Dictionary = {} # Distances shared with the tree shaders; see _setup_tree_fades().
var _lod_altitude: float = 0.0
var _clock: float = 0.0 # Seconds, shared with the tree shaders for fade-ins.
var _swap: NoiseTerrainSwap = NoiseTerrainSwap.new()
var _surface_stream: SurfaceStream # The detailed ground's tiles; null without a surface.
var _surface_change: int = 0 # Counts calls of set_surface(), which may come while the last one is still at work.
var _surface_tiles: int = 4 # Most tiles a frame, as the profile allows.
var _own_ground: bool = false # terrain_material was made here, so its shader may be swapped.
var _closing: bool = false
var _build_until: int = 0 # Without threads: when this frame's building has to stop, in microseconds. 0 = not building.
var _build_paused: bool = false # A cell is half built, waiting for _build_go_on.
var _light: bool = false # The profile in use.
## The start-up stage under way (1 to 3, as in stage_started; 0 before it starts) and its
## name, for a loading screen that connects after it was sent.
var start_stage: int = 0
var start_stage_title: String = ""


func _ready() -> void:
	if settings == null:
		settings = NoiseTerrainSettings.new()
	_light = profile == Profile.LIGHT or (profile == Profile.AUTO and OS.has_feature("web"))
	if _light:
		view_cells = mini(view_cells, light_view_cells)
		cell_resolution = mini(cell_resolution, light_cell_resolution)
		tree_grid = mini(tree_grid, light_tree_grid)
		tree_detail_boost = 0
	if use_threads and (OS.has_feature("nothreads") or (OS.has_feature("web") and not OS.has_feature("threads"))):
		use_threads = false
	if is_compatibility_renderer():
		# Godot 4.8's Compatibility renderer leaves stray data in the instance colours of a MultiMesh
		# that has custom data but no colours, and multiplies vertex colours by it (rainbow trees).
		# So each tree gets a white colour there, between its transform and custom data.
		_tree_stride = 20
	print("[NoiseTerrain] renderer: %s, profile: %s, cell building: %s" % [
		"Compatibility" if is_compatibility_renderer() else "Forward+ / Mobile",
		"light" if _light else "full",
		"worker threads" if use_threads else "main thread, %.0f ms per frame" % main_thread_budget_ms])
	_swap.style = swap_style
	_swap.seconds = swap_seconds
	print("[NoiseTerrain] stage 1/3: preparing noise, curves and override cells")
	await _begin_stage(1, "Preparing the terrain")
	await settings.prepare()
	print("[NoiseTerrain] stage 2/3: materials and tree meshes")
	await _begin_stage(2, "Preparing the trees")
	_make_materials()
	_make_pieces()
	_turns_squares = settings.has_cliffs()
	var sources: Array[Mesh] = _list_tree_kinds()
	_tree_ground = ImpostorTestTrees.ground_colours(sources[0])
	for i: int in sources.size():
		await _bake_tree_card(sources[i], _tree_kinds[i])
		await _bake_tree_impostor(sources[i], _tree_kinds[i])
	_setup_tree_fades()
	await _start_surface()
	if water:
		_make_water()
	await _warm_up()
	print("[NoiseTerrain] stage 3/3: streaming cells (smallest cell %.0f m, view %.1f km)" % [
		settings.cell_size / float(1 << max_lod), view_cells * settings.cell_size / 1000.0])
	await _begin_stage(3, "Building the world")
	_started = true


## Compatibility: has every material drawn once, so that no shader is made while the world is on screen.
func _warm_up() -> void:
	if not warm_up_shaders or not is_compatibility_renderer() or DisplayServer.get_name() == "headless":
		return
	var warmup: NoiseTerrainWarmup = NoiseTerrainWarmup.new()
	warmup.add(terrain_material)
	if _water_node != null:
		warmup.add(water_material, false)
	if _field_material != null:
		warmup.add(_field_material)
	if trees:
		for material: ShaderMaterial in _tree_materials:
			warmup.add(material, true, true, _tree_stride == 20)
	await warmup.run(self)


## Tells a loading screen which stage is next, then waits a frame so it is drawn before the
## (blocking) work of that stage starts.
func _begin_stage(step: int, title: String) -> void:
	start_stage = step
	start_stage_title = title
	stage_started.emit(step, 3, title)
	if is_inside_tree() and not Engine.is_editor_hint():
		# Two, so a whole frame (with its drawing) comes between, wherever this started.
		await get_tree().process_frame
		await get_tree().process_frame


func _exit_tree() -> void:
	_closing = true
	_queue.clear()
	_mutex.lock()
	_handoff.clear()
	_mutex.unlock()
	for task: int in _tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	_tasks.clear()
	if _surface_stream != null:
		_surface_stream.stop()
	_running.clear()


# ---------------------------------------------------------------- public helpers

## True when the game is running on the Compatibility (OpenGL / WebGL) renderer.
static func is_compatibility_renderer() -> bool:
	if RenderingServer.has_method("get_current_rendering_method"):
		return RenderingServer.call("get_current_rendering_method") == "gl_compatibility"
	return str(ProjectSettings.get_setting_with_override("rendering/renderer/rendering_method")) == "gl_compatibility"


## Ground height at a scene position (the position your nodes use).
func get_height(scene_x: float, scene_z: float) -> float:
	return settings.height(scene_x + _origin_x, scene_z + _origin_z)


## Scene position -> true world position (differs after floating-origin shifts).
func to_world(scene_position: Vector3) -> Vector3:
	return scene_position + Vector3(_origin_x, 0.0, _origin_z)


func get_origin() -> Vector2:
	return Vector2(_origin_x, _origin_z)


## True while cells are still being built.
func is_loading() -> bool:
	return _last_select.x == INF or not _queue.is_empty() or not _running.is_empty() or not _stale.is_empty()


## True once there are no holes anywhere in view (every big cell is built), the cells within
## radius metres of the target are on screen at full detail, and so are the cells within
## ahead_radius metres in front of the camera. Good for hiding the world behind a loading
## screen until it looks right, without waiting for every far cell or the ones behind you.
func is_ready_around(radius: float, ahead_radius: float = 0.0) -> bool:
	if _last_select.x == INF:
		return false
	for key: Vector3i in _base:
		if not _nodes.has(key):
			return false
	if _surface_stream != null and not _surface_stream.is_covered():
		return false
	if ahead_radius > 0.0:
		_view_at = _view()
	for key: Vector3i in _desired:
		# Built is not enough: a bigger cell can still cover it while others beside it are
		# missing, so wait until these are actually on screen.
		if _nodes.has(key) and _nodes[key].visible:
			continue
		var d: float = float(_desired[key])
		if d < radius or (d < ahead_radius and _view_factor(key) < 1.0):
			return false
	return true


## Seconds on the tree fade clock (see tree_fresh in tree_fade.gdshaderinc).
func get_tree_clock() -> float:
	return _clock


## The altitude term the cell picker and the tree fades use (height above ground x 0.6).
func get_lod_altitude() -> float:
	return _lod_altitude


## How visible a tree is, as Vector2(model, card), each 0 to 1. Mirrors tree_fade.gdshaderinc
## (without the screen-space dissolve). metric = distance from the detail centre, including
## the altitude term; rank = the tree's rank (INSTANCE_CUSTOM.x).
func tree_weights(metric: float, rank: float) -> Vector2:
	var keep: float = minf(pow(_tree_fade.density / maxf(metric, 1.0), 2.0), 1.0)
	var finest: bool = rank > 0.25 # As tree_thin() in the shader.
	var r: float = lerpf(0.25, 0.6, (rank - 0.25) / 0.75) if finest else rank
	var thin: float = (1.0 - smoothstep(0.6 if finest else 0.25, 1.0, r / keep)) * (1.0 - smoothstep(_tree_fade.far_start, _tree_fade.far_end, metric))
	var share: float = 1.0 - smoothstep(_tree_fade.model_start, _tree_fade.model_end, metric)
	return Vector2(thin * share, thin * (1.0 - share))


func get_cell_count() -> int:
	return _nodes.size()


## Built cells kept hidden for reuse.
func get_cached_count() -> int:
	return _cache.size()


## Estimated memory of the kept cells, in megabytes.
func get_cache_mb() -> float:
	return float(_cache_bytes) / 1048576.0


## How many cells have been built since start-up (reused cells do not count).
func get_build_count() -> int:
	return _build_count


func get_pending_count() -> int:
	return _queue.size() + _running.size()


## How many cells may be built at the same time right now (see target_fps), and at most.
func get_builder_count() -> int:
	return _pacer.builders(get_max_builders())


func get_max_builders() -> int:
	if not use_threads:
		return 1
	return max_jobs if max_jobs > 0 else clampi(OS.get_processor_count() - 2, 1, 6)


## Frames that came late for target_fps while cells were building, since start-up.
func get_late_frame_count() -> int:
	return _pacer.late_frames


# ---------------------------------------------------------------- per frame

func _process(delta: float) -> void:
	if not _started:
		return
	_clock += delta
	_pace()
	var follow: Node3D = target if target != null else get_viewport().get_camera_3d()
	if follow == null:
		return
	var p: Vector3 = follow.global_position
	if shift_distance > 0.0 and Vector2(p.x, p.z).length() > shift_distance:
		_shift_origin(follow)
		p = follow.global_position
	_lod_altitude = maxf(p.y - get_height(p.x, p.z), 0.0) * 0.6
	for m: ShaderMaterial in _fade_materials():
		m.set_shader_parameter("lod_center", p)
		m.set_shader_parameter("lod_altitude", _lod_altitude)
		m.set_shader_parameter("tree_clock", _clock)
		m.set_shader_parameter("swap_clock", _clock)
	var smallest: float = settings.cell_size / float(1 << max_lod)
	if p.distance_to(_last_select) > smallest * 0.35:
		_last_select = p
		# Add finished cells first: _select() then works out what to show once for both.
		_collect(false)
		_select(p.x + _origin_x, p.y, p.z + _origin_z)
		_start_jobs()
	else:
		if _queue.size() > 1 and _view_turned():
			_sort_queue()
		_start_jobs()
		_collect(true)
	_check_sun()
	_swap.tick(_clock)
	if _swap.is_due(_clock):
		_resolve()
	_update_surface()
	if _water_node != null:
		_water_node.position = Vector3(snappedf(p.x, 64.0), settings.sea_level + settings.tide, snappedf(p.z, 64.0))


## Measures the last frame and sets how hard to work in this one (see NoiseTerrainPacer).
func _pace() -> void:
	# The real clock: delta is smoothed by Godot, which hides late frames.
	var now: int = Time.get_ticks_usec()
	var frame_ms: float = float(now - _frame_at) / 1000.0
	var first: bool = _frame_at == 0
	_frame_at = now
	_pacer.target_fps = target_fps
	if first or Engine.get_process_frames() % 120 == 0:
		_display_fps = _find_display_fps()
	# The first big cells go at full speed: there is nothing to look at until they are in.
	if not _outline_built:
		_outline_built = not _base.is_empty() and _nodes.has_all(_base.keys())
	elif not first:
		_pacer.update(frame_ms, _was_building, _display_fps)
	_was_building = is_loading() or (_surface_stream != null and _surface_stream.intBakedNow > 0)


## The most frames per second the frame cap and the screen allow (0 = no limit).
func _find_display_fps() -> float:
	var most: float = float(Engine.max_fps)
	if DisplayServer.get_name() != "headless" and DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		var screen: float = DisplayServer.screen_get_refresh_rate()
		if screen > 0.0:
			most = minf(most, screen) if most > 0.0 else screen
	return most


func _shift_origin(follow: Node3D) -> void:
	var s: float = settings.cell_size
	var p: Vector3 = follow.global_position
	var offset: Vector3 = Vector3(snappedf(p.x, s), 0.0, snappedf(p.z, s))
	if offset == Vector3.ZERO:
		return
	_origin_x += offset.x
	_origin_z += offset.z
	for key: Vector3i in _nodes:
		_nodes[key].position -= offset
	for key: Vector3i in _cache:
		_cache[key].position -= offset
	_swap.shift(offset)
	if move_target_on_shift:
		follow.global_position -= offset
	_last_select -= offset
	_push_origin()
	print("[NoiseTerrain] floating origin moved to (%.0f, %.0f)" % [_origin_x, _origin_z])
	origin_shifted.emit(offset)


## Wet ground: darker, smoother, with puddles on the flat, and drying behind weather that moves on. Call it every frame.
## `map` says where it rains, as WebCloudRenderer.get_wet_map() gives it: "texture" (blue = how hard it rains, red = sunlight that
## gets through the clouds), "centre" and "size" in metres of the scene, "plane", "top", "slant" and "travel"
## (see shaders/wet.gdshaderinc). Empty = all dry. `wetness` goes from 1 to 0 as the land dries.
func set_rain(map: Dictionary, wetness: float = 1.0) -> void:
	if terrain_material == null:
		return
	var on: bool = not map.is_empty() and wetness > 0.0
	if on != (terrain_material.get_shader_parameter("rain_on") == true):
		terrain_material.set_shader_parameter("rain_on", on)
	if not on:
		return
	terrain_material.set_shader_parameter("rain_map", map.texture)
	for value: String in ["centre", "size", "plane", "top", "slant", "travel"]:
		terrain_material.set_shader_parameter("rain_" + value, map[value])
	terrain_material.set_shader_parameter("rain_wetness", wetness)


func _push_origin() -> void:
	terrain_material.set_shader_parameter("world_origin", Vector2(_origin_x, _origin_z))
	for m: ShaderMaterial in _tree_materials:
		m.set_shader_parameter("tree_patch_origin", get_origin())
	if _field_material != null:
		_field_material.set_shader_parameter("world_origin", Vector2(_origin_x, _origin_z))
	if water_material != null:
		water_material.set_shader_parameter("origin_wrap", Vector2(fposmod(_origin_x, 1024.0), fposmod(_origin_z, 1024.0)))


# ---------------------------------------------------------------- choosing cells

func _select(wx: float, wy: float, wz: float) -> void:
	var s: float = settings.cell_size
	var altitude: float = maxf(wy - settings.height(wx, wz), 0.0) * 0.6
	_desired.clear()
	_base.clear()
	var cx: int = floori(wx / s)
	var cz: int = floori(wz / s)
	var reach: float = (float(view_cells) + 0.5) * (float(view_cells) + 0.5)
	var split_now: Dictionary = {}
	for dz: int in range(-view_cells, view_cells + 1):
		for dx: int in range(-view_cells, view_cells + 1):
			if float(dx * dx + dz * dz) <= reach:
				_base[Vector3i(0, cx + dx, cz + dz)] = true
				_visit(0, cx + dx, cz + dz, wx, wz, altitude, split_now)
	_was_split = split_now
	_select_at = Vector3(wx, wz, altitude)
	_pick_stand_ins(wx, wz, altitude)
	_reuse_cached()
	_queue.clear()
	for key: Vector3i in _desired:
		if not _nodes.has(key) and not _running.has(key):
			_queue.append(key)
	for key: Vector3i in _stand_ins:
		if not _nodes.has(key) and not _running.has(key):
			_queue.append(key)
	for key: Vector3i in _base:
		if not _desired.has(key) and not _nodes.has(key) and not _running.has(key):
			_queue.append(key)
	_sort_queue()
	_take_kept()
	var waiting: int = _queue.size() + _running.size()
	if waiting > 0:
		if _batch_done >= _batch_total:
			_batch_done = 0
			_batch_start = Time.get_ticks_msec()
			_batch_logged = -1
		_batch_total = _batch_done + waiting
	_resolve()
	_trim_cache(wx, wz, altitude)


## Stand-ins for finer cells still to come where only something much coarser is shown: their ancestor at the
## stand-in level, which takes a quarter of the building or less.
func _pick_stand_ins(wx: float, wz: float, altitude: float) -> void:
	var old: Dictionary = _stand_ins
	_stand_ins = {}
	var level: int = _stand_in_level()
	if level <= 0:
		return
	for key: Vector3i in _desired:
		if key.x <= level or _nodes.has(key):
			continue
		var k: Vector3i = key
		while k.x > level:
			k = _parent(k)
		# Keep the stand-ins already chosen while their cells are still coming.
		if not _stand_ins.has(k) and (old.has(k) or _shown_level(key) < level - 1):
			_stand_ins[k] = _cell_distance(k, wx, wz, altitude)


func _visit(lod: int, x: int, z: int, wx: float, wz: float, altitude: float, split_now: Dictionary) -> void:
	var size: float = settings.cell_size / float(1 << lod)
	var key: Vector3i = Vector3i(lod, x, z)
	var distance: float = _cell_distance(key, wx, wz, altitude)
	# Split at the usual distance; once split, merge back only a little further out. (Only the
	# merge moves: a coarse cell is never shown closer than size x lod_distance, which the tree
	# fades rely on.)
	var limit: float = size * lod_distance * (merge_margin if _was_split.has(key) else 1.0)
	if lod < max_lod and distance < limit:
		split_now[key] = true
		for j: int in 2:
			for i: int in 2:
				_visit(lod + 1, x * 2 + i, z * 2 + j, wx, wz, altitude, split_now)
	else:
		_desired[key] = distance


func _cell_distance(key: Vector3i, wx: float, wz: float, altitude: float) -> float:
	var size: float = settings.cell_size / float(1 << key.x)
	var dx: float = wx - clampf(wx, float(key.y) * size, float(key.y + 1) * size)
	var dz: float = wz - clampf(wz, float(key.z) * size, float(key.z + 1) * size)
	return sqrt(dx * dx + dz * dz + altitude * altitude)


# ---------------------------------------------------------------- the cell cache

## Brings kept cells that are wanted again back into play (still hidden: _resolve shows them
## when it is their turn). Their trees fade in as for a newly built cell.
func _reuse_cached() -> void:
	if _cache.is_empty():
		return
	for wanted: Dictionary in [_desired, _base, _stand_ins]:
		for key: Vector3i in wanted:
			if _nodes.has(key) or not _cache.has(key):
				continue
			var cell: MeshInstance3D = _cache[key]
			_cache.erase(key)
			_cache_bytes -= int(cell.get_meta("bytes", 0))
			if cell.get_child_count() > 0:
				cell.set_meta("fresh_rank", _fresh_rank(key))
			_nodes[key] = cell


## Cells waiting to be built that are in kept_cells already go straight to the finished ones.
func _take_kept() -> void:
	if kept_cells == null:
		return
	var left: Array[Vector3i] = []
	var found: Array[Dictionary] = []
	for i: int in range(_queue.size() - 1, -1, -1): # Most urgent first.
		var key: Vector3i = _queue[i]
		var r: Dictionary = kept_cells.get_cell(key)
		if r.is_empty():
			left.append(key)
			continue
		# The materials may be those of an earlier terrain, and pieces of the cell may have been left out.
		r.mesh.surface_set_material(0, terrain_material)
		if not _swap.masks:
			RenderingServer.mesh_surface_update_index_region(r.mesh.get_rid(), 0, 0, _all_indices if r.indices.is_empty() else r.indices)
		if r.edge_mesh != null:
			r.edge_mesh.surface_set_material(0, _field_material)
		_running[key] = true
		found.append(r)
	if found.is_empty():
		return
	left.reverse()
	_queue = left
	_mutex.lock()
	_results.append_array(found)
	_mutex.unlock()


## Hides a cell that is no longer wanted and keeps it for reuse.
func _retire(key: Vector3i) -> void:
	var cell: MeshInstance3D = _nodes[key]
	_nodes.erase(key)
	cell.visible = false
	if _stale.has(key): # Its shadows are out of date: not worth keeping.
		_stale.erase(key)
		cell.queue_free()
		return
	if cell.has_meta("fresh_rank"):
		cell.remove_meta("fresh_rank")
	_cache[key] = cell
	_cache_bytes += int(cell.get_meta("bytes", 0))


## Drops kept cells once you are far enough away (keep_distance_factor times the distance at
## which each stops being shown), then the furthest ones while over the memory limit.
func _trim_cache(wx: float, wz: float, altitude: float) -> void:
	if _cache.is_empty():
		return
	var distances: Dictionary = {}
	for key: Vector3i in _cache.keys():
		var size: float = settings.cell_size / float(1 << key.x)
		var shown_until: float = 2.0 * size * lod_distance * merge_margin
		var distance: float = _cell_distance(key, wx, wz, altitude)
		if distance > shown_until * maxf(keep_distance_factor, 1.0):
			_drop_cached(key)
		else:
			distances[key] = distance
	var limit: int = int(cache_memory_mb * 1048576.0)
	if _cache_bytes <= limit:
		return
	var order: Array = distances.keys()
	order.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return distances[a] > distances[b])
	for key: Vector3i in order:
		if _cache_bytes <= limit:
			break
		_drop_cached(key)


func _drop_cached(key: Vector3i) -> void:
	var cell: MeshInstance3D = _cache[key]
	_cache.erase(key)
	_cache_bytes -= int(cell.get_meta("bytes", 0))
	cell.queue_free()


## Orders the waiting cells, most urgent last, so pop_back() hands it out. Big cells always
## go first (they are the safety net), then the rest by urgency: distance measured in cell widths,
## shortened for cells in front of the camera and lengthened for those behind it, for cells too big
## to have trees, and for finer cells where trees show already.
func _sort_queue() -> void:
	_view_at = _view()
	var urgency: Dictionary = {}
	var soonest: Dictionary = {} # Piece of a bare cell -> the most urgent cell in it.
	for key: Vector3i in _queue:
		urgency[key] = _urgency(key)
		var piece: Vector3i = _piece_of(key)
		if piece.x >= 0:
			soonest[piece] = minf(soonest.get(piece, INF), urgency[key])
	# A piece only gives way once all in it is built, what is beside and behind you too: one after the other.
	for key: Vector3i in _queue:
		var piece: Vector3i = _piece_of(key)
		if piece.x >= 0:
			urgency[key] = soonest[piece] + urgency[key] * 0.001
	_queue.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return urgency[a] > urgency[b])


## The smallest piece of the bare cell shown now that has to give way before a waiting cell can show. x = -1: none,
## or it is waiting only to add detail.
func _piece_of(key: Vector3i) -> Vector3i:
	var level: int = _shown_level(key)
	if level < 0 and not _nodes.has(_root_of(key)):
		level = 0 # Nothing there yet: its big cell comes first.
	if key.x == 0 or level < 0 or _has_trees(level) or (not _stand_ins.has(key) and _stand_ins.has(_parent(key))):
		return Vector3i(-1, 0, 0)
	var up: int = key.x - level - _cuts
	return Vector3i(key.x - up, key.y >> up, key.z >> up) if up > 0 else key


func _urgency(key: Vector3i) -> float:
	if key.x == 0:
		return -3000000.0
	var distance: float = _desired.get(key, _stand_ins.get(key, 0.0))
	var u: float = distance * float(1 << key.x) / settings.cell_size * _view_factor(key)
	if not trees or _stand_ins.has(key):
		return u
	if not _has_trees(key.x):
		return u * _BARE_LATER
	return u * _FINER_LATER if _stand_ins.has(_parent(key)) or _has_trees(_shown_level(key)) else u


## The level stand-ins are built at (0 when there are none).
func _stand_in_level() -> int:
	# At least level 2: anything coarser hides too little of the big cell's coarseness to be worth it.
	var level: int = maxi(max_lod - stand_in_levels, 2)
	return level if stand_in_levels > 0 and level < max_lod else 0


## The camera's position (scene) and the way it looks, or a zero direction if there is none.
func _view() -> Array:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return [Vector3.ZERO, Vector3.ZERO]
	return [camera.global_position, -camera.global_transform.basis.z]


func _view_turned() -> bool:
	var now: Array = _view()
	var was: Vector3 = _view_at[1]
	var dir: Vector3 = now[1]
	if dir == Vector3.ZERO or was == Vector3.ZERO:
		return false
	return was.dot(dir) < cos(deg_to_rad(view_resort_degrees))


## 1 / view_priority straight ahead, 1 at the side, view_priority behind.
func _view_factor(key: Vector3i) -> float:
	var dir: Vector3 = _view_at[1]
	if dir == Vector3.ZERO or view_priority <= 1.0:
		return 1.0
	var size: float = settings.cell_size / float(1 << key.x)
	var cx: float = (float(key.y) + 0.5) * size
	var cz: float = (float(key.z) + 0.5) * size
	var centre: Vector3 = Vector3(cx - _origin_x, settings.height(cx, cz), cz - _origin_z)
	var to: Vector3 = centre - (_view_at[0] as Vector3)
	if to.length() < size * 0.75:
		return 1.0 / view_priority # The camera is over this cell: it is in view whatever the angle.
	var facing: float = to.normalized().dot(dir)
	return pow(view_priority, -clampf(facing * 1.4, -1.0, 1.0))


static func _parent(key: Vector3i) -> Vector3i:
	return Vector3i(key.x - 1, floori(key.y / 2.0), floori(key.z / 2.0))


## Decides what is drawn, square by square: the wanted cell where it is built, or else the best there is. An old
## cell stays until everything replacing it is ready. A big, bare cell gives way piece by piece: it is drawn only
## where smaller ones are missing. A cell with trees goes all at once, as its trees cannot be cut. So the
## ground never has a hole and never draws twice, even if flying outruns the builders.
func _resolve() -> void:
	_inner.clear()
	for key: Vector3i in _nodes:
		if _desired.has(key): # What is round those is in _was_split.
			continue
		var k: Vector3i = key
		while k.x > 0:
			k = _parent(k)
			if _inner.has(k) or _was_split.has(k):
				break
			_inner[k] = true
	var before: Array[Vector3i] = _planned
	_planned = []
	for root: Vector3i in _base:
		if _nodes.has(root): # Until then there is nothing to fall back on.
			_plan(root, 0, false)
	_missing.clear()
	var changed: bool = _planned != before
	if changed:
		_draw_planned()
	if changed or swap_style == SwapStyle.EASE:
		_swap.update(_nodes, _drawn, _cover, _mixed, _clock)
	if changed:
		_start_fresh_fades()
	for key: Vector3i in _nodes.keys():
		if not (_drawn.has(key) or _desired.has(key) or _base.has(key) or _stand_ins.has(key)):
			_retire(key)


## Switches cells and their pieces on and off as planned.
func _draw_planned() -> void:
	_cover = {} # New ones, as _swap still needs the old.
	_mixed = {}
	_over.clear()
	var was_drawn: Dictionary = _drawn
	_drawn = {}
	for i: int in range(0, _planned.size(), 2):
		var square: Vector3i = _planned[i]
		var key: Vector3i = _planned[i + 1]
		_cover[square] = key
		if swap_style == SwapStyle.EASE:
			var above: Vector3i = square
			while above.x > 0:
				above = _parent(above)
				if _over.has(above):
					break
				_over[above] = true
		if square == key:
			_drawn[key] = _all_pieces
			continue
		var k: Vector3i = _parent(square)
		while k.x > key.x and not _mixed.has(k):
			_mixed[k] = true
			k = _parent(k)
		if not _drawn.has(key):
			var none: PackedByteArray = PackedByteArray()
			none.resize(_pieces.size())
			_drawn[key] = none
		mark_pieces(_drawn[key], _cuts, key, square)

	for key: Vector3i in was_drawn:
		if not _drawn.has(key) and _nodes.has(key):
			_nodes[key].visible = false
	for key: Vector3i in _drawn:
		var cell: MeshInstance3D = _nodes[key]
		_draw_pieces(cell, _drawn[key])
		cell.visible = true
	if swap_style != SwapStyle.EASE: # Easing moves the edges itself.
		_update_edge_drops()


## Plans what is drawn in a square of the grid. What nothing can be drawn for goes to _missing, for a bigger cell
## to fill in. limit = the finest squares that bigger cell can be cut into. frozen = what is drawn here now has to
## stay, as it is still easing from one shape to another (swap_style EASE).
func _plan(square: Vector3i, limit: int, frozen: bool) -> void:
	var built: bool = _nodes.has(square) and (not frozen or _drawn.has(square))
	var held: bool = false # Smaller cells are still easing into this one.
	if built and not frozen and swap_style == SwapStyle.EASE:
		if _desired.has(square) and _over.has(square):
			held = _swap.holds_merge(square, _clock)
			frozen = held
		elif _drawn.has(square):
			frozen = _swap.is_easing(square, _clock)
	if (built and _desired.has(square) and not held) or not (_was_split.has(square) or _inner.has(square)):
		if built:
			_planned.append(square)
			_planned.append(square)
		else:
			_missing.append(square)
		return
	var cuts: int = _cuts if built and not _has_trees(square.x) else 0
	var planned: int = _planned.size()
	var missing: int = _missing.size()
	for j: int in 2:
		for i: int in 2:
			_plan(Vector3i(square.x + 1, square.y * 2 + i, square.z * 2 + j), square.x + cuts if cuts > 0 else limit, frozen)
	if _missing.size() == missing or (held and not _drawn.has(square)):
		return # (Held: a bigger cell goes on filling in what it fills in now.)
	var nothing: bool = planned == _planned.size()
	if built and cuts > 0 and not nothing:
		for i: int in range(missing, _missing.size()):
			_planned.append(_missing[i])
			_planned.append(square)
		_missing.resize(missing)
		return
	if built and not nothing and square.x <= limit and not _drawn.has(square):
		# Not over smaller cells that show already, if something else can fill in beside them.
		for i: int in range(planned, _planned.size(), 2):
			if _drawn.has(_planned[i + 1]):
				return
	if built or nothing or square.x >= limit: # The whole square, and nothing smaller in it.
		_planned.resize(planned)
		_missing.resize(missing)
		if built:
			_planned.append(square)
			_planned.append(square)
		else:
			_missing.append(square)


## Whether cells of this level can have trees.
func _has_trees(level: int) -> bool:
	return trees and level >= _tree_top_lod


## Marks the pieces of a cell that lie in a smaller square, or have it in them.
static func mark_pieces(part: PackedByteArray, cuts: int, key: Vector3i, square: Vector3i) -> void:
	var deeper: int = mini(square.x - key.x, cuts)
	var up: int = square.x - key.x - deeper
	var wide: int = 1 << (cuts - deeper) # Of the square, in pieces.
	var column: int = ((square.y >> up) - (key.y << deeper)) * wide
	var row: int = ((square.z >> up) - (key.z << deeper)) * wide
	for j: int in range(row, row + wide):
		for i: int in range(column, column + wide):
			part[(j << cuts) + i] = 1


## Leaves out the other pieces of a cell: their triangles become points, which are never drawn.
func _draw_pieces(cell: MeshInstance3D, part: PackedByteArray) -> void:
	if cell.get_meta("pieces", _all_pieces) == part:
		return
	cell.set_meta("pieces", part)
	if _swap.masks: # The old pieces are needed for a moment longer, to dissolve.
		_swap.mask(cell, part)
		return
	var own: PackedByteArray = cell.get_meta("indices", _all_indices)
	var indices: PackedByteArray = PackedByteArray()
	var start: int = 0
	for i: int in part.size():
		var end: int = start + _pieces[i].size()
		if part[i] == 1:
			indices.append_array(own.slice(start, end))
		start = end
	indices.resize(_indices.size() * 2) # The rest is 0.
	RenderingServer.mesh_surface_update_index_region(cell.mesh.get_rid(), 0, 0, indices)


## The level of the cell shown in a square: the square's own or coarser. -1 = none, or finer ones.
func _shown_level(square: Vector3i) -> int:
	var k: Vector3i = square
	while not _cover.has(k):
		if k.x == 0:
			return -1
		k = _parent(k)
	return _cover[k].x


## Tells each shown cell how many levels coarser the shown cell across each of its edges is
## (0 when it is the same size or finer), so the terrain shader can bend the edge onto it.
func _update_edge_drops() -> void:
	for key: Vector3i in _drawn:
		var cell: MeshInstance3D = _nodes[key]
		var drops: Vector4i = Vector4i(_edge_drops(key, 0), _edge_drops(key, 1), _edge_drops(key, 2), _edge_drops(key, 3))
		if cell.get_meta("edge_drop", Vector4i.ZERO) != drops:
			cell.set_meta("edge_drop", drops)
			cell.set_instance_shader_parameter("edge_drop", drops)


## For one edge (as in _ACROSS): 8 numbers of 4 bits, one for each eighth of it.
func _edge_drops(key: Vector3i, e: int) -> int:
	var next: Vector3i = key + _ACROSS[e]
	if not _mixed.has(next):
		return 0x11111111 * _drop(key.x, _shown_level(next))
	# Smaller cells there, and pieces of a bigger one.
	var drops: int = 0
	for part: int in _EDGE_PARTS:
		drops |= _drop(key.x, _shown_level(part_square(next, e ^ 1, part))) << (part * 4)
	return drops


## The small square just inside an eighth of an edge.
static func part_square(key: Vector3i, e: int, part: int) -> Vector3i:
	var x: int = part if e < 2 else (0 if e == 2 else 7)
	var z: int = part if e >= 2 else (0 if e == 0 else 7)
	return Vector3i(key.x + 3, key.y * 8 + x, key.z * 8 + z)


## How many levels coarser the cell across an edge is, where it is.
static func _drop(level: int, across: int) -> int:
	return clampi(level - across, 0, _MAX_EDGE_DROP) if across >= 0 else 0


## Starts the fade-in of a cell's new trees the first time it is shown.
func _start_fresh_fades() -> void:
	for key: Vector3i in _drawn:
		var cell: MeshInstance3D = _nodes[key]
		if cell.has_meta("fresh_rank"):
			var rank: float = cell.get_meta("fresh_rank")
			cell.remove_meta("fresh_rank")
			for child: Node in cell.get_children():
				if child is MultiMeshInstance3D:
					child.set_instance_shader_parameter("fresh_rank", rank)
					child.set_instance_shader_parameter("fresh_time", _clock)


static func _root_of(key: Vector3i) -> Vector3i:
	var k: Vector3i = key
	while k.x > 0:
		k = _parent(k)
	return k


# ---------------------------------------------------------------- building cells

func _start_jobs() -> void:
	if _queue.is_empty() and not _stale.is_empty():
		_queue_stale()
	if not use_threads:
		# No threads: build here, most urgent first, until this frame's time budget is spent.
		if _round_wait > 0:
			return # Easing off: _collect() counts the frames down.
		# _build() stops when the time is up, and goes on from there in the next frame.
		var budget: float = main_thread_budget_ms if _outline_built else maxf(main_thread_budget_ms, _FIRST_BUDGET_MS)
		_build_until = Time.get_ticks_usec() + roundi(budget * 1000.0)
		while Time.get_ticks_usec() < _build_until:
			if _build_paused:
				_build_go_on.emit()
			elif _queue.is_empty():
				break
			else:
				var key: Vector3i = _queue.pop_back()
				_running[key] = true
				_build(key)
		_build_until = 0
		return
	var limit: int = get_builder_count()
	for i: int in range(_tasks.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_tasks[i]):
			WorkerThreadPool.wait_for_task_completion(_tasks[i])
			_tasks.remove_at(i)
	# Keep one spare cell per builder, so a builder that finishes goes straight on to the next
	# instead of idling until the next frame. No more than that: the queue is re-sorted as you move.
	_mutex.lock()
	_builders_allowed = limit
	while _handoff.size() < limit and not _queue.is_empty():
		var key: Vector3i = _queue.pop_back()
		_running[key] = true
		_handoff.append(key)
	var wanted: int = mini(limit, _tasks.size() + _handoff.size())
	_builders += maxi(wanted - _tasks.size(), 0)
	_mutex.unlock()
	# High priority: Godot only lets low-priority tasks use 30% of its worker threads (one
	# thread on a 4-core machine, two on 8), whatever max_jobs says. The limit above is what
	# leaves processor time for the game.
	while _tasks.size() < wanted:
		_tasks.append(WorkerThreadPool.add_task(_build_waiting, true, "NoiseTerrain cells"))


## Without threads: makes _build() wait for the next frame. Call it when _time_is_up().
func _pause_build() -> void:
	_build_paused = true
	await _build_go_on
	_build_paused = false


## True when _build() runs on the main thread and has had this frame's time. Never on a worker thread.
func _time_is_up() -> bool:
	return _build_until > 0 and Time.get_ticks_usec() >= _build_until


## One builder, on a worker thread: builds the handed-over cells until there are none left, or
## until there are more builders than allowed.
func _build_waiting() -> void:
	while not _closing:
		_mutex.lock()
		var waiting: bool = not _handoff.is_empty() and _builders <= _builders_allowed
		var key: Vector3i = _handoff.pop_front() if waiting else Vector3i.ZERO
		if not waiting:
			_builders -= 1
		_mutex.unlock()
		if not waiting:
			return
		_build(key)


## Adds finished cells to the scene. show_now = false leaves what is shown to a _select() that
## follows in the same frame.
func _collect(show_now: bool) -> void:
	if _round_wait > 0:
		_round_wait -= 1
		return
	_mutex.lock()
	var take: int = mini(cells_per_frame, _results.size())
	var ready: Array = _results.slice(0, take)
	_results = _results.slice(take)
	_mutex.unlock()
	if ready.is_empty():
		return
	_round_wait = _pacer.frames_per_round() - 1
	for r: Dictionary in ready:
		var key: Vector3i = r.key
		_running.erase(key)
		_batch_done += 1
		if kept_cells == null:
			_build_count += 1
		elif not is_same(kept_cells.get_cell(key), r): # Not one that came from there.
			_build_count += 1
			kept_cells.keep(r, _cell_bytes(r))
		if _nodes.has(key):
			_renew_cell(_nodes[key], r)
			continue
		if _cache.has(key):
			continue
		_add_cell(r)
		if r.cast_sun != _cast_sun:
			_stale[key] = true
		if not (_desired.has(key) or _base.has(key) or _stand_ins.has(key)):
			_retire(key) # Arrived after it stopped being wanted: keep it for later.
	if show_now:
		_resolve()
		_trim_cache(_select_at.x, _select_at.y, _select_at.z)
	_report()


func _report() -> void:
	progress.emit(_batch_done, _batch_total)
	if _batch_total < 20 and not log_all_batches:
		return
	@warning_ignore("integer_division")
	var tenth: int = _batch_done * 10 / maxi(_batch_total, 1)
	if tenth != _batch_logged:
		_batch_logged = tenth
		@warning_ignore("integer_division")
		var percent: int = _batch_done * 100 / maxi(_batch_total, 1)
		print("[NoiseTerrain] building cells: %d / %d (%d%%), %d on screen" % [
			_batch_done, _batch_total, percent, _nodes.size()])
	if _batch_done >= _batch_total:
		print("[NoiseTerrain] batch finished: %d cells in %.2f s" % [
			_batch_total, float(Time.get_ticks_msec() - _batch_start) / 1000.0])


func _add_cell(r: Dictionary) -> void:
	var cell: MeshInstance3D = MeshInstance3D.new()
	cell.mesh = r.mesh
	cell.position = Vector3(r.x - _origin_x, 0.0, r.z - _origin_z)
	cell.visible = false
	if r.tree_count > 0:
		cell.set_meta("fresh_rank", _fresh_rank(r.key))
		# Cards everywhere (the shader hides them up close); models as well in close cells,
		# so the two can dissolve into each other by distance instead of swapping per cell.
		for i: int in _tree_kinds.size():
			var buffer: PackedFloat32Array = r.tree_buffers[i]
			if buffer.is_empty():
				continue
			var kind: TreeKind = _tree_kinds[i]
			var box: AABB = r.mesh.custom_aabb
			cell.add_child(_tree_instance(buffer, box, kind.card, kind.card_material, false))
			if _cell_has_models(r.size):
				cell.add_child(_tree_instance(buffer, box, kind.model, null, tree_shadows and kind.shadows)) # Materials are on the mesh.
	if r.edge_mesh != null:
		var edges: MeshInstance3D = MeshInstance3D.new()
		edges.mesh = r.edge_mesh
		edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if fields.shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cell.add_child(edges)
	if not r.indices.is_empty():
		cell.set_meta("indices", r.indices)
	cell.set_meta("bytes", _cell_bytes(r))
	add_child(cell)
	_nodes[r.key] = cell


## Estimated GPU memory of a finished cell: vertex (position, normal, colour, edge stitching), 16-bit indices, tree
## instances (cards everywhere, models as well in close cells), hedges and walls.
func _cell_bytes(r: Dictionary) -> int:
	var edge_bytes: int = 0
	if r.edge_mesh != null:
		edge_bytes = r.edge_mesh.surface_get_array_len(0) * 28 + r.edge_mesh.surface_get_array_index_len(0) * 2
	var trees_bytes: int = r.tree_count * 64 * (2 if _cell_has_models(r.size) else 1)
	var vertex_bytes: int = (68 if swap_style == SwapStyle.EASE else 52) + (8 if r.cast_sun != Vector3.ZERO else 0)
	return r.vertex_count * vertex_bytes + _indices.size() * 2 + trees_bytes + edge_bytes


# ---------------------------------------------------------------- long shadows of trees

## Tells the terrain where the sun is, for the fake shadows of trees far away: the direction towards it, and
## where real shadows fade out, in metres in front of the camera (0, 0 = there are none, so the fakes show from
## right up close). NoiseTerrainSky calls this for its sun; call it yourself if you don't use that node.
func set_tree_sun(direction: Vector3, from: float, to: float) -> void:
	_sun_now = direction.normalized()
	if _tree_fade.is_empty():
		return
	var end: float = minf(to, _tree_fade.model_end) if tree_shadows else 0.0 # Only models cast real ones.
	var range_now: Vector2 = Vector2(minf(from, end * 0.8), end) if end > 0.0 else Vector2.ZERO
	for m: ShaderMaterial in _fade_materials():
		m.set_shader_parameter("tree_sun", _sun_now)
		m.set_shader_parameter("tree_sun_from", range_now)


func _push_fake_shadows() -> void:
	if _tree_fade.is_empty():
		return
	for m: ShaderMaterial in _fade_materials():
		m.set_shader_parameter("tree_cast_strength", tree_cast_strength if trees else 0.0)
		m.set_shader_parameter("tree_sun_shade_strength", tree_sun_shade_strength if tree_sun_shade else 0.0)


## Has the ground worked out again once the sun has moved enough to see, or the long shadows are switched on.
func _check_sun() -> void:
	if tree_cast_strength <= 0.0 or _sun_now == Vector3.ZERO or not trees:
		if _cast_sun != Vector3.ZERO: # Switched off: new cells do without.
			_mutex.lock()
			_cast_sun = Vector3.ZERO
			_mutex.unlock()
			_stale.clear()
		return
	if _cast_sun != Vector3.ZERO and _cast_sun.angle_to(_sun_now) < deg_to_rad(3.0):
		return
	_mutex.lock()
	_cast_sun = _sun_now
	_mutex.unlock()
	for key: Vector3i in _cache.keys():
		if key.x >= _tree_shade_lod:
			_drop_cached(key)
	for key: Vector3i in _nodes:
		if key.x >= _tree_shade_lod:
			_stale[key] = true


## Hands out built cells whose shadows are out of date, once nothing else is waiting. Nearest first.
func _queue_stale() -> void:
	for key: Vector3i in _stale.keys():
		if not _nodes.has(key):
			_stale.erase(key)
		elif not _running.has(key):
			_queue.append(key)
	_sort_queue()


## Gives a cell the ground it was built again with. Its trees are the same, so they stay.
func _renew_cell(cell: MeshInstance3D, r: Dictionary) -> void:
	if r.cast_sun != _cast_sun:
		return # The sun has moved on again: it is still waiting.
	_stale.erase(r.key)
	cell.mesh = r.mesh
	cell.remove_meta("pieces") # All of them are there again.
	if _drawn.has(r.key):
		_draw_pieces(cell, _drawn[r.key])


## Whether a cell of this size carries tree models (it always carries cards).
func _cell_has_models(size: float) -> bool:
	match tree_draw:
		TreeDraw.MODELS_ONLY:
			return true
		TreeDraw.CARDS_ONLY:
			return false
	return size <= tree_model_cell_size


## Which of a new cell's trees are new compared with what is on screen now: trees ranked at or
## above the returned value. Splitting from a bigger cell: the ones that cell lacked. Merging
## from smaller cells: none (2.0). Nothing there before: all of them (0.0).
func _fresh_rank(key: Vector3i) -> float:
	var level: int = _shown_level(key)
	if level >= 0:
		return pow(0.25, float(max_lod - _tree_level(level))) if _has_trees(level) else 0.0
	for other: Vector3i in _nodes:
		if other.x > key.x and _nodes[other].visible:
			var shift: int = other.x - key.x
			if Vector3i(key.x, other.y >> shift, other.z >> shift) == key:
				return 2.0
	return 0.0


func _tree_instance(buffer: PackedFloat32Array, box: AABB, mesh: Mesh, material: Material, shadows: bool) -> MultiMeshInstance3D:
	var multi: MultiMesh = MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = _tree_stride == 20 # Set in _ready().
	multi.use_custom_data = true
	multi.mesh = mesh
	@warning_ignore("integer_division") # Always whole trees.
	multi.instance_count = buffer.size() / _tree_stride
	multi.buffer = buffer
	multi.custom_aabb = box
	var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
	instance.multimesh = multi
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance


## The tree level a cell holds: its own level plus the boost, at most the finest.
func _tree_level(cell_level: int) -> int:
	return mini(cell_level + tree_detail_boost, max_lod)


## Forest cover from 0 to 1. Used for the ground colour and for placing trees.
static func forest_cover(s: NoiseTerrainSettings, moist: float, h: float, normal_y: float) -> float:
	if moist <= 0.46: # Most of the ground: quicker.
		return 0.0
	return smoothstep(0.46, 0.6, moist) * smoothstep(s.sea_level + 2.0, s.sea_level + 10.0, h) \
			* smoothstep(s.tree_line + 150.0, s.tree_line - 150.0, h) * smoothstep(0.74, 0.88, normal_y)


## Runs on a worker thread. Reads settings only; touches nothing in the scene. Without threads it runs on the main
## one, a few rows at a time (see _start_jobs()); the result is the same.
func _build(key: Vector3i) -> void:
	if _closing:
		return
	_mutex.lock()
	var cast_sun: Vector3 = _cast_sun
	_mutex.unlock()
	# A private copy: threads calling into one shared settings object slow each other down a lot.
	var s: NoiseTerrainSettings = settings.thread_copy()
	var size: float = s.cell_size / float(1 << key.x)
	var n: int = cell_resolution
	var step: float = size / float(n)
	var ox: float = float(key.y) * size
	var oz: float = float(key.z) * size

	# Heights on a grid one square wider than the cell, so edge normals match the neighbours.
	var gw: int = n + 3
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(gw * gw)
	for j: int in gw:
		if _time_is_up():
			await _pause_build()
		var wz: float = oz + float(j - 1) * step
		for i: int in gw:
			heights[j * gw + i] = s.height(ox + float(i - 1) * step, wz)

	var vw: int = n + 1
	var main: int = vw * vw
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colours: PackedColorArray = PackedColorArray()
	vertices.resize(main + 4 * vw)
	normals.resize(main + 4 * vw)
	colours.resize(main + 4 * vw)
	var own_fields: NoiseTerrainFields = fields.thread_copy() if fields != null else null
	var low: float = INF
	var high: float = -INF
	var driest: float = INF
	var wettest: float = -INF
	for j: int in vw:
		if _time_is_up():
			await _pause_build()
		var wz: float = oz + float(j) * step
		for i: int in vw:
			var g: int = (j + 1) * gw + i + 1
			var h: float = heights[g]
			var normal: Vector3 = Vector3(heights[g - 1] - heights[g + 1], 2.0 * step, heights[g - gw] - heights[g + gw]).normalized()
			var vx: float = ox + float(i) * step
			var look: Color = s.ground_colour(vx, wz, h, normal.y, own_fields != null)
			var v: int = j * vw + i
			vertices[v] = Vector3(float(i) * step, h, float(j) * step)
			normals[v] = normal
			colours[v] = look
			low = minf(low, h)
			high = maxf(high, h)
			driest = minf(driest, look.r)
			wettest = maxf(wettest, look.r)

	# Skirts: a strip hanging down from each edge hides the cracks between cells of different detail.
	var skirt: float = size * 0.06 + 2.0
	for k: int in vw:
		var edge: Array = [k, n * vw + k, k * vw, k * vw + n]
		for e: int in 4:
			var src: int = edge[e]
			var dst: int = main + e * vw + k
			vertices[dst] = vertices[src] - Vector3(0.0, skirt, 0.0)
			normals[dst] = normals[src]
			colours[dst] = colours[src]

	# Edge stitching: where the cell next door is coarser, its edge is a straight line between
	# its own (wider spaced) points, so this cell's edge points in between sit above or below
	# it and leave a crack, which the skirt fills with a wall. For each edge point, store how
	# far it has to move to lie on that line when the neighbour is 1 to 4 (CUSTOM0) or 5 to 8
	# (CUSTOM2) levels coarser, and in UV.x which edge it is on (1 to 4) and how far along it, or
	# which corner it is (5 to 8). The terrain shader picks the right move from the cell's
	# edge_drop, set in _update_edge_drops(). (UV.y is the shade under trees, filled in further down.)
	var edge_shift: PackedFloat32Array = PackedFloat32Array()
	edge_shift.resize((main + 4 * vw) * 4)
	var far_shift: PackedByteArray = PackedByteArray() # Four 16-bit floats a point.
	far_shift.resize((main + 4 * vw) * 8)
	var edge_id: PackedVector2Array = PackedVector2Array()
	edge_id.resize(main + 4 * vw)
	var most_drop: int = mini(key.x, _MAX_EDGE_DROP) # Never coarser than a big cell.
	for e: int in 4:
		if _time_is_up():
			await _pause_build()
		var along: int = key.y if e < 2 else key.z
		for k: int in range(1, n):
			for v: int in [_edge_vertex(e, k, n), main + e * vw + k]: # The point and the skirt point under it.
				edge_id[v] = Vector2(float(e + 1) + _EDGE_SPAN * float(k) / float(n), 0.0)
		for d: int in range(1, most_drop + 1):
			var m: int = 1 << d
			var offset: int = (along - ((along >> d) << d)) * n # This cell's start on the coarse grid, in steps.
			var k0: int = -m * 2
			var h0: float = 0.0
			var h1: float = 0.0
			# While a big cell drawn in part is easing, this edge can lie between two lines of an even
			# coarser one's points. Then it follows the ground there, not the line.
			var beside: int = key.z if e < 2 else key.y
			var between: bool = posmod((beside + (e & 1)) * n, m) != 0
			for k: int in range(1, n):
				if between:
					var at: int = _edge_vertex(e, k, n)
					var shift: float = _coarse_height(s, key, d, k if e < 2 else (e & 1) * n, k if e >= 2 else (e & 1) * n, n, heights, gw, ox, oz, step, _turns_squares) - vertices[at].y
					for v: int in [at, main + e * vw + k]:
						if d <= 4:
							edge_shift[v * 4 + d - 1] = shift
						else:
							far_shift.encode_half(v * 8 + (d - 5) * 2, shift)
					continue
				var before: int = (((offset + k) >> d) << d) - offset
				if before == k:
					continue # On a point of the coarse edge already: nothing to move.
				if before != k0:
					h0 = _edge_height(s, e, before, n, heights, gw, ox, oz, step)
					h1 = _edge_height(s, e, before + m, n, heights, gw, ox, oz, step)
					k0 = before
				var src: int = _edge_vertex(e, k, n)
				var move: float = lerpf(h0, h1, float(k - k0) / float(m)) - vertices[src].y
				low = minf(low, vertices[src].y + move)
				high = maxf(high, vertices[src].y + move)
				for v: int in [src, main + e * vw + k]:
					if d <= 4:
						edge_shift[v * 4 + d - 1] = move
					else:
						far_shift.encode_half(v * 8 + (d - 5) * 2, move)
	# Corners do not always lie on a point of a much coarser cell either.
	for corner: int in 4:
		var row: int = corner & 1
		var column: int = corner >> 1
		var src: int = row * n * vw + column * n
		var points: Array[int] = [src, main + row * vw + column * n, main + (2 + column) * vw + row * n]
		for v: int in points:
			edge_id[v] = Vector2(float(5 + corner), 0.0)
		for d: int in range(1, most_drop + 1):
			var move: float = _coarse_height(s, key, d, column * n, row * n, n, heights, gw, ox, oz, step, _turns_squares) - vertices[src].y
			low = minf(low, vertices[src].y + move)
			high = maxf(high, vertices[src].y + move)
			for v: int in points:
				if d <= 4:
					edge_shift[v * 4 + d - 1] = move
				else:
					far_shift.encode_half(v * 8 + (d - 5) * 2, move)

	var tree_buffer: PackedFloat32Array = PackedFloat32Array()
	var tree_count: int = 0
	var kind_of: PackedByteArray = PackedByteArray() # Which kind each tree is, when there is more than one.
	# Moisture changes far less than 0.03 between two points of this cell's grid, so the values
	# seen above settle the quick skip below for the whole cell in most cells: nothing can grow
	# in a cell that is dry all over, and a cell that is wet all over has no square to skip.
	var too_dry: bool = _tree_quick_skip and wettest < 0.43
	var check_squares: bool = _tree_quick_skip and driest < 0.46
	# Long shadows of trees, as sunlight taken away (UV2.x, 0 to 1).
	var casts: bool = trees and cast_sun != Vector3.ZERO and key.x >= _tree_shade_lod
	var cast: PackedVector2Array = PackedVector2Array()
	var cast_way: Vector2 = Vector2.ZERO # Away from the sun.
	var cast_drop: float = 0.0 # How far sunlight comes down in a metre along the ground.
	if cast_sun != Vector3.ZERO or (trees and tree_shade_strength > 0.0): # (In every cell, so that all of them have the same kind of mesh.)
		cast.resize(main + 4 * vw)
	# The same shadow (x) and shade (y), but only of the trees that the next coarser level has too: what is
	# left once this cell's other trees have thinned out. See tree_shade_left() in the shader.
	var left: PackedVector2Array = PackedVector2Array()
	left.resize(cast.size())
	if casts:
		var flat: float = maxf(Vector2(cast_sun.x, cast_sun.z).length(), 0.001)
		cast_way = -Vector2(cast_sun.x, cast_sun.z) / flat
		cast_drop = maxf(cast_sun.y, 0.0) / flat
		# A dry cell can still have the shadows of trees next to it.
		if too_dry and _trees_beside(s, ox, oz, size, cast_way * _tree_tallest * 1.3 * _longest_cast(cast_drop)):
			too_dry = false
	if trees and key.x >= _tree_top_lod and not too_dry:
		# Trees live on one fixed world grid at the finest level. Each square of this cell's
		# tree grid stands for 4^n finest squares and picks one of them (by hash, one level at
		# a time), so a coarse cell holds exactly a subset of the trees its smaller cells hold:
		# same spot, size, turn and tint. Nothing moves when cells split or merge.
		# With tree_detail_boost a cell holds the trees of a finer level (more squares).
		var tree_level: int = _tree_level(key.x)
		var t: int = tree_grid << (tree_level - key.x)
		var fine_size: float = s.cell_size / float(1 << max_lod) / float(tree_grid)
		var square: float = s.cell_size / float(1 << tree_level) / float(tree_grid)
		tree_buffer.resize(t * t * _tree_stride)
		# Shade reaches over the cell's edge, so trees just outside count for it too and neighbours agree.
		var shaded: bool = key.x >= _tree_shade_lod and tree_shade_strength > 0.0
		var least: float = step * 1.25 # A smaller patch could fall between the points.
		var widest: float = 0.0
		for kind: TreeKind in _tree_kinds:
			widest = maxf(widest, kind.shade_reach * kind.height * 1.3)
		var margin: int = ceili(maxf(widest, least) / square) if shaded else 0
		# Long shadows come from further off, on the side towards the sun.
		var away: Vector2 = cast_way * _tree_tallest * 1.3 * _longest_cast(cast_drop) / square if casts else Vector2.ZERO
		for tj: int in range(-margin - ceili(maxf(away.y, 0.0)), t + margin + ceili(maxf(-away.y, 0.0))):
			if _time_is_up():
				await _pause_build()
			for ti: int in range(-margin - ceili(maxf(away.x, 0.0)), t + margin + ceili(maxf(-away.x, 0.0))):
				var gx: int = key.y * t + ti
				var gz: int = key.z * t + tj
				# Quick skip: moisture barely changes across one square, so a square well
				# below the forest threshold at its centre has no trees anywhere in it.
				# (Your own tree_moisture() may change sharply, for hedgerows say: no skip.)
				if check_squares and s.tree_moisture((float(gx) + 0.5) * square, (float(gz) + 0.5) * square) < 0.43:
					continue
				var fx: int = gx
				var fz: int = gz
				for level: int in range(tree_level, max_lod):
					var q: int = int(_hash(fx, fz, 1000 + level) * 4.0)
					fx = fx * 2 + (q & 1)
					fz = fz * 2 + (q >> 1)
				var wx: float = (float(fx) + _hash(fx, fz, 11)) * fine_size
				var wz: float = (float(fz) + _hash(fx, fz, 12)) * fine_size
				# Forest test on the true ground, not this cell's mesh, so every level agrees.
				var moist: float = s.tree_moisture(wx, wz)
				if moist <= 0.46:
					continue
				# The dice roll that thins the forest edge comes before the height lookups (the
				# slow part): wetness alone, then wetness and height, already limit the cover.
				var roll: float = _hash(fx, fz, 13)
				if roll > pow(smoothstep(0.46, 0.6, moist), 0.6):
					continue
				var which: int = _tree_kind_at(fx, fz)
				var scale: float = _tree_kinds[which].height * (0.7 + 0.6 * _hash(fx, fz, 15))
				var throws: bool = casts and _tree_kinds[which].shadows
				if ti < -margin or tj < -margin or ti >= t + margin or tj >= t + margin:
					# Only here for its long shadow: does that come as far as this cell?
					var tip: Vector2 = cast_way * scale * _longest_cast(cast_drop)
					var wide: float = maxf(_tree_kinds[which].crown.z * scale, least)
					if not throws or maxf(wx, wx + tip.x) + wide < ox or minf(wx, wx + tip.x) - wide > ox + size \
							or maxf(wz, wz + tip.y) + wide < oz or minf(wz, wz + tip.y) - wide > oz + size:
						continue
				var ht: float = s.height(wx, wz)
				var most: float = forest_cover(s, moist, ht, 1.0)
				if most <= 0.02 or roll > pow(most, 0.6):
					continue
				# Slope across about 15 m, like a mid-detail cell sees it: small bumps don't
				# stop trees, and it matches the forest tint on the ground better.
				var slope_x: float = s.height(wx + 15.0, wz) - ht
				var slope_z: float = s.height(wx, wz + 15.0) - ht
				var cover: float = forest_cover(s, moist, ht, 15.0 / sqrt(slope_x * slope_x + slope_z * slope_z + 225.0))
				if cover <= 0.02 or roll > pow(cover, 0.6):
					continue
				var stays: bool = int(_hash(gx >> 1, gz >> 1, 1000 + tree_level - 1) * 4.0) == ((gx & 1) | ((gz & 1) << 1))
				if throws:
					var rise: float = (slope_x * cast_way.x + slope_z * cast_way.y) / 15.0
					_cast_shadow(cast, Vector2(wx - ox, wz - oz), _tree_kinds[which].crown * scale, cast_way, maxf(cast_drop + rise, 1.0 / tree_cast_longest), least, n, step)
					if stays:
						_cast_shadow(left, Vector2(wx - ox, wz - oz), _tree_kinds[which].crown * scale, cast_way, maxf(cast_drop + rise, 1.0 / tree_cast_longest), least, n, step)
				if shaded:
					_shade_ground(edge_id, wx - ox, wz - oz, _tree_kinds[which].shade_reach * scale, least, n, step)
					if stays:
						_shade_ground(left, wx - ox, wz - oz, _tree_kinds[which].shade_reach * scale, least, n, step)
				if ti < 0 or tj < 0 or ti >= t or tj >= t:
					continue
				# Rank: the coarsest level that still holds this tree sets its range, so the
				# distance thinning drops trees in the same order the coarse cells do.
				var c: int = tree_level
				var ux: int = gx
				var uz: int = gz
				while c > _tree_top_level:
					var px: int = ux >> 1
					var pz: int = uz >> 1
					if int(_hash(px, pz, 1000 + c - 1) * 4.0) != ((ux & 1) | ((uz & 1) << 1)):
						break
					c -= 1
					ux = px
					uz = pz
				var rank_top: float = pow(0.25, float(max_lod - c))
				var rank_bottom: float = 0.0 if c == _tree_top_level else rank_top * 0.25
				var rank: float = lerpf(rank_bottom, rank_top, _hash(fx, fz, 14))
				# Sit on this cell's drawn ground.
				var u: float = (wx - ox) / step
				var w: float = (wz - oz) / step
				var i0: int = clampi(int(u), 0, n - 1)
				var j0: int = clampi(int(w), 0, n - 1)
				var g: int = (j0 + 1) * gw + i0 + 1
				var tx: float = u - float(i0)
				var tz: float = w - float(j0)
				var h: float = lerpf(lerpf(heights[g], heights[g + 1], tx), lerpf(heights[g + gw], heights[g + gw + 1], tx), tz)
				var angle: float = TAU * _hash(fx, fz, 16)
				var cs: float = cos(angle) * scale
				var sn: float = sin(angle) * scale
				var b: int = tree_count * _tree_stride
				tree_buffer[b] = cs
				tree_buffer[b + 1] = 0.0
				tree_buffer[b + 2] = sn
				tree_buffer[b + 3] = wx - ox
				tree_buffer[b + 4] = 0.0
				tree_buffer[b + 5] = scale
				tree_buffer[b + 6] = 0.0
				tree_buffer[b + 7] = h - 0.3
				tree_buffer[b + 8] = -sn
				tree_buffer[b + 9] = 0.0
				tree_buffer[b + 10] = cs
				tree_buffer[b + 11] = wz - oz
				if _tree_stride == 20: # White, see _ready().
					for i: int in range(12, 16):
						tree_buffer[b + i] = 1.0
				var custom: int = b + _tree_stride - 4 # Custom data comes last.
				tree_buffer[custom] = rank
				tree_buffer[custom + 1] = _hash(fx, fz, 17) # Tint.
				tree_buffer[custom + 2] = 0.0
				tree_buffer[custom + 3] = 0.0
				if swap_style == SwapStyle.EASE: # How far to move to sit on coarser ground.
					for d: int in range(1, mini(key.x, 2) + 1):
						tree_buffer[custom + 1 + d] = _coarse_ground(heights, gw, n, d, u, w) - h
					if key.x == 1:
						tree_buffer[custom + 3] = tree_buffer[custom + 2]
				if _tree_kinds.size() > 1:
					kind_of.append(which)
				tree_count += 1
		tree_buffer.resize(tree_count * _tree_stride)
		if shaded or casts:
			for v: int in main: # Three whole numbers in one float.
				cast[v].y = float((max_lod - tree_level) * 65536 + roundi(left[v].y * 255.0) * 256 + roundi(left[v].x * 255.0))
			for k: int in vw: # The skirts take the shade of the edge above them.
				for e: int in 4:
					edge_id[main + e * vw + k].y = edge_id[_edge_vertex(e, k, n)].y
					cast[main + e * vw + k] = cast[_edge_vertex(e, k, n)]

	if _time_is_up():
		await _pause_build()
	var edge_mesh: ArrayMesh = null
	if own_fields != null and key.x >= _field_lod:
		var edge_arrays: Array = own_fields.build_edges(s, Vector2(ox, oz), size,
				func(x: float, z: float) -> float: return _drawn_height(heights, gw, n, x / step, z / step))
		if not edge_arrays.is_empty():
			edge_mesh = ArrayMesh.new()
			edge_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, edge_arrays)
			edge_mesh.surface_set_material(0, _field_material)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = edge_id
	if not cast.is_empty():
		arrays[Mesh.ARRAY_TEX_UV2] = cast
	arrays[Mesh.ARRAY_CUSTOM0] = edge_shift
	arrays[Mesh.ARRAY_CUSTOM2] = far_shift
	var own_indices: PackedInt32Array = _turn_squares(heights) if _turns_squares else _indices
	arrays[Mesh.ARRAY_INDEX] = own_indices
	var format: int = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	format |= Mesh.ARRAY_CUSTOM_RGBA_HALF << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
	if swap_style == SwapStyle.EASE:
		arrays[Mesh.ARRAY_CUSTOM1] = _coarser_shapes(s, key, heights, vertices, colours, edge_shift)
		arrays[Mesh.ARRAY_CUSTOM0] = edge_shift
		format |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format)
	mesh.surface_set_material(0, terrain_material)
	mesh.custom_aabb = AABB(Vector3(0.0, low - skirt, 0.0), Vector3(size, high - low + skirt + maxf(tree_height, _tree_tallest) * 4.0, size))

	var result: Dictionary = {
		"key": key, "mesh": mesh, "x": ox, "z": oz, "size": size,
		"tree_buffer": tree_buffer, "tree_buffers": _sort_by_kind(tree_buffer, kind_of), "tree_count": tree_count, "vertex_count": vertices.size(), "edge_mesh": edge_mesh,
		"cast_sun": cast_sun, "indices": _index_bytes(own_indices) if _turns_squares else PackedByteArray(),
	}
	_mutex.lock()
	_results.append(result)
	_mutex.unlock()


## For swap_style EASE, worked out on a worker thread: how the ground of the cells 1 to 4 levels
## coarser looks at each point of this one. Puts how far each point moves to lie on it in `moves`
## (the same as is there already for the edges) and returns its normal and forest cover, packed.
func _coarser_shapes(s: NoiseTerrainSettings, key: Vector3i, heights: PackedFloat32Array, vertices: PackedVector3Array, colours: PackedColorArray, moves: PackedFloat32Array) -> PackedFloat32Array:
	var n: int = cell_resolution
	var vw: int = n + 1
	var gw: int = n + 3
	var size: float = s.cell_size / float(1 << key.x)
	var step: float = size / float(n)
	var ox: float = float(key.y) * size
	var oz: float = float(key.z) * size
	var looks: PackedFloat32Array = PackedFloat32Array()
	looks.resize(vertices.size() * 4)
	for d: int in range(1, mini(key.x, _MAX_SHAPE_DROP) + 1):
		var m: int = 1 << d
		if n % m != 0:
			break # The coarser cell's points do not line up with this one's: no easing from there.
		# The coarser cell's points inside this cell: normal and forest cover as it has them.
		var cn: int = floori(float(n) / float(m))
		var cw: int = cn + 1
		var look: PackedVector4Array = PackedVector4Array()
		look.resize(cw * cw)
		for cj: int in cw:
			for ci: int in cw:
				var i: int = ci * m
				var j: int = cj * m
				var x: float = ox + float(i) * step
				var z: float = oz + float(j) * step
				var g: int = (j + 1) * gw + i + 1
				var reach: float = float(m) * step
				var left: float = heights[g - m] if ci > 0 else s.height(x - reach, z)
				var right: float = heights[g + m] if ci < cn else s.height(x + reach, z)
				var back: float = heights[g - m * gw] if cj > 0 else s.height(x, z - reach)
				var front: float = heights[g + m * gw] if cj < cn else s.height(x, z + reach)
				var normal: Vector3 = Vector3(left - right, 2.0 * reach, back - front).normalized()
				look[cj * cw + ci] = Vector4(normal.x, normal.y, normal.z, forest_cover(s, colours[j * vw + i].r, heights[g], normal.y))
		# Each square of the coarser cell in turn. This is the slow part, so it calls no functions
		# and steps along each row by adding.
		var part: float = 1.0 / float(m)
		for cj: int in cn:
			var rows: int = m if cj < cn - 1 else m + 1 # The last square takes the far edge too.
			for ci: int in cn:
				var columns: int = m if ci < cn - 1 else m + 1
				var c: int = cj * cw + ci
				var g: int = (cj * m + 1) * gw + ci * m + 1
				var look_00: Vector4 = look[c]
				var look_10: Vector4 = look[c + 1]
				var look_01: Vector4 = look[c + cw]
				var look_11: Vector4 = look[c + cw + 1]
				var h_00: float = heights[g]
				var h_10: float = heights[g + m]
				var h_01: float = heights[g + m * gw]
				var h_11: float = heights[g + m * gw + m]
				var turned: bool = _turns_squares and _turned(h_00, h_10, h_01, h_11)
				for r: int in rows:
					var tz: float = float(r) * part
					var v: int = (cj * m + r) * vw + ci * m
					# The two triangles of a square, split the way make_pieces() does, or the other way.
					var here: Vector4 = look_00 + (look_01 - look_00) * tz
					var along: Vector4 = (look_11 - look_01 if turned else look_10 - look_00) * part
					var ground: float = h_00 + (h_01 - h_00) * tz
					var climb: float = (h_11 - h_01 if turned else h_10 - h_00) * part
					var diagonal: int = r if turned else m - r
					for q: int in columns:
						if q == diagonal: # Over the diagonal, into the second triangle.
							along = (look_10 - look_00 if turned else look_11 - look_01) * part
							climb = (h_10 - h_00 if turned else h_11 - h_01) * part
						# Normal (x, z) and forest cover, 8 bits each in one float (which holds 24
						# exactly). Unpacked by shape_look() in terrain.gdshader.
						var f: float = 127.0 / sqrt(here.x * here.x + here.y * here.y + here.z * here.z)
						looks[v * 4 + d - 1] = float(int(here.x * f + 127.5) * 65536 + int(here.z * f + 127.5) * 256 + int(here.w * 255.0 + 0.5))
						moves[v * 4 + d - 1] = ground - vertices[v].y
						here += along
						ground += climb
						v += 1
	for e: int in 4: # The skirts look like the edge above them.
		for k: int in vw:
			var src: int = _edge_vertex(e, k, n)
			for d: int in 4:
				looks[(vw * vw + e * vw + k) * 4 + d] = looks[src * 4 + d]
	return looks


## Ground height of a cell as it is drawn, at (u, w) counted in its squares. Reaches one square past its edges,
## where the cells next door of the same size have the same heights.
static func _drawn_height(heights: PackedFloat32Array, gw: int, n: int, u: float, w: float) -> float:
	var i: int = clampi(floori(u), -1, n)
	var j: int = clampi(floori(w), -1, n)
	var g: int = (j + 1) * gw + i + 1
	var tx: float = u - float(i)
	var tz: float = w - float(j)
	return lerpf(lerpf(heights[g], heights[g + 1], tx), lerpf(heights[g + gw], heights[g + gw + 1], tx), tz)


## Ground height of the cell d levels coarser at (u, w), counted in this cell's squares.
static func _coarse_ground(heights: PackedFloat32Array, gw: int, n: int, d: int, u: float, w: float) -> float:
	var m: int = 1 << d
	if n % m != 0:
		m = 1
	var i: int = clampi(floori(u / float(m)) * m, 0, n - m)
	var j: int = clampi(floori(w / float(m)) * m, 0, n - m)
	var g: int = (j + 1) * gw + i + 1
	var tx: float = (u - float(i)) / float(m)
	var tz: float = (w - float(j)) / float(m)
	return lerpf(lerpf(heights[g], heights[g + m], tx), lerpf(heights[g + m * gw], heights[g + m * gw + m], tx), tz)


## Vertex index of point k along edge e (0: z = 0, 1: z = size, 2: x = 0, 3: x = size).
static func _edge_vertex(e: int, k: int, n: int) -> int:
	var vw: int = n + 1
	match e:
		0:
			return k
		1:
			return n * vw + k
		2:
			return k * vw
	return k * vw + n


## Ground height at point k along edge e, which may lie past the cell's corners.
static func _edge_height(s: NoiseTerrainSettings, e: int, k: int, n: int, heights: PackedFloat32Array, gw: int, ox: float, oz: float, step: float) -> float:
	return _step_height(s, k if e < 2 else (0 if e == 2 else n), k if e >= 2 else (0 if e == 0 else n), n, heights, gw, ox, oz, step)


## Ground height i squares along x and j along z from the cell's start, which may lie outside it.
static func _step_height(s: NoiseTerrainSettings, i: int, j: int, n: int, heights: PackedFloat32Array, gw: int, ox: float, oz: float, step: float) -> float:
	if i >= -1 and i <= n + 1 and j >= -1 and j <= n + 1:
		return heights[(j + 1) * gw + i + 1]
	return s.height(ox + float(i) * step, oz + float(j) * step)


## Height at this cell's point (i, j) of the ground as the cell d levels coarser draws it.
static func _coarse_height(s: NoiseTerrainSettings, key: Vector3i, d: int, i: int, j: int, n: int, heights: PackedFloat32Array, gw: int, ox: float, oz: float, step: float, may_turn: bool) -> float:
	var m: int = 1 << d
	var start_x: int = (key.y - ((key.y >> d) << d)) * n # This cell's start on the coarse grid, in steps.
	var start_z: int = (key.z - ((key.z >> d) << d)) * n
	var i0: int = (((start_x + i) >> d) << d) - start_x
	var j0: int = (((start_z + j) >> d) << d) - start_z
	var tx: float = float(i - i0) / float(m)
	var tz: float = float(j - j0) / float(m)
	# The three points of the triangle it is in, split the way make_pieces() does.
	var second: bool = tx + tz > 1.0
	var corners: Array[Vector3] = [ # Which point (in x and y), and how much it counts.
		Vector3(1.0, 1.0, tx + tz - 1.0) if second else Vector3(0.0, 0.0, 1.0 - tx - tz),
		Vector3(1.0, 0.0, 1.0 - tz if second else tx),
		Vector3(0.0, 1.0, 1.0 - tx if second else tz)]
	if may_turn and _turned(_step_height(s, i0, j0, n, heights, gw, ox, oz, step), _step_height(s, i0 + m, j0, n, heights, gw, ox, oz, step),
			_step_height(s, i0, j0 + m, n, heights, gw, ox, oz, step), _step_height(s, i0 + m, j0 + m, n, heights, gw, ox, oz, step)):
		corners = [
			Vector3(0.0, 0.0, 1.0 - maxf(tx, tz)),
			Vector3(0.0, 1.0, tz - tx) if tz > tx else Vector3(1.0, 0.0, tx - tz),
			Vector3(1.0, 1.0, minf(tx, tz))]
	var out: float = 0.0
	for c: Vector3 in corners:
		if c.z > 0.0:
			out += c.z * _step_height(s, i0 + int(c.x) * m, j0 + int(c.y) * m, n, heights, gw, ox, oz, step)
	return out


static func _hash(x: int, y: int, salt: int) -> float:
	var h: int = (x * 374761393 + y * 668265263 + salt * 1442695041) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777216.0


# ---------------------------------------------------------------- one-off setup

## Triangles for a cell: the same for all of them, so made once.
static func _make_indices(n: int) -> PackedInt32Array:
	return make_pieces(n, 0)[0]


## The same triangles in separate pieces, so that a cell can be drawn without some of them: it is cut in two both ways
## this many times (n has to divide by that). One piece after the other along x, then the next row along z.
static func make_pieces(n: int, cuts: int) -> Array[PackedInt32Array]:
	var vw: int = n + 1
	var main: int = vw * vw
	var side: int = 1 << cuts
	var width: int = n >> cuts # Of a piece, in squares.
	var pieces: Array[PackedInt32Array] = []
	for row: int in side:
		for column: int in side:
			var out: PackedInt32Array = PackedInt32Array()
			for j: int in range(row * width, (row + 1) * width):
				for i: int in range(column * width, (column + 1) * width):
					var a: int = j * vw + i
					out.append_array([a, a + 1, a + vw, a + 1, a + vw + 1, a + vw])
			# Skirt strips, drawn both ways round so they show from either side.
			for e: int in 4:
				var place: int = row if e < 2 else column
				if place != (0 if e == 0 or e == 2 else side - 1):
					continue
				var first: int = (column if e < 2 else row) * width
				for k: int in range(first, first + width):
					var a: int = _edge_vertex(e, k, n)
					var b: int = _edge_vertex(e, k + 1, n)
					var c: int = main + e * vw + k
					var d: int = c + 1
					out.append_array([a, b, c, b, d, c, a, c, b, b, c, d])
			pieces.append(out)
	return pieces


## Whether a square of ground, given by the heights of its corners, is better split from its first corner to its last
## than the usual way. Following the flatter diagonal keeps the edge of a cliff that runs aslant from looking like a saw.
static func _turned(h_00: float, h_10: float, h_01: float, h_11: float) -> bool:
	return absf(h_00 - h_11) < absf(h_10 - h_01)


## The triangles of a cell with these heights (as in _build()), each square split the better way.
func _turn_squares(heights: PackedFloat32Array) -> PackedInt32Array:
	var out: PackedInt32Array = _indices.duplicate()
	var n: int = cell_resolution
	var vw: int = n + 1
	var gw: int = n + 3
	for j: int in n:
		for i: int in n:
			var g: int = (j + 1) * gw + i + 1
			if not _turned(heights[g], heights[g + 1], heights[g + gw], heights[g + gw + 1]):
				continue
			var a: int = j * vw + i
			var at: int = _square_at[j * n + i]
			# From a, a + 1, a + vw and a + 1, a + vw + 1, a + vw.
			out[at + 2] = a + vw + 1
			out[at + 3] = a
	return out


## Triangles as the mesh stores them: a cell has few enough points for Godot to keep 16-bit numbers.
static func _index_bytes(indices: PackedInt32Array) -> PackedByteArray:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(indices.size() * 2)
	for i: int in indices.size():
		bytes.encode_u16(i * 2, indices[i])
	return bytes


## The triangles of a cell, in as many pieces as its squares allow.
func _make_pieces() -> void:
	while _cuts < _MOST_CUTS and cell_resolution % (2 << _cuts) == 0:
		_cuts += 1
	var width: int = cell_resolution >> _cuts # Of a piece, in squares.
	_square_at.resize(cell_resolution * cell_resolution)
	for piece: PackedInt32Array in make_pieces(cell_resolution, _cuts):
		var row: int = (_pieces.size() >> _cuts) * width
		var column: int = (_pieces.size() & ((1 << _cuts) - 1)) * width
		for j: int in width:
			for i: int in width:
				_square_at[(row + j) * cell_resolution + column + i] = _indices.size() + (j * width + i) * 6
		_indices.append_array(piece)
		var bytes: PackedByteArray = _index_bytes(piece)
		_pieces.append(bytes)
		_all_indices.append_array(bytes)
	_all_pieces.resize(_pieces.size())
	_all_pieces.fill(1)


func _make_materials() -> void:
	var grey: NoiseTexture2D = NoiseTexture2D.new()
	grey.width = 256
	grey.height = 256
	grey.seamless = true
	grey.generate_mipmaps = true
	var grey_noise: FastNoiseLite = FastNoiseLite.new()
	grey_noise.frequency = 0.03
	grey_noise.fractal_octaves = 4
	grey.noise = grey_noise
	var bumps: NoiseTexture2D = grey.duplicate()
	bumps.as_normal_map = true
	bumps.bump_strength = 6.0
	if terrain_material == null:
		terrain_material = ShaderMaterial.new()
		terrain_material.shader = _ground_shader(false)
		_own_ground = true
		_swap.masks = swap_style == SwapStyle.FADE
	terrain_material.set_shader_parameter("detail_noise", grey)
	terrain_material.set_shader_parameter("detail_normal", bumps)
	terrain_material.set_shader_parameter("sea_level", settings.sea_level)
	terrain_material.set_shader_parameter("snow_line", settings.snow_line)
	if water and water_material == null:
		water_material = ShaderMaterial.new()
		water_material.shader = load(_SHADERS + "water.gdshader")
		water_material.set_shader_parameter("wave_normal", bumps)
	_setup_fields(grey)
	_push_origin()


## The ground's shader, with the parts that are only compiled in when wanted.
func _ground_shader(detailed: bool) -> Shader:
	var plain: Shader = load(_SHADERS + "terrain.gdshader")
	var extra: String = ""
	if swap_style == SwapStyle.FADE:
		# Dissolving needs `discard`, which slows all ground drawing, so only this style has it.
		extra += "\n#define SWAP_FADE"
	if detailed:
		extra += "\n#define SURFACE_DETAIL\n#include \"res://addons/noise_terrain/surface/surface_lookup.gdshaderinc\""
	if extra == "":
		return plain
	var made: Shader = Shader.new()
	made.code = plain.code.replace('#include "', '#include "' + _SHADERS).replace("shader_type spatial;", "shader_type spatial;" + extra)
	return made


## Changes the detailed ground while the terrain is running. Null turns it off. Wait for it if you need to know when
## the surfaces are made; the tiles then come in over the next moments.
func set_surface(new_surface: NoiseTerrainSurface) -> void:
	surface = new_surface
	_surface_change += 1
	if start_stage == 3:
		await _start_surface()


## The detailed ground's tiles, for the debug pictures and numbers, or null without a surface.
func get_surface_stream() -> SurfaceStream:
	return _surface_stream


func _start_surface() -> void:
	if _surface_stream != null:
		_surface_stream.stop()
		_surface_stream = null
	if surface == null or (_light and not light_surface) or DisplayServer.get_name() == "headless": # Tiles are drawn on the graphics card.
		if _own_ground:
			terrain_material.shader = _ground_shader(false)
		return
	var used: NoiseTerrainSurface = surface.get_light() if _light else surface
	print("[NoiseTerrain] surfaces: starting, %d layers, reaching %.0f m, room for %d tiles" % [used.layers.size(), used.reach, used.atlas_slots * used.atlas_slots])
	var stream: SurfaceStream = SurfaceStream.new()
	stream.bolThreads = use_threads
	var change: int = _surface_change
	await stream.start(used, settings)
	if change != _surface_change or _closing:
		stream.stop() # Changed again meanwhile. Once the terrain runs, set_surface() has started the new one itself.
		if start_stage < 3 and not _closing:
			await _start_surface()
		return
	stream.add_material(terrain_material)
	if _own_ground:
		terrain_material.shader = _ground_shader(true)
	_surface_stream = stream
	_surface_tiles = used.tiles_per_frame


## Bakes the ground tiles the camera needs. Cells come first: tiles get less while the pacer is easing off.
func _update_surface() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if _surface_stream == null or camera == null:
		return
	var most: int = maxi(1, roundi(lerpf(1.0, float(_surface_tiles), _pacer.effort)))
	_surface_stream.update(camera, _origin_x, _origin_z, most if use_threads else 1, 1 if is_loading() else SurfaceStream.MOST_TASKS)


## Colours the fields and gets the hedges and walls ready. Cells hold those out to where they have faded out.
func _setup_fields(noise: Texture2D) -> void:
	if fields == null:
		return
	fields.apply_to(terrain_material)
	_field_material = ShaderMaterial.new()
	_field_material.shader = load(_SHADERS + "field_edge.gdshader")
	_field_material.set_shader_parameter("detail_noise", noise)
	_field_material.set_shader_parameter("hedge_color", fields.hedge_color)
	_field_material.set_shader_parameter("wall_color", fields.wall_color)
	# A cell shows until its parent takes over, never nearer than the parent's size x lod_distance.
	# (0.9 leaves room for the cell picker only re-checking every so often.)
	_field_lod = max_lod
	while _field_lod > 0 and _fields_reach() < fields.model_distance:
		_field_lod -= 1
	var end: float = minf(fields.model_distance, _fields_reach())
	_field_material.set_shader_parameter("edge_fade", Vector2(end * 0.7, end))
	print("[NoiseTerrain] fields: hedges on %.0f%% of borders, walls on %.0f%%, drawn to %.0f m" % [
		fields.hedge_chance * 100.0, fields.wall_chance * 100.0, end])


func _fields_reach() -> float:
	return settings.cell_size / float(1 << _field_lod) * 2.0 * lod_distance * 0.9


## The material of the hedges and walls, or null without fields. NoiseTerrainSky gives it the clouds.
func get_field_material() -> ShaderMaterial:
	return _field_material


## True when a land recipe's script has its own tree_moisture() (a script's method list holds
## the base class's version too, so an overridden method is in it twice).
static func _has_own_tree_moisture(recipe: Resource) -> bool:
	var found: int = 0
	for method: Dictionary in recipe.get_script().get_script_method_list():
		if method.name == "tree_moisture":
			found += 1
	return found > 1


## Darkens the ground's points (UV.y, 0 to 1) round a tree at x, z in the cell, softly towards the edge.
## Where trees stand close together it adds up, but never past fully dark.
static func _shade_ground(shades: PackedVector2Array, x: float, z: float, reach: float, least: float, n: int, step: float) -> void:
	if reach <= 0.0:
		return
	var r: float = maxf(reach, least)
	var most: float = reach * reach / (r * r) # A patch made wider is made fainter.
	for j: int in range(maxi(ceili((z - r) / step), 0), mini(floori((z + r) / step), n) + 1):
		for i: int in range(maxi(ceili((x - r) / step), 0), mini(floori((x + r) / step), n) + 1):
			var dx: float = float(i) * step - x
			var dz: float = float(j) * step - z
			var inside: float = 1.0 - (dx * dx + dz * dz) / (r * r)
			if inside > 0.0:
				var at: int = j * (n + 1) + i
				shades[at].y = 1.0 - (1.0 - shades[at].y) * (1.0 - most * inside * inside)


## The longest shadow in heights of its tree, on ground that falls away from the sun a little. drop: see _build().
func _longest_cast(drop: float) -> float:
	return minf(1.0 / maxf(drop - 0.25, 0.01), tree_cast_longest)


## Whether trees may stand near a cell that has none itself, on the side its long shadows come from. reach = the
## longest shadow. Looks at a few places only: wetness changes slowly.
func _trees_beside(s: NoiseTerrainSettings, ox: float, oz: float, size: float, reach: Vector2) -> bool:
	var from: Vector2 = Vector2(ox - maxf(reach.x, 0.0), oz - maxf(reach.y, 0.0))
	var room: Vector2 = Vector2(size, size) + reach.abs()
	var across: int = clampi(ceili(room.x / 24.0), 2, 12)
	var down: int = clampi(ceili(room.y / 24.0), 2, 12)
	for j: int in down + 1:
		for i: int in across + 1:
			if s.tree_moisture(from.x + room.x * float(i) / float(across), from.y + room.y * float(j) / float(down)) >= 0.43:
				return true
	return false


## Lays the shadow of a tree's crown at `foot` in the cell on the ground's points (0 to 1): an oval, stretched
## away from the sun. crown = its middle, half its height and its radius in metres; drop = how far sunlight comes
## down towards the ground in a metre along it.
static func _cast_shadow(shades: PackedVector2Array, foot: Vector2, crown: Vector3, way: Vector2, drop: float, least: float, n: int, step: float) -> void:
	if crown.z <= 0.0:
		return
	var middle: Vector2 = foot + way * crown.x / drop
	var long: float = sqrt(crown.z * crown.z + crown.y * crown.y / (drop * drop))
	var wide: float = maxf(crown.z, least)
	var most: float = crown.z / wide # A shadow made wider is made fainter.
	long = maxf(long, least)
	var reach_x: float = sqrt(way.x * way.x * long * long + way.y * way.y * wide * wide)
	var reach_z: float = sqrt(way.y * way.y * long * long + way.x * way.x * wide * wide)
	for j: int in range(maxi(ceili((middle.y - reach_z) / step), 0), mini(floori((middle.y + reach_z) / step), n) + 1):
		for i: int in range(maxi(ceili((middle.x - reach_x) / step), 0), mini(floori((middle.x + reach_x) / step), n) + 1):
			var off: Vector2 = Vector2(float(i), float(j)) * step - middle
			var along: float = off.dot(way) / long
			var across: float = off.cross(way) / wide
			var inside: float = 1.0 - along * along - across * across
			if inside > 0.0:
				var at: int = j * (n + 1) + i
				shades[at].x = 1.0 - (1.0 - shades[at].x) * (1.0 - most * minf(inside * 1.8, 1.0))


## Where a tree's crown is, in the mesh's own units: its middle, half its height and its radius.
static func _crown_of(mesh: Mesh) -> Vector3:
	if mesh == null:
		return Vector3.ZERO
	var out: PackedFloat32Array = PackedFloat32Array() # How far out each point is,
	var up: PackedFloat32Array = PackedFloat32Array() # and how high.
	var widest: float = 0.0
	for s: int in mesh.get_surface_count():
		for v: Vector3 in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array:
			out.append(Vector2(v.x, v.z).length())
			up.append(v.y)
			widest = maxf(widest, out[-1])
	var low: float = INF
	var high: float = -INF
	for v: int in up.size():
		high = maxf(high, up[v])
		if out[v] > widest * 0.5: # (A trunk is narrower.)
			low = minf(low, up[v])
	if low > high:
		return Vector3.ZERO
	low = maxf(low, 0.0)
	return Vector3((low + high) * 0.5, (high - low) * 0.5, widest * 0.85)


## Tells the shade under trees where real tree shadows fade out, in metres in front of the camera, so
## that one takes over from the other. 0, 0 = there are none: shade from right up close.
## NoiseTerrainSky calls this for its sun; call it yourself if you don't use that node.
## tree_shade_near, at 0 or more, is used instead of what is given here.
func set_tree_shadow_range(from: float, to: float) -> void:
	if _tree_fade.is_empty() or terrain_material == null:
		return
	# Only models cast shadows, so there are none past the last model.
	var end: float = minf(to, _tree_fade.model_end) if tree_shadows else 0.0
	if tree_shade_near >= 0.0:
		end = tree_shade_near
		from = end * 0.8
	var range_now: Vector2 = Vector2(minf(from, end * 0.8), end) if end > 0.0 else Vector2.ZERO
	if terrain_material.get_shader_parameter("tree_shade_from") != range_now:
		terrain_material.set_shader_parameter("tree_shade_from", range_now)


## Works out the distances the tree shaders fade over, from the cell sizes, so each change
## happens before the cell holding those trees can swap. A cell of size S only ever shows
## things at least S x lod_distance away, which gives safe limits.
func _setup_tree_fades() -> void:
	_tree_quick_skip = not _has_own_tree_moisture(settings)
	var smallest: float = settings.cell_size / float(1 << max_lod)
	_tree_top_lod = 0
	while _tree_top_lod < max_lod and settings.cell_size / float(1 << _tree_top_lod) > tree_max_cell_size:
		_tree_top_lod += 1
	_tree_top_level = _tree_level(_tree_top_lod)
	var tree_top: float = settings.cell_size / float(1 << _tree_top_lod)
	var model_limit: float = 2.0 * minf(tree_model_cell_size, tree_top) * lod_distance
	var far_limit: float = 2.0 * tree_top * lod_distance
	_tree_fade = {
		# 0.8 leaves room for the cell picker only re-checking every so often, and for build time.
		"density": smallest * lod_distance * 0.85 * float(1 << tree_detail_boost),
		"model_start": model_limit * 0.55,
		"model_end": model_limit * 0.75,
		"far_start": far_limit * 0.72,
		"far_end": far_limit * 0.9,
	}
	if tree_model_cell_size >= tree_top: # Models all the way out: no cards needed.
		_tree_fade.model_start = far_limit * 10.0
		_tree_fade.model_end = far_limit * 11.0
	elif tree_model_cell_size < smallest: # No cell is small enough for models: cards everywhere.
		_tree_fade.model_start = -2.0
		_tree_fade.model_end = -1.0
	if tree_draw == TreeDraw.MODELS_ONLY:
		_tree_fade.model_start = far_limit * 10.0
		_tree_fade.model_end = far_limit * 11.0
	elif tree_draw == TreeDraw.CARDS_ONLY:
		_tree_fade.model_start = -2.0
		_tree_fade.model_end = -1.0
	var floor_colour: Color = forest_floor_color
	if floor_colour.a <= 0.0:
		floor_colour = _tree_ground.get("floor", Color(0.18, 0.23, 0.11))
	for m: ShaderMaterial in _fade_materials():
		m.set_shader_parameter("forest_floor_color", floor_colour)
		m.set_shader_parameter("density_distance", _tree_fade.density)
		m.set_shader_parameter("model_fade_start", _tree_fade.model_start)
		m.set_shader_parameter("model_fade_end", _tree_fade.model_end)
		m.set_shader_parameter("far_fade_start", _tree_fade.far_start)
		m.set_shader_parameter("far_fade_end", _tree_fade.far_end)
		m.set_shader_parameter("grow_rate", tree_grow_rate)
		m.set_shader_parameter("tree_variety", tree_variety)
		m.set_shader_parameter("tree_patches", tree_patches)
		m.set_shader_parameter("tree_patch_size", tree_patch_size)
		m.set_shader_parameter("tree_patch_origin", get_origin())
		m.set_shader_parameter("swap_seconds", swap_seconds)
	_push_fake_shadows()
	# A cell that can still split is never nearer than its size x lod_distance.
	_tree_shade_lod = max_lod
	while _tree_shade_lod > _tree_top_lod and settings.cell_size / float(1 << (_tree_shade_lod - 1)) * lod_distance < tree_shade_distance:
		_tree_shade_lod -= 1
	_tree_tallest = 0.0
	for kind: TreeKind in _tree_kinds:
		var room: AABB = kind.model.get_aabb() if kind.model != null else AABB()
		kind.shade_reach = (room.size.x + room.size.z) * 0.25 * tree_shade_size
		kind.crown = _crown_of(kind.model)
		_tree_tallest = maxf(_tree_tallest, kind.height)
	terrain_material.set_shader_parameter("tree_shade_strength", tree_shade_strength if trees else 0.0)
	terrain_material.set_shader_parameter("tree_shade_distance", tree_shade_distance)
	set_tree_shadow_range(0.0, 0.0) # Until a NoiseTerrainSky, or you, says otherwise.
	# Far forest painted on the ground matches the trees too, unless the material has its own colour.
	if _tree_ground.has("canopy") and terrain_material.get_shader_parameter("forest_color") == null:
		terrain_material.set_shader_parameter("forest_color", _tree_ground.canopy)
	print("[NoiseTerrain] tree fades: all trees within %.0f m, models to cards %.0f-%.0f m, gone by %.0f m (detail boost %d)" % [
		_tree_fade.density, _tree_fade.model_start, _tree_fade.model_end, _tree_fade.far_end, tree_detail_boost])


func _make_water() -> void:
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(160000.0, 160000.0)
	_water_node = MeshInstance3D.new()
	_water_node.mesh = plane
	_water_node.material_override = water_material
	_water_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_water_node.position.y = settings.sea_level + settings.tide
	add_child(_water_node)


## A small conifer, 1 unit tall: a trunk and two cones, coloured per vertex.
func _fade_materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = _tree_materials.duplicate()
	out.append(terrain_material)
	if _field_material != null:
		out.append(_field_material)
	return out


## Fills _tree_kinds from the terrain's own tree and tree_mix, and gives back the model each is made from.
func _list_tree_kinds() -> Array[Mesh]:
	var sources: Array[Mesh] = [tree_mesh if tree_mesh != null else ImpostorTestTrees.preset(int(tree_preset))]
	var own: TreeKind = TreeKind.new()
	own.height = tree_height
	_tree_kinds = [own]
	_tree_materials = []
	var total: float = 0.0
	for more: NoiseTerrainTree in tree_mix:
		if more == null or more.share <= 0.0:
			continue
		var kind: TreeKind = TreeKind.new()
		kind.height = more.height
		kind.shadows = more.shadows
		total += more.share
		kind.until = total
		sources.append(more.mesh if more.mesh != null else ImpostorTestTrees.preset(int(more.preset)))
		_tree_kinds.append(kind)
	if total > 1.0: # Shares of more than all the trees: keep their proportions.
		for i: int in range(1, _tree_kinds.size()):
			_tree_kinds[i].until /= total
	for i: int in sources.size():
		if tree_sun_shade:
			_tree_kinds[i].sun_shade = _find_sun_shade(sources[i])
		_tree_kinds[i].model = _prepare_tree_model(sources[i], _tree_kinds[i].sun_shade)
		_tree_kinds[i].card = _make_tree_card()
		_tree_kinds[i].card_material = ShaderMaterial.new()
		_tree_kinds[i].card_material.shader = load(_SHADERS + "tree_billboard.gdshader")
		_tree_materials.append(_tree_kinds[i].card_material)
	print("[NoiseTerrain] tree models: %d kind(s), %s" % [sources.size(), ("built-in " + TreePreset.keys()[tree_preset].to_lower().replace("_", " ")) if tree_mesh == null else "your tree_mesh"])
	return sources


## How a tree shades itself: from the cache, or worked out now.
func _find_sun_shade(source: Mesh) -> Array[PackedFloat32Array]:
	var started: int = Time.get_ticks_msec()
	var cache_key: String = _bake_cache.key("sun shade", source, {}) if cache_tree_bakes else ""
	var shade: Array[PackedFloat32Array] = _bake_cache.load_sun_shade(cache_key)
	var from: String = "loaded from the cache"
	if shade.is_empty():
		from = "worked out"
		shade = TreeSunShade.bake(source)
		_bake_cache.save_sun_shade(cache_key, shade)
	print("[NoiseTerrain] tree sun shade: %s in %.2f s" % [from, float(Time.get_ticks_msec() - started) / 1000.0])
	return shade


## Which kind the tree on this spot of the finest grid is: the same at every level of detail.
func _tree_kind_at(fx: int, fz: int) -> int:
	if _tree_kinds.size() == 1:
		return 0
	var roll: float = _hash(fx, fz, 18)
	for i: int in range(1, _tree_kinds.size()):
		if roll < _tree_kinds[i].until:
			return i
	return 0


## Splits a cell's trees into one buffer for each kind.
func _sort_by_kind(all: PackedFloat32Array, kind_of: PackedByteArray) -> Array[PackedFloat32Array]:
	if _tree_kinds.size() == 1:
		return [all]
	var out: Array[PackedFloat32Array] = []
	for i: int in _tree_kinds.size():
		var mine: PackedFloat32Array = PackedFloat32Array()
		for t: int in kind_of.size():
			if kind_of[t] == i:
				mine.append_array(all.slice(t * _tree_stride, (t + 1) * _tree_stride))
		out.append(mine)
	return out


## How many kinds of tree there are: the terrain's own (0), then those in tree_mix. Known once it has started.
func get_tree_kinds() -> int:
	return _tree_kinds.size()


## Trees that you place yourself, such as an avenue along a road, drawn like the terrain's own: models
## up close, cards further out, thinning with distance. places are in the space of the node you add the
## result to, each with the tree's height in metres as its scale; they may lean. A tree's rank (0 to 1) says
## how far out it shows: under 0.25 to twice as far as those above it, under 0.06 to four times.
## Add it once the terrain has started. Null when there are no places.
func plant_trees(kind: int, places: Array[Transform3D], ranks: PackedFloat32Array, shadows: bool = true) -> Node3D:
	if places.is_empty() or kind < 0 or kind >= _tree_kinds.size():
		return null
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(places.size() * _tree_stride)
	var box: AABB = AABB(places[0].origin, Vector3.ZERO)
	for i: int in places.size():
		var b: int = i * _tree_stride
		var place: Transform3D = places[i]
		for row: int in 3:
			buffer[b + row * 4] = place.basis.x[row]
			buffer[b + row * 4 + 1] = place.basis.y[row]
			buffer[b + row * 4 + 2] = place.basis.z[row]
			buffer[b + row * 4 + 3] = place.origin[row]
		if _tree_stride == 20: # White, see _ready().
			for k: int in range(12, 16):
				buffer[b + k] = 1.0
		buffer[b + _tree_stride - 4] = ranks[i]
		buffer[b + _tree_stride - 3] = fposmod(place.origin.x * 0.713 + place.origin.z * 0.391, 1.0) # Tint.
		box = box.expand(place.origin + place.basis.y * 1.5).expand(place.origin)
	var spread: float = _tree_tallest
	var out: Node3D = Node3D.new()
	out.add_child(_tree_instance(buffer, box.grow(spread), _tree_kinds[kind].card, _tree_kinds[kind].card_material, false))
	if tree_draw != TreeDraw.CARDS_ONLY:
		out.add_child(_tree_instance(buffer, box.grow(spread), _tree_kinds[kind].model, null, shadows and tree_shadows and _tree_kinds[kind].shadows))
	return out


## A copy of the tree mesh where every surface draws with the fading tree shader, filled in
## from that surface's own material. sun_shade: see TreeSunShade; it may be empty.
func _prepare_tree_model(source: Mesh, sun_shade: Array[PackedFloat32Array]) -> ArrayMesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	for i: int in source.get_surface_count():
		if sun_shade.is_empty():
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, source.surface_get_arrays(i))
		else:
			TreeSunShade.add_surface(mesh, source.surface_get_arrays(i), sun_shade[i])
		var original: Material = source.surface_get_material(i)
		if original == null and source is PrimitiveMesh:
			original = (source as PrimitiveMesh).material
		var material: ShaderMaterial = _tree_surface_material(original, i)
		mesh.surface_set_material(i, material)
		if not _tree_materials.has(material):
			_tree_materials.append(material)
	return mesh


func _tree_surface_material(original: Material, index: int) -> ShaderMaterial:
	# Your own shader can be used as it is if it includes tree_fade.gdshaderinc.
	if original is ShaderMaterial and original.shader != null and original.shader.code.contains("tree_fade.gdshaderinc"):
		return original
	var m: ShaderMaterial = ShaderMaterial.new()
	m.shader = load(_SHADERS + "tree.gdshader")
	if original is BaseMaterial3D:
		var b: BaseMaterial3D = original as BaseMaterial3D
		m.set_shader_parameter("albedo_color", b.albedo_color)
		if b.albedo_texture != null:
			m.set_shader_parameter("albedo_texture", b.albedo_texture)
		m.set_shader_parameter("use_vertex_color", b.vertex_color_use_as_albedo)
		m.set_shader_parameter("roughness_value", b.roughness)
		m.set_shader_parameter("uv_scale", Vector2(b.uv1_scale.x, b.uv1_scale.y))
		m.set_shader_parameter("uv_offset", Vector2(b.uv1_offset.x, b.uv1_offset.y))
		if b.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			m.set_shader_parameter("alpha_scissor", b.alpha_scissor_threshold)
		elif b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			m.set_shader_parameter("alpha_scissor", 0.5) # Blended trees cannot dissolve; cut at half.
	elif original != null:
		push_warning("NoiseTerrain: tree_mesh surface %d uses a %s without tree_fade.gdshaderinc; drawn with the tree shader using vertex colours instead." % [index, original.get_class()])
	return m


## Renders a side view of the tree (with its own materials, flat white light, so the image
## holds plain colours) into the card texture, so distant cards look like the model.
func _bake_tree_card(source: Mesh, kind: TreeKind) -> void:
	var aabb: AABB = source.get_aabb()
	var top: float = maxf(aabb.end.y, 0.05)
	var half: float = maxf(maxf(absf(aabb.position.x), absf(aabb.end.x)), maxf(absf(aabb.position.z), absf(aabb.end.z)))
	half = maxf(half, 0.02)
	kind.card_material.set_shader_parameter("width", half * 2.0)
	kind.card_material.set_shader_parameter("card_height", top)
	if not bake_tree_cards or DisplayServer.get_name() == "headless":
		print("[NoiseTerrain] tree cards: drawn conifer shape (no bake)")
		return
	var height_px: int = 256
	var width_px: int = clampi(roundi(height_px * half * 2.0 / top), 16, 512)
	var cache_key: String = _bake_cache.key("card", source, _bake_settings({"width": width_px, "height": height_px})) if cache_tree_bakes else ""
	var image: Image = _bake_cache.load_card(cache_key)
	var from: String = "loaded from the cache,"
	if image == null:
		from = "baked"
		image = await _render_tree_card(source, top, width_px, height_px)
		if image == null:
			return
		_bake_cache.save_card(cache_key, image)
	kind.card_material.set_shader_parameter("card_texture", ImageTexture.create_from_image(image))
	kind.card_material.set_shader_parameter("use_card_texture", true)
	print("[NoiseTerrain] tree cards: %s %dx%d from the tree model" % [from, width_px, height_px])


## The model to bake cards and impostors from. Compatibility takes a material's vertex colours as they look on a screen, where
## Forward+ takes them as light, so there they are turned into that first. Otherwise its cards would be too dark.
static func _bake_model(source: Mesh) -> Mesh:
	if not is_compatibility_renderer():
		return source
	var mesh: ArrayMesh = ArrayMesh.new()
	for i: int in source.get_surface_count():
		var arrays: Array = source.surface_get_arrays(i)
		var material: Material = source.surface_get_material(i)
		if material == null and source is PrimitiveMesh:
			material = (source as PrimitiveMesh).material
		var painted: BaseMaterial3D = material as BaseMaterial3D
		if painted != null and painted.vertex_color_use_as_albedo and not painted.vertex_color_is_srgb and arrays[Mesh.ARRAY_COLOR] != null:
			var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			for v: int in colours.size():
				colours[v] = colours[v].linear_to_srgb()
			arrays[Mesh.ARRAY_COLOR] = colours
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(i, material)
	return mesh


## What a bake is filed under, besides the tree: these, and that _bake_model() was used, where it changes anything.
static func _bake_settings(about: Dictionary) -> Dictionary:
	if is_compatibility_renderer():
		about.colours = "light"
	return about


## The side view for _bake_tree_card(), or null if it can't be rendered.
func _render_tree_card(source: Mesh, top: float, width_px: int, height_px: int) -> Image:
	print("[NoiseTerrain] tree cards: baking from the tree model...")
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(width_px, height_px)
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world: WorldEnvironment = WorldEnvironment.new()
	world.environment = env
	viewport.add_child(world)
	var model: MeshInstance3D = MeshInstance3D.new()
	model.mesh = _bake_model(source)
	viewport.add_child(model)
	var camera: Camera3D = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = top
	camera.near = 0.01
	camera.far = 20.0
	camera.position = Vector3(0.0, top * 0.5, 5.0)
	viewport.add_child(camera)
	camera.current = true
	add_child(viewport)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image: Image = viewport.get_texture().get_image()
	viewport.queue_free()
	if image == null or image.is_empty():
		print("[NoiseTerrain] tree cards: bake failed, using the drawn conifer shape")
		return null
	image.convert(Image.FORMAT_RGBA8)
	# Fill the clear pixels with the tree's average colour, so mipmaps don't darken the edges.
	var sum: Color = Color(0, 0, 0, 0)
	var count: int = 0
	for y: int in image.get_height():
		for x: int in image.get_width():
			var c: Color = image.get_pixel(x, y)
			if c.a > 0.5:
				sum += c
				count += 1
	if count < 10:
		print("[NoiseTerrain] tree cards: the bake came out empty, using the drawn conifer shape")
		return null
	var average: Color = sum / float(count)
	for y: int in image.get_height():
		for x: int in image.get_width():
			var c: Color = image.get_pixel(x, y)
			if c.a <= 0.5:
				image.set_pixel(x, y, Color(average.r, average.g, average.b, 0.0))
	image.generate_mipmaps()
	return image


## Replaces the flat card with an octahedral impostor of the tree model, if impostor_layout is
## set and there is a display to bake with. The impostor keeps the card's fades.
func _bake_tree_impostor(source: Mesh, kind: TreeKind) -> void:
	if impostor_layout == ImpostorLayout.OFF:
		return
	if DisplayServer.get_name() == "headless":
		print("[NoiseTerrain] tree impostors: no display, using the flat card")
		return
	var cache_key: String = ""
	var sunny: bool = impostor_normal_map and not kind.sun_shade.is_empty()
	if cache_tree_bakes:
		var bake_settings: Dictionary = {"views": impostor_views, "tile": impostor_tile_size, "slices": impostor_slices,
			"triangles": impostor_triangles, "collapse": impostor_collapse_empty, "blend": impostor_blend, "normals": impostor_normal_map}
		bake_settings = _bake_settings(bake_settings)
		if sunny: # (Only then, so that bakes from before there was such a thing still count.)
			bake_settings.sun = true
		cache_key = _bake_cache.key("impostor", source, bake_settings)
		if cache_key.is_empty():
			print("[NoiseTerrain] tree cache: this tree has a material that can't be checked for changes, so it is baked at every start")
	var imp: TreeImpostor = _bake_cache.load_impostor(cache_key)
	var from: String = "loaded from the cache"
	if imp == null:
		from = "baked"
		print("[NoiseTerrain] tree impostors: baking %d views..." % [impostor_views * impostor_views])
		var baker: TreeImpostorBaker = TreeImpostorBaker.new()
		baker.views = impostor_views
		baker.tile_size = impostor_tile_size
		baker.slices = impostor_slices
		baker.triangles = impostor_triangles
		baker.collapse_empty = impostor_collapse_empty
		baker.blend_padding = impostor_blend
		baker.bake_normals = impostor_normal_map
		if sunny:
			baker.sun_shade = kind.sun_shade
		imp = await baker.bake(_bake_model(source), self)
		if imp == null:
			print("[NoiseTerrain] tree impostors: bake failed, using the flat card")
			return
		_bake_cache.save_impostor(cache_key, imp)
	var layout: int = int(impostor_layout) - 1
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = load(_SHADERS + "tree_impostor.gdshader")
	imp.apply(material, layout, impostor_blend)
	_tree_materials.erase(kind.card_material)
	kind.card_material = material
	_tree_materials.push_front(material)
	kind.card = imp.make_mesh(layout)
	kind.impostor = imp
	print("[NoiseTerrain] tree impostors: %s, %d views about %.0f degrees apart, atlas %d px%s, %d triangles per tree, %s in %.2f s" % [
		imp.layouts[layout].name, imp.frame_count(), imp.view_step_degrees(), imp.views * imp.tile_size,
		(" + normal map" if imp.normal_atlas != null else "") + (" + sun shade" if imp.sun_atlas != null else ""), imp.triangle_count(layout), from, imp.bake_seconds])


## The baked impostor of one kind of tree (0 = the terrain's own), or null when it uses the flat card.
func get_tree_impostor(kind: int = 0) -> TreeImpostor:
	return _tree_kinds[kind].impostor


static func _make_tree_model() -> Mesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cone(st, 0.0, 0.3, 0.035, 0.03, 5, Color(0.2, 0.13, 0.08))
	_cone(st, 0.16, 0.72, 0.27, 0.0, 7, Color(0.08, 0.2, 0.05))
	_cone(st, 0.45, 1.0, 0.19, 0.0, 7, Color(0.13, 0.27, 0.07))
	st.generate_normals()
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	st.set_material(material)
	return st.commit()


static func _cone(st: SurfaceTool, y0: float, y1: float, r0: float, r1: float, sides: int, colour: Color) -> void:
	st.set_color(colour)
	for i: int in sides:
		var a0: float = TAU * float(i) / float(sides)
		var a1: float = TAU * float(i + 1) / float(sides)
		var p0: Vector3 = Vector3(cos(a0) * r0, y0, sin(a0) * r0)
		var p1: Vector3 = Vector3(cos(a1) * r0, y0, sin(a1) * r0)
		var q0: Vector3 = Vector3(cos(a0) * r1, y1, sin(a0) * r1)
		var q1: Vector3 = Vector3(cos(a1) * r1, y1, sin(a1) * r1)
		# Clockwise seen from outside: Godot's front face, so the outside is drawn and lit.
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(q0)
		if r1 > 0.0:
			st.add_vertex(p1)
			st.add_vertex(q1)
			st.add_vertex(q0)


## One flat card, 1 unit tall; the shader turns it to the camera and cuts out the tree shape.
static func _make_tree_card() -> Mesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.3, 1, 0), Vector3(0.3, 1, 0), Vector3(-0.3, 0, 0), Vector3(0.3, 0, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 1, 3, 2])
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
