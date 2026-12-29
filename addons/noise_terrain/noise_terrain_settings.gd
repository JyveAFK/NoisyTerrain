class_name NoiseTerrainSettings
extends Resource
## The recipe for the endless terrain: every height comes from world coordinates and the seed,
## so any spot can be worked out on its own, in any order, on any thread.
##
## Layers:
##  1. Biome noise (very large) -> height_curve gives the base land height, roughness_curve says how hilly.
##  2. Detail noise (smaller, fractal) adds hills, ridged mountains and dunes on top.
##  3. Lake noise -> lake_curve sinks low ground below the water line to make lakes.
##  4. Mesas (if turned on) raise flat-topped hills with stepped cliffs in dry land.
##  5. Canyons (if turned on) wind through dry land, with the same stepped cliffs.
##  6. Cell overrides replace or add to chosen cells with a height-map texture.

@export var seed: int = 1
## Size in metres of the biggest (most distant) terrain cell. Cell overrides use this size too.
@export var cell_size: float = 4096.0
## World height of the water surface.
@export var sea_level: float = 0.0
## The water is drawn this much higher (or lower, below 0). The land, trees and colours still go by sea_level, so this can
## change at any time.
@export var tide: float = 0.0

@export_group("Biome noise (large)")
## Metres across one biome feature (continent, mountain range, plain).
@export var biome_scale: float = 18000.0
## Biome noise (0 to 1) -> base land height as a fraction of max_height. Below 0 is under water.
@export var height_curve: Curve
## Biome noise (0 to 1) -> how strong the detail noise is there (0 flat, 1 full mountains).
@export var roughness_curve: Curve
@export var max_height: float = 2200.0

@export_group("Detail noise")
## Metres across one hill or mountain.
@export var detail_scale: float = 3200.0
## Height in metres the detail noise can add where roughness is 1.
@export var detail_height: float = 1300.0
@export_range(1, 8) var detail_octaves: int = 6
## 0 = rolling hills, 1 = sharp ridged mountains.
@export_range(0.0, 1.0) var ridge_amount: float = 0.7
## Sand dunes in dry areas: height and length in metres.
@export var dune_height: float = 22.0
@export var dune_scale: float = 260.0

@export_group("Mesas")
## Flat-topped hills with stepped cliffs in dry land. 0 = none, 1 = full height.
@export_range(0.0, 1.0) var mesa_strength: float = 0.0
## Metres from one mesa to the next.
@export_range(500.0, 10000.0, 1.0, "or_greater") var mesa_scale: float = 2600.0
## Metres the tallest mesas rise above the land round them, at full strength.
@export_range(20.0, 1000.0, 1.0, "or_greater") var mesa_height: float = 260.0
## Metres from one flat step to the next, on average.
@export_range(10.0, 300.0, 1.0, "or_greater") var mesa_step: float = 85.0

@export_group("Canyons")
## Winding cuts through dry land, with stepped cliffs. They are deepest through mesas and other high ground. 0 = none, 1 = full depth.
@export_range(0.0, 1.0) var canyon_strength: float = 0.0
## Metres across one bend. Larger also puts canyons further apart.
@export_range(500.0, 20000.0, 1.0, "or_greater") var canyon_scale: float = 5000.0
## Metres across the floor.
@export_range(10.0, 1000.0, 1.0, "or_greater") var canyon_width: float = 110.0
## Metres the floor lies below the general level of the land, but never below the water. (Hills and mesas come on top of this.)
@export_range(10.0, 1000.0, 1.0, "or_greater") var canyon_depth: float = 180.0

@export_group("Lakes")
## Metres across one lake.
@export var lake_scale: float = 2600.0
## Lake noise (0 to 1) -> how far the ground sinks (0 none, 1 fully below water). Edit to set how common lakes are and how steep the shores.
@export var lake_curve: Curve
@export var lake_depth: float = 18.0
## Lakes only form on ground lower than this (the water is one level everywhere).
@export var lake_max_altitude: float = 140.0

@export_group("Climate")
## Metres across one wet or dry region. Dry = desert and dunes, wet = grass and forest.
@export var moisture_scale: float = 14000.0
@export var tree_line: float = 1250.0
@export var snow_line: float = 1650.0

@export_group("Cell overrides")
@export var overrides: Array[NoiseTerrainCellOverride] = []

