class_name NoisyWaterWaves
extends RefCounted
## The shape of the water, worked out on the processor. shaders/waves.gdshaderinc does the same sums: keep the two
## in step. Positions are scene positions.

const COUNT: int = 6
const SHORE_COUNT: int = 64 ## Waves on the beach before their sizes repeat.
const GRAVITY: float = 9.81
const WRAP: float = 4096.0 ## The beach variation repeats after this many metres.
const _LENGTHS: Array[float] = [1.0, 0.72, 0.53, 0.38, 0.27, 0.19]
const _TURNS: Array[float] = [0.0, 0.55, -0.7, 1.0, -0.35, -1.0]
const _STARTS: Array[float] = [0.0, 2.1, 4.4, 1.3, 5.2, 3.6]
## Bends the swells and varies their height, so they never form a grid. As in waves.gdshaderinc.
const SWELL_BEND: float = 1.5
const SWELL_VARY: float = 0.33
const _SWELL_X: Vector4 = Vector4(29.0, -17.0, 37.0, -11.0)
const _SWELL_Z: Vector4 = Vector4(13.0, 31.0, -25.0, -43.0)
const _SWELL_STARTS: Vector4 = Vector4(0.0, 1.9, 4.1, 5.3)
const _SWELL_MIX: Array[Vector4] = [Vector4(1.0, 0.5, 0.0, 0.0), Vector4(-0.5, 0.0, 1.0, 0.0), Vector4(0.0, -1.0, 0.0, 0.5),
		Vector4(0.0, 0.5, 0.0, -1.0), Vector4(0.0, 0.0, -1.0, 0.5), Vector4(-1.0, 0.0, 0.0, -0.5)]

var waves: PackedVector4Array = PackedVector4Array() ## Direction times wave number (x, z), height either way, phase now.
var sharpness: float = 0.12
var shore: Vector4 = Vector4.ZERO ## Height, phase now, phase growth with sqrt(depth), depth where they begin.
var swash_reach: float = 3.0 ## The most metres the water runs up the beach.
var depth_at: Callable ## (x: float, z: float) -> float: water depth without waves.
var world_wrap: Vector2 = Vector2.ZERO

var _speeds: PackedFloat64Array = PackedFloat64Array()
var _shore_speed: float = 0.0


func _init() -> void:
	waves.resize(COUNT)
	_speeds.resize(COUNT)


## tall: metres from trough to crest of the larger waves. direction: degrees, where they go (0 = +x, 90 = +z).
func set_swell(tall: float, length: float, direction: float, spread: float, choppiness: float, speed: float) -> void:
	var total: float = 0.0
	for i: int in COUNT:
		total += _LENGTHS[i] * _LENGTHS[i] * 0.5
	var scale: float = tall * 0.25 / sqrt(total) # Wave height as sailors give it is 4 times the spread of heights.
	for i: int in COUNT:
		var k: float = TAU / maxf(length * _LENGTHS[i], 0.1)
		var angle: float = deg_to_rad(direction + spread * _TURNS[i])
		waves[i] = Vector4(cos(angle) * k, sin(angle) * k, _LENGTHS[i] * scale, 0.0)
		_speeds[i] = sqrt(GRAVITY * k) * speed
	sharpness = choppiness * 0.25


## period: seconds from one wave on the beach to the next. slope: how steep a typical beach is (metres down per metre out).
func set_shore(tall: float, period: float, from_depth: float, slope: float) -> void:
	_shore_speed = TAU / maxf(period, 0.5)
	swash_reach = 1.3 * 0.35 * period # 1.3 m/s on average, for the 35% of the time it runs up.
	shore = Vector4(tall, 0.0, 2.0 * _shore_speed / (sqrt(GRAVITY) * slope), from_depth)


## time in seconds. origin: how far the scene has been moved from its true position (floating origin).
func set_time(time: float, origin: Vector2) -> void:
	for i: int in COUNT:
		var w: Vector4 = waves[i]
		var start: float = float(w.x) * float(origin.x) + float(w.y) * float(origin.y) + _STARTS[i]
		w.w = fposmod(start - _speeds[i] * time, TAU)
		waves[i] = w
	shore.y = fposmod(_shore_speed * time, TAU * float(SHORE_COUNT))
	world_wrap = Vector2(fposmod(origin.x, WRAP), fposmod(origin.y, WRAP))


## Height of the water above its level.
func height(x: float, z: float) -> float:
	var depth: float = depth_at.call(x, z)
	return _swell(x, z, depth) + _shore_wave(x, z, depth)


## The highest the waves get above the level, for deciding what is near the water.
func highest() -> float:
	var most: float = shore.x
	for w: Vector4 in waves:
		most += w.z * (1.0 + sharpness) * (1.0 + SWELL_VARY * 1.5)
	return most


