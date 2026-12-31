class_name NoisyWaterRipples
extends SubViewport
## Ripples made by objects: a height grid on the graphics card, stepped by a shader. NoisyWater makes and drives it.
## It uses no compute shaders and no float textures, so it runs in a browser too.
##
## This viewport draws the finished shape for the water. The two inside it hold the ripples themselves, and take turns:
## each step is drawn in one, from the other. Being children, they are always drawn first.

const MOST_PUSHES: int = 32
const SECONDS_ASLEEP: float = 12.0 ## Stops working this long after the last push, when the ripples are gone.
const _FASTEST: float = 0.45 # Above 0.5 the ripples would blow up.

var area: Rect2 = Rect2() ## What is covered, as scene x and z.
var wave_speed: float = 1.5

var _grid: Vector2i = Vector2i.ONE
var _square: float = 0.125
var _corner: Vector2i = Vector2i.ZERO # In squares, by world position.
var _follows: bool = true
var _shape: ShaderMaterial
var _steps: Array[ShaderMaterial] = []
var _inner: Array[SubViewport] = []
var _turn: int = 0
var _pushes: PackedVector4Array = PackedVector4Array()
var _quiet: float = INF
var _waited: float = 0.0
var _reset: bool = true


## covers: metres. most: squares along the longest side. walls: ripples bounce off the edges, and the area stays put.
func setup(covers: Vector2, most: int, walls: bool) -> void:
	_square = maxf(maxf(covers.x, covers.y) / float(most), 0.06)
	_grid = Vector2i(maxi(ceili(covers.x / _square), 8), maxi(ceili(covers.y / _square), 8))
	_follows = not walls
	for i: int in 2:
		var viewport: SubViewport = SubViewport.new()
		add_child(viewport)
		_inner.append(viewport)
		var material: ShaderMaterial = _fill(viewport, preload("shaders/ripple_step.gdshader"))
		material.set_shader_parameter("walls", walls)
		material.set_shader_parameter("grid", _grid)
		material.set_shader_parameter("square", _square)
		_steps.append(material)
	for i: int in 2:
		_steps[i].set_shader_parameter("last_step", _inner[1 - i].get_texture())
	_shape = _fill(self, preload("shaders/ripple_shape.gdshader"))
	_shape.set_shader_parameter("grid", _grid)
	_shape.set_shader_parameter("square", _square)


## Metres of the ripple grid, which can be a little more than was asked for.
func covered() -> Vector2:
	return Vector2(_grid) * _square


## True if a push now would be drawn, so the water should gather them.
func is_due(delta: float) -> bool:
	_waited += delta
	return _waited >= 1.0 / 75.0


## Water pushed aside at a spot: where and how much it was at the last step, and is now. Scene x and z, metres.
func push(was: Vector2, was_amount: float, now: Vector2, now_amount: float, radius: float) -> void:
	if _pushes.size() + 2 > MOST_PUSHES or (is_zero_approx(was_amount) and is_zero_approx(now_amount)):
		return
	if was.is_equal_approx(now) and absf(was_amount - now_amount) < 0.00001:
		return
	var wide: float = maxf(radius, _square * 1.5)
	_pushes.append(Vector4(was.x, was.y, wide, was_amount))
	_pushes.append(Vector4(now.x, now.y, wide, now_amount))
	_quiet = 0.0


## One step. centre: scene x and z to cover. origin: scene to world position.
func advance(centre: Vector2, origin: Vector2) -> void:
	var time: float = minf(_waited, 0.1)
	_waited = 0.0
	_quiet += time
	var asleep: bool = _quiet > SECONDS_ASLEEP
	if asleep:
		_reset = true # Whatever is left is forgotten before the next push.
	var corner: Vector2i = Vector2i(((centre + origin) / _square - Vector2(_grid) * 0.5).round())
	var scroll: Vector2i = corner - _corner if _follows else Vector2i.ZERO
	_corner = corner
	area = Rect2(Vector2(corner) * _square - origin, covered())
	if not _follows:
		area.position = centre - covered() * 0.5
	if asleep:
		return
	_turn = 1 - _turn
	var step: ShaderMaterial = _steps[_turn]
	for i: int in _pushes.size():
		var p: Vector4 = _pushes[i]
		_pushes[i] = Vector4(p.x - area.position.x, p.y - area.position.y, p.z, p.w)
	var count: int = _pushes.size()
	_pushes.resize(MOST_PUSHES)
	step.set_shader_parameter("pushes", _pushes)
	step.set_shader_parameter("push_count", 0 if _reset else count)
	step.set_shader_parameter("scroll", scroll)
	step.set_shader_parameter("reset", _reset)
	step.set_shader_parameter("speed", minf(pow(wave_speed * time / _square, 2.0), _FASTEST))
	step.set_shader_parameter("keep", exp(-0.6 * time))
	_pushes = PackedVector4Array() # Not clear(): the material still holds this one.
	_reset = false
	_shape.set_shader_parameter("ripples", _inner[_turn].get_texture())
	_inner[_turn].render_target_update_mode = SubViewport.UPDATE_ONCE
	render_target_update_mode = SubViewport.UPDATE_ONCE


func is_asleep() -> bool:
	return _quiet > SECONDS_ASLEEP


func _fill(viewport: SubViewport, shader: Shader) -> ShaderMaterial:
	viewport.size = _grid
	viewport.disable_3d = true
	viewport.transparent_bg = true # Keeps the fourth channel.
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect: ColorRect = ColorRect.new()
	rect.size = Vector2(_grid)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	rect.material = material
	viewport.add_child(rect)
	return material