const _LUT: int = 256
const _CANYON_FLOOR: float = 7.0 # Canyon floors stay this far above the water (m).
const _CANYON_WALL: float = 1.2 # How steep canyon walls are on average, before they are cut into steps.

var _biome: FastNoiseLite = FastNoiseLite.new()
var _detail: FastNoiseLite = FastNoiseLite.new()
var _ridge: FastNoiseLite = FastNoiseLite.new()
var _dune: FastNoiseLite = FastNoiseLite.new()
var _lake: FastNoiseLite = FastNoiseLite.new()
var _moist: FastNoiseLite = FastNoiseLite.new()
var _mesa: FastNoiseLite = FastNoiseLite.new()
var _mesa_edge: FastNoiseLite = FastNoiseLite.new()
var _canyon: FastNoiseLite = FastNoiseLite.new()
var _height_lut: PackedFloat32Array = PackedFloat32Array()
var _rough_lut: PackedFloat32Array = PackedFloat32Array()
var _lake_lut: PackedFloat32Array = PackedFloat32Array()
var _lake_from: float = 2.0 # The lake noise where lake_curve starts to sink the ground (2 = no lakes).
var _cells: Dictionary = {} # Vector2i -> [PackedFloat32Array, width, height, NoiseTerrainCellOverride]
var _prepared: bool = false


## Fills in any missing curves with sensible defaults.
func ensure_defaults() -> void:
	if height_curve == null:
		height_curve = _curve([[0.0, -0.3], [0.3, -0.06], [0.37, 0.008], [0.55, 0.03], [0.75, 0.22], [1.0, 0.6]], -1.0, 1.0)
	if roughness_curve == null:
		roughness_curve = _curve([[0.0, 0.05], [0.37, 0.04], [0.5, 0.1], [0.7, 0.55], [1.0, 1.0]], 0.0, 1.0)
	if lake_curve == null:
		lake_curve = _curve([[0.0, 0.0], [0.5, 0.0], [0.72, 1.0], [1.0, 1.0]], 0.0, 1.0)


static func _curve(points: Array, low: float, high: float) -> Curve:
	var c: Curve = Curve.new()
	c.min_value = low
	c.max_value = high
	for p: Array in points:
		c.add_point(Vector2(p[0], p[1]))
	return c


## Call once on the main thread before any height queries. Bakes the curves and height maps
## into plain arrays so worker threads can read them safely. Await it: noise textures may
## still be generating.
func prepare() -> void:
	ensure_defaults()
	_setup(_biome, 0, 1.0 / biome_scale, 4, FastNoiseLite.FRACTAL_FBM)
	_setup(_detail, 1, 1.0 / detail_scale, detail_octaves, FastNoiseLite.FRACTAL_FBM)
	_setup(_ridge, 2, 1.0 / (detail_scale * 1.7), maxi(detail_octaves - 1, 1), FastNoiseLite.FRACTAL_RIDGED)
	_setup(_dune, 3, 1.0 / dune_scale, 2, FastNoiseLite.FRACTAL_RIDGED)
	_setup(_lake, 4, 1.0 / lake_scale, 2, FastNoiseLite.FRACTAL_FBM)
	_setup(_moist, 5, 1.0 / moisture_scale, 3, FastNoiseLite.FRACTAL_FBM)
	_setup(_mesa, 6, 1.0 / mesa_scale, 2, FastNoiseLite.FRACTAL_FBM)
	_setup(_mesa_edge, 7, 4.0 / mesa_scale, 3, FastNoiseLite.FRACTAL_FBM)
	_setup(_canyon, 8, 1.0 / canyon_scale, 3, FastNoiseLite.FRACTAL_FBM)
	_canyon.fractal_gain = 0.4 # Fewer small loops, which would be round pits.
	_height_lut = _bake(height_curve)
	_rough_lut = _bake(roughness_curve)
	_lake_lut = _bake(lake_curve)
	_lake_from = 2.0
	for i: int in _LUT:
		if _lake_lut[i] > 0.0:
			_lake_from = float(i) / float(_LUT - 1)
			break
	_cells.clear()
	for o: NoiseTerrainCellOverride in overrides:
		if o == null or o.height_map == null:
			continue
		var image: Image = o.height_map.get_image()
		if image == null: # A NoiseTexture2D that is still generating.
			await o.height_map.changed
			image = o.height_map.get_image()
		if image == null:
			push_warning("NoiseTerrain: override at %s has no readable image, skipped." % o.cell)
			continue
		if image.is_compressed():
			image.decompress()
		var w: int = image.get_width()
		var h: int = image.get_height()
		var data: PackedFloat32Array = PackedFloat32Array()
		data.resize(w * h)
		for y: int in h:
			for x: int in w:
				data[y * w + x] = image.get_pixel(x, y).r
		_cells[o.cell] = [data, w, h, o]
		print("[NoiseTerrain] override cell %s ready (%dx%d height map)" % [o.cell, w, h])
	_prepared = true