func _swell(x: float, z: float, depth: float) -> float:
	var sum: float = 0.0
	var turn: Vector4 = ((x + world_wrap.x) * _SWELL_X + (z + world_wrap.y) * _SWELL_Z) * TAU / WRAP + _SWELL_STARTS
	var broad: Vector4 = Vector4(sin(turn.x), sin(turn.y), sin(turn.z), sin(turn.w))
	for i: int in COUNT:
		var w: Vector4 = waves[i]
		var bend: Vector4 = _SWELL_MIX[i]
		var k: float = sqrt(w.x * w.x + w.y * w.y)
		var angle: float = w.x * x + w.y * z + w.w + k * SWELL_BEND * bend.dot(broad)
		var size: float = 1.0 + SWELL_VARY * Vector4(bend.w, bend.x, bend.y, bend.z).dot(broad)
		sum += w.z * size * smoothstep(0.0, 1.0, depth * k * 1.5) * (cos(angle) + sharpness * cos(2.0 * angle))
	return sum


func _shore_variation(x: float, z: float) -> float:
	var px: float = (x + world_wrap.x) * TAU / WRAP
	var pz: float = (z + world_wrap.y) * TAU / WRAP
	return sin(px * 28.0 + 1.3 * sin(pz * 17.0)) * sin(pz * 24.0 + 1.7 * sin(px * 13.0))


static func _shore_profile(angle: float) -> float:
	var c: float = 0.5 + 0.5 * cos(angle + 0.6 * cos(angle))
	return c * c


func _swash(x: float, z: float, angle: float, slope: float) -> float:
	var turn: float = angle / TAU
	var wave: float = floorf(turn)
	var since: float = turn - wave
	var px: float = (x + world_wrap.x) * TAU / WRAP
	var pz: float = (z + world_wrap.y) * TAU / WRAP
	var part: float = TAU / float(SHORE_COUNT)
	var size: float = 0.75 + 0.15 * sin(wave * part * 23.0) + 0.2 * sin(px * 173.0 + wave * part * 11.0) * sin(pz * 151.0 + wave * part * 19.0)
	var up: float = 1.0 - since / 0.35
	var down: float = (since - 0.35) / 0.65
	var run: float = 1.0 - up * up if since < 0.35 else 1.0 - down * down * (3.0 - 2.0 * down)
	return minf(shore.x * 0.6, slope * swash_reach) * (size * run - 0.15)


## Depth averaged over some 6 m, and how it changes in x and z.
func _smooth_depth(x: float, z: float, here: float) -> Vector3:
	const STEP: float = 3.0
	var w: float = depth_at.call(x - STEP, z)
	var e: float = depth_at.call(x + STEP, z)
	var n: float = depth_at.call(x, z - STEP)
	var s: float = depth_at.call(x, z + STEP)
	var nw: float = depth_at.call(x - STEP, z - STEP)
	var ne: float = depth_at.call(x + STEP, z - STEP)
	var sw: float = depth_at.call(x - STEP, z + STEP)
	var se: float = depth_at.call(x + STEP, z + STEP)
	return Vector3((4.0 * here + 2.0 * (w + e + n + s) + nw + ne + sw + se) / 16.0,
			(2.0 * (e - w) + ne + se - nw - sw) / (8.0 * STEP), (2.0 * (s - n) + sw + se - nw - ne) / (8.0 * STEP))


func _shore_wave(x: float, z: float, depth: float) -> float:
	if shore.x <= 0.0 or depth > shore.w + 2.0 or depth < -2.5:
		return 0.0
	var even: Vector3 = _smooth_depth(x, z, depth)
	var slope: float = Vector2(even.y, even.z).length()
	var root: float = sqrt(maxf(even.x, 0.0) + 0.25)
	var vary: float = _shore_variation(x, z)
	var angle: float = shore.y + shore.z * (root - maxf(-even.x, 0.0) * 0.35) + vary * 2.5
	var a: float = shore.x * (1.0 + 0.3 * vary) * (1.0 - smoothstep(shore.w * 0.35, shore.w, even.x)) * (1.0 - smoothstep(shore.w, shore.w + 2.0, depth))
	a *= smoothstep(-2.5, -1.0, depth)
	a *= 1.0 - smoothstep(0.7, 2.2, slope * shore.z * 0.5 / root)
	var edge: float = _swash(x, z, angle, slope) * smoothstep(-2.5, -1.0, depth)
	return lerpf(a * (_shore_profile(angle) - 0.3), edge, 1.0 - smoothstep(0.05, 0.6, depth))