## A copy for one thread to use alone. Godot counts the users of an object, a noise or an array
## on every script call, and threads sharing them queue up to change those counts. Cheap next
## to building a cell, so a fresh one is made for each cell and never goes out of date.
## Copies every variable, a subclass's too; anything but noises and number arrays is shared.
func thread_copy() -> NoiseTerrainSettings:
	var copy: NoiseTerrainSettings = get_script().new()
	for property: Dictionary in get_property_list():
		if not (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var value: Variant = get(property.name)
		if value is FastNoiseLite:
			value = value.duplicate()
		elif value is PackedFloat32Array:
			value = value.duplicate()
		copy.set(property.name, value)
	return copy


func _setup(n: FastNoiseLite, offset: int, frequency: float, octaves: int, fractal: int) -> void:
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed * 31 + offset * 1013
	n.frequency = frequency
	n.fractal_type = fractal
	n.fractal_octaves = octaves


func _bake(c: Curve) -> PackedFloat32Array:
	var a: PackedFloat32Array = PackedFloat32Array()
	a.resize(_LUT)
	for i: int in _LUT:
		a[i] = c.sample(float(i) / float(_LUT - 1))
	return a


static func _lut(a: PackedFloat32Array, t: float) -> float:
	var f: float = clampf(t, 0.0, 1.0) * float(_LUT - 1)
	var i: int = int(f)
	if i >= _LUT - 1:
		return a[_LUT - 1]
	return lerpf(a[i], a[i + 1], f - float(i))


## 0 = dry (desert), 1 = wet (forest). Safe on any thread after prepare().
func moisture(x: float, z: float) -> float:
	return clampf(_moist.get_noise_2d(x, z) * 0.9 + 0.5, 0.0, 1.0)


## Moisture used to place trees (forest above about 0.46). Same as moisture() unless a
## subclass wants trees somewhere the ground colour should not say forest (hedgerows, say).
## Safe on any thread after prepare().
func tree_moisture(x: float, z: float) -> float:
	return moisture(x, z)


## A spare 0 to 1 value stored per terrain vertex (COLOR.b) for a custom terrain shader.
## 0 everywhere by default. Safe on any thread after prepare().
func ground_extra(_x: float, _z: float) -> float:
	return 0.0


## Whether there are farm fields here, 0 to 1, for a NoiseTerrain with `fields` set. Hedges and walls stand
## where it is over 0.5, and it is stored per terrain vertex (COLOR.a) for the ground's colour. By default: low,
## gentle grassland between the dry land and the woods. Override it to keep fields off your roads, say.
## h is the ground's height, normal_y how level it is (1 = flat). Safe on any thread after prepare().
func field_cover(x: float, z: float, h: float, normal_y: float) -> float:
	var moist: float = moisture(x, z)
	return smoothstep(0.38, 0.44, moist) * smoothstep(0.54, 0.50, moist) \
			* smoothstep(sea_level + 6.0, sea_level + 12.0, h) * smoothstep(tree_line * 0.4, tree_line * 0.3, h) \
			* smoothstep(0.955, 0.975, normal_y)


## What is stored in the ground's COLOR at each point: moisture(), forest cover, ground_extra() and field_cover() (1 if
## with_fields is off). You need not override this one, but it is the slowest part of building a cell: if your versions of those
## work out the same things (the distance to a road, say), one here that does each only once is quicker. It has to give the
## very same numbers as they do. Safe on any thread after prepare().
func ground_colour(x: float, z: float, h: float, normal_y: float, with_fields: bool) -> Color:
	var moist: float = moisture(x, z)
	return Color(moist, NoiseTerrain.forest_cover(self, moist, h, normal_y), ground_extra(x, z),
			field_cover(x, z, h, normal_y) if with_fields else 1.0)


## Whether this land has long, steep cliffs. Then cells fit their triangles to the ground, which takes a little longer
## to build and keeps far cliffs from looking like a saw. Override it if your own land has cliffs.
func has_cliffs() -> bool:
	return mesa_strength > 0.0 or canyon_strength > 0.0


## Ground height in metres at a world position. Safe on any thread after prepare().
func height(x: float, z: float) -> float:
	var h: float = _noise_height(x, z)
	if _cells.is_empty():
		return h
	var cx: int = floori(x / cell_size)
	var cz: int = floori(z / cell_size)
	var entry: Variant = _cells.get(Vector2i(cx, cz))
	if entry == null:
		return h
	var o: NoiseTerrainCellOverride = entry[3]
	var u: float = x / cell_size - float(cx)
	var v: float = z / cell_size - float(cz)
	var edge: float = minf(minf(u, 1.0 - u), minf(v, 1.0 - v)) / o.blend_margin
	var weight: float = smoothstep(0.0, 1.0, edge)
	var mapped: float = o.base_height + o.height_scale * _bilinear(entry[0], entry[1], entry[2], u, v)
	if o.mode == NoiseTerrainCellOverride.Mode.ADD:
		return h + mapped * weight
	return lerpf(h, mapped, weight)


func _noise_height(x: float, z: float) -> float:
	var b: float = _biome.get_noise_2d(x, z) * 0.9 + 0.5
	var base: float = _lut(_height_lut, b) * max_height
	var rough: float = _lut(_rough_lut, b)
	var d: float = _detail.get_noise_2d(x, z)
	var r: float = _ridge.get_noise_2d(x, z) * 0.5 + 0.5
	var h: float = base + rough * detail_height * (d * 0.4 + ridge_amount * r * r) + d * 14.0
	# Lakes: sink low ground under the water line.
	# The lake strength fades in and out with the base height (never a hard cut-off, which
	# would leave a cliff along that contour): none on the sea bed, none on high ground.
	var by_lake: float = 0.0 # Near or in a lake: no room for mesas.
	if base > sea_level - lake_depth * 3.0 and base < lake_max_altitude:
		var lake: float = _lake.get_noise_2d(x, z) * 0.9 + 0.5
		var sink: float = _lut(_lake_lut, lake)
		if mesa_strength > 0.0:
			# Starts well before the shore, or the steps would pile up into one wall there.
			by_lake = smoothstep(_lake_from - 0.3, _lake_from + 0.1, lake) * smoothstep(lake_max_altitude, lake_max_altitude * 0.4, base)
		if sink > 0.0:
			sink *= smoothstep(lake_max_altitude, lake_max_altitude * 0.4, base)
			sink *= smoothstep(sea_level - lake_depth * 3.0, sea_level + 4.0, base)
			sink = sink * sink * (3.0 - 2.0 * sink) # Ease in and out for gentle shores.
			h = lerpf(h, minf(h, sea_level - lake_depth), sink)
	var on_mesa: float = 0.0
	if mesa_strength > 0.0 and base > sea_level:
		var room: float = smoothstep(0.42, 0.32, moisture(x, z)) * smoothstep(sea_level, sea_level + 25.0, base) \
				* smoothstep(0.7, 0.4, rough) * (1.0 - by_lake)
		if room > 0.0:
			var raised: Vector2 = _raise_mesa(x, z, h, room)
			h = raised.x
			on_mesa = raised.y
	if canyon_strength > 0.0 and h > sea_level + _CANYON_FLOOR:
		var open: float = smoothstep(0.42, 0.34, moisture(x, z)) * smoothstep(0.8, 0.5, rough)
		if open > 0.0:
			var cut: float = h - _cut_canyon(x, z, h, base, open)
			h -= cut
			on_mesa = maxf(on_mesa, smoothstep(0.0, 15.0, cut)) # No dunes there either.
	# Dunes in dry areas above the water (none at all below sea_level + 2, so skip the lookups).
	if dune_height > 0.0 and h > sea_level + 2.0:
		var dry: float = smoothstep(0.42, 0.3, moisture(x, z))
		if dry > 0.0:
			var dune: float = _dune.get_noise_2d(x * 0.45 + z * 0.2, z) * 0.5 + 0.5
			h += dry * dune_height * dune * smoothstep(sea_level + 2.0, sea_level + 30.0, h) * (1.0 - rough * 0.7) * (1.0 - on_mesa)
	return h


## Raises ground of height h to a mesa, if there is one here. room = how much space there is for mesas (0 none,
## 1 plenty): they get smaller and rarer towards 0, not lower, so they end in cliffs too.
## Returns the new height, and how much of a mesa this is (0 to 1).
func _raise_mesa(x: float, z: float, h: float, room: float) -> Vector2:
	var place: float = _mesa.get_noise_2d(x, z) * 0.9 + 0.5 - (1.0 - room) * 0.5
	if place < 0.35:
		return Vector2(h, 0.0)
	var edge: float = _mesa_edge.get_noise_2d(x, z)
	place += edge * 0.08 * smoothstep(0.35, 0.45, place)
	var mesa: float = smoothstep(0.42, 0.52, place)
	if mesa <= 0.0:
		return Vector2(h, 0.0)
	var lift: float = smoothstep(0.42, 0.85, place) * mesa_height * mesa_strength
	return Vector2(lerpf(h, _step_height(h + lift), mesa * minf(mesa_strength * 4.0, 1.0)), mesa)


## Lowers ground of height h to a canyon, if there is one here. level = the general level of the land, open = how much
## room there is for canyons (0 none, 1 plenty): towards 0 the floor climbs until it meets the ground.
## Returns the new height.
func _cut_canyon(x: float, z: float, h: float, level: float, open: float) -> float:
	var bottom: float = maxf(level - canyon_depth, sea_level + _CANYON_FLOOR) + (1.0 - open) * 700.0
	if bottom >= h:
		return h
	# Canyons follow the line where the noise is 0. How far that is: the noise here, over how fast it changes.
	var here: float = _canyon.get_noise_2d(x, z)
	var most: float = 8.0 / canyon_scale
	var reach: float = canyon_width * 0.5 + (h - bottom + mesa_step) / _CANYON_WALL
	if absf(here) > reach * most:
		return h
	var change: Vector2 = Vector2(_canyon.get_noise_2d(x + 60.0, z) - _canyon.get_noise_2d(x - 60.0, z),
			_canyon.get_noise_2d(x, z + 60.0) - _canyon.get_noise_2d(x, z - 60.0)) / 120.0
	# (Not less than a little, or a canyon would close where the noise is level.)
	var away: float = absf(here) / minf(sqrt(change.length_squared() + 0.1 / (canyon_scale * canyon_scale)), most)
	var wall: float = _step_height(bottom + maxf(away - canyon_width * 0.5, 0.0) * _CANYON_WALL)
	return lerpf(h, minf(h, maxf(wall, bottom)), canyon_strength)


## Snaps a height to the flat steps of the rock layers. Going up from one step: level ground, then a slope of
## fallen rock, then a cliff. The layers lie at the same heights everywhere, and are not all equally thick.
func _step_height(h: float) -> float:
	var t: float = (h - sea_level) / mesa_step
	var layer: float = floorf(t)
	if t < _layer_floor(layer):
		layer -= 1.0
	elif t >= _layer_floor(layer + 1.0):
		layer += 1.0
	var bottom: float = _layer_floor(layer)
	var thick: float = _layer_floor(layer + 1.0) - bottom
	var part: float = (t - bottom) / thick
	part = 0.06 * part + 0.34 * smoothstep(0.40, 0.88, part) + 0.60 * smoothstep(0.76, 0.97, part)
	return sea_level + (bottom + part * thick) * mesa_step


## Where a rock layer starts, counted in layers of the average thickness.
static func _layer_floor(layer: float) -> float:
	return layer + 0.2 * sin(layer * 2.4)


static func _bilinear(data: PackedFloat32Array, w: int, h: int, u: float, v: float) -> float:
	var fx: float = clampf(u, 0.0, 1.0) * float(w - 1)
	var fy: float = clampf(v, 0.0, 1.0) * float(h - 1)
	var x0: int = int(fx)
	var y0: int = int(fy)
	var x1: int = mini(x0 + 1, w - 1)
	var y1: int = mini(y0 + 1, h - 1)
	var tx: float = fx - float(x0)
	var ty: float = fy - float(y0)
	var top: float = lerpf(data[y0 * w + x0], data[y0 * w + x1], tx)
	var bottom: float = lerpf(data[y1 * w + x0], data[y1 * w + x1], tx)
	return lerpf(top, bottom, ty)
