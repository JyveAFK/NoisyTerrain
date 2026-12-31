class_name WebAtmosphere
extends Node3D
## A sky, sun and distance haze worked out from the air, for every renderer: the web and phones (Compatibility) included.
##
## It has the look and the settings of SunshineAtmosphere, which needs Forward+. Add it to a scene, set [member sun] and [member world_environment],
## and turn the Environment's own fog off. The time of day is the angle of the sun. Hide the node to turn it off.
## [br][br]
## The sky is a Sky of its own, put in place of the Environment's while this shows. The haze is a sheet over the screen that reads the depth
## and screen textures: before see-through things are drawn for the land, and after the water for a level sheet of water.
## Compatibility can only undo the Linear, Reinhard and Filmic tonemappers: with ACES or AgX the haze's colours are off.

@export var sun: DirectionalLight3D
@export var world_environment: WorldEnvironment

@export_group("Air")
## How thick the air is. 1 is Earth's; more makes distances look bigger and sunsets redder.
@export_range(0.01, 10.0, 0.01, "or_greater") var density: float = 3.0:
	set(value):
		_tables_old = _tables_old or density != value
		density = value
## How hazy the air is. 1 is a clear day.
@export_range(0.0, 20.0, 0.01, "or_greater") var haze: float = 1.0:
	set(value):
		_tables_old = _tables_old or haze != value
		haze = value
## How tightly the haze's glow gathers round the sun.
@export_range(0.0, 0.99, 0.01) var glow_focus: float = 0.93
## How bright the sky, the sun's disc and the haze are together.
@export_range(0.0, 10.0, 0.01, "or_greater") var brightness: float = 1.0
## Colours the sky and the haze, but not the sunlight.
@export_color_no_alpha var tint: Color = Color.WHITE
## Keeps the glow out of air in the shadow of hills, so that one in front of the sun has no halo on it.
@export var glow_shadows: bool = true

@export_group("Sun")
## The sunlight's colour before it goes through the air, which reddens it. Used instead of the light's own colour.
@export_color_no_alpha var sunlight: Color = Color.WHITE
## The radius of the sun's disc. The real sun's is 0.27 degrees.
@export_range(0.05, 5.0, 0.01, "suffix:°") var disc_radius: float = 0.9

@export_group("World")
## World Y of sea level: the air is thickest there.
@export var sea_level: float = 0.0
## Level water, which is see-through and so has to be hazed by itself: on or off, and its world Y.
@export var water: bool = false
@export var water_height: float = 0.0
## The material priority the water's haze is drawn with: above the water's own, and below that of anything see-through over the water.
@export_range(-128, 127) var water_priority: int = 1

@export_group("Quality")
## Steps along each ray, through the sky and through the haze. Fewer is faster: 12 and 5 will do on a phone.
@export_range(4, 64) var sky_steps: int = 24
@export_range(2, 32) var haze_steps: int = 8

# Earth's air, as in SunshineAtmosphere.gd, but per km: for light of 680, 550 and 440 nm.
const _SOLAR: Vector3 = Vector3(1.474, 1.8504, 1.91198)
const _AIR: Vector3 = Vector3(5.802339e-3, 1.3557762e-2, 3.3100006e-2)
const _OZONE: Vector3 = Vector3(6.497166e-4, 1.8809e-3, 8.501668e-5)
const _DUST: float = 4.44e-3
const _DUST_KEPT: float = 0.9 # The share of the light it takes out that the haze scatters.
const _PLANET: float = 6360.0
const _LOWEST_SUN: float = -0.238 # It leaves the sky below this: the end of twilight.
# These three are the same in web_air.gdshaderinc.
const _TOP: float = 60.0
const _SUNLIGHT_SIZE: Vector2i = Vector2i(64, 24)
const _BOUNCE_SIZE: Vector2i = Vector2i(32, 12)
const _FIRST: int = -128 # The haze over the land comes before all see-through things.

var _tables_old: bool = true
var _sunlight: PackedVector3Array = PackedVector3Array() # The first table, for working out the second.
var _sunlight_texture: ImageTexture
var _bounce_texture: ImageTexture
var _sky: Sky
var _sky_material: ShaderMaterial
var _land_haze: MeshInstance3D
var _water_haze: MeshInstance3D
var _sent: Dictionary[StringName, Variant] = {} # What the shaders have, so that the sky is only drawn again after a change.
var _environment: Environment # The one that has this sky now.
var _environment_key: Array = []
var _lit: DirectionalLight3D # The light that has this colour now, and the one it had.
var _lit_was: Color = Color.WHITE


func _ready() -> void:
	_sky_material = ShaderMaterial.new()
	_sky_material.shader = preload("web_sky.gdshader")
	_sky = Sky.new()
	_sky.sky_material = _sky_material
	_sky.radiance_size = Sky.RADIANCE_SIZE_128
	_sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	_land_haze = _make_sheet(preload("web_haze.gdshader"), _FIRST)
	_water_haze = _make_sheet(preload("web_haze_water.gdshader"), water_priority)
	RenderingServer.frame_pre_draw.connect(_update) # After everything has moved.


func _exit_tree() -> void:
	_give_back()


func _make_sheet(shader: Shader, priority: int) -> MeshInstance3D:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.render_priority = priority
	var sheet: MeshInstance3D = MeshInstance3D.new()
	sheet.mesh = quad
	sheet.material_override = material
	sheet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sheet.custom_aabb = AABB(Vector3(-1.0e6, -1.0e6, -1.0e6), Vector3(2.0e6, 2.0e6, 2.0e6)) # Always in view.
	add_child(sheet, false, Node.INTERNAL_MODE_BACK)
	return sheet


func _update() -> void:
	if not is_inside_tree() or not is_visible_in_tree() or sun == null or world_environment == null or world_environment.environment == null:
		_give_back()
		return
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	if _tables_old:
		_make_tables()
	var environment: Environment = camera.environment if camera.environment != null else world_environment.environment
	var to_sun: Vector3 = sun.global_basis.z.normalized()
	var height: float = maxf(snappedf(camera.global_position.y - sea_level, 50.0), 0.0) * 0.001
	var light: Vector3 = Vector3.ZERO
	if sun.is_visible_in_tree() and to_sun.y >= _LOWEST_SUN:
		light = _linear(sunlight) * _SOLAR * sun.light_energy * brightness
	var dust: float = _dust()
	_send(&"sunlight_table", _sunlight_texture)
	_send(&"bounce_table", _bounce_texture)
	_send(&"air_scattering", _AIR * density)
	_send(&"ozone_extinction", _OZONE * density)
	_send(&"dust", Vector2(dust * _DUST_KEPT, dust))
	_send(&"glow_focus", glow_focus)
	_send(&"sun_radius", deg_to_rad(disc_radius))
	_send(&"to_sun", to_sun)
	_send(&"sun_light", light)
	_send(&"air_tint", _linear(tint))
	_send(&"eye_height", height)
	_send(&"sky_steps", sky_steps)
	_send(&"haze_steps", haze_steps)
	_send(&"glow_shadows", glow_shadows)
	_send(&"sea_level", sea_level)
	_send(&"water", water)
	_send(&"water_height", water_height)
	_send(&"screen_tone", _tone(environment))
	_water_haze.visible = water
	_water_haze.material_override.render_priority = water_priority
	if _lit != sun:
		_give_back_light()
		_lit = sun
		_lit_was = sun.light_color
	var left: Color = sunlight * get_sunlight_colour(to_sun, height)
	if not sun.light_color.is_equal_approx(left):
		sun.light_color = left
	_put_sky(environment)


## Sets a shader value everywhere, if it is new. (A shader that has no such value takes no notice.)
func _send(what: StringName, value: Variant) -> void:
	if _sent.has(what) and _sent[what] == value:
		return
	_sent[what] = value
	_sky_material.set_shader_parameter(what, value)
	(_land_haze.material_override as ShaderMaterial).set_shader_parameter(what, value)
	(_water_haze.material_override as ShaderMaterial).set_shader_parameter(what, value)


func _linear(colour: Color) -> Vector3:
	var light: Color = colour.srgb_to_linear()
	return Vector3(light.r, light.g, light.b)


func _dust() -> float:
	return _DUST * maxf(haze, 1e-4) * density


## The tonemapper that Compatibility has already put on the screen texture: see web_haze.gdshaderinc.
func _tone(environment: Environment) -> Vector3:
	match environment.tonemap_mode:
		Environment.TONE_MAPPER_REINHARDT:
			return Vector3(1.0, environment.tonemap_exposure, environment.tonemap_white)
		Environment.TONE_MAPPER_FILMIC:
			return Vector3(2.0, environment.tonemap_exposure, environment.tonemap_white)
	return Vector3(0.0, environment.tonemap_exposure, 1.0)


# ---------------------------------------------------------------- the scene's sky and sunlight

## Only on the RenderingServer, so that the Environment itself is not changed. Sent again when the Environment has sent its own.
func _put_sky(environment: Environment) -> void:
	if _environment != environment:
		_give_back_sky()
		_environment = environment
	var key: Array = [environment.sky, environment.background_mode, environment.sky_rotation]
	if key == _environment_key:
		return
	_environment_key = key
	RenderingServer.environment_set_sky(environment.get_rid(), _sky.get_rid())
	RenderingServer.environment_set_background(environment.get_rid(), RenderingServer.ENV_BG_SKY)
	RenderingServer.environment_set_sky_orientation(environment.get_rid(), Basis.IDENTITY)


func _give_back_sky() -> void:
	if _environment != null:
		RenderingServer.environment_set_sky(_environment.get_rid(), _environment.sky.get_rid() if _environment.sky != null else RID())
		RenderingServer.environment_set_background(_environment.get_rid(), _environment.background_mode as RenderingServer.EnvironmentBG)
		RenderingServer.environment_set_sky_orientation(_environment.get_rid(), Basis.from_euler(_environment.sky_rotation))
	_environment = null
	_environment_key = []


func _give_back_light() -> void:
	if is_instance_valid(_lit):
		_lit.light_color = _lit_was
	_lit = null


func _give_back() -> void:
	_give_back_sky()
	_give_back_light()


# ---------------------------------------------------------------- the air

## The colour sunlight has left after the air, at a height in km: white from straight above, black once the sun has set.
func get_sunlight_colour(to_sun: Vector3, height: float) -> Color:
	var left: Vector3 = _left_to_top(height, to_sun.y, 64) / _left_to_top(height, 1.0, 64) * _disc_shown(height, to_sun.y)
	return Color(left.x, left.y, left.z)


## How much of the sun's disc is above the horizon.
func _disc_shown(height: float, mu: float) -> float:
	var disc: float = deg_to_rad(disc_radius)
	var horizon: float = -sqrt(height * (2.0 * _PLANET + height)) / (_PLANET + height)
	return smoothstep(-disc, disc, mu - horizon)


func _to_top(height: float, mu: float) -> float:
	var along: float = (_PLANET + height) * mu
	return maxf(-along + sqrt(maxf(along * along + (_TOP - height) * (2.0 * _PLANET + _TOP + height), 0.0)), 0.0)


## The share of light that gets from a height to the top of the air.
func _left_to_top(height: float, mu: float, steps: int) -> Vector3:
	var far: float = _to_top(height, mu)
	var air: float = 0.0
	var dust: float = 0.0
	var ozone: float = 0.0
	var from: float = 0.0
	var bend: float = (1.0 - mu * mu) / (2.0 * (_PLANET + height))
	for i: int in steps:
		# Shorter steps low down, where the air is thick.
		var share: float = float(i + 1) / float(steps)
		var to: float = far * share * share
		var t: float = (from + to) * 0.5
		var up: float = maxf(height + t * mu + t * t * bend, 0.0)
		air += exp(-up / 8.0) * (to - from)
		dust += exp(-up / 1.2) * (to - from)
		ozone += clampf(up / 15.0 - 2.0 / 3.0 if up < 25.0 else 8.0 / 3.0 - up / 15.0, 0.0, 1.0) * (to - from)
		from = to
	var taken: Vector3 = (_AIR * air + _OZONE * ozone) * density + Vector3.ONE * _dust() * dust
	return Vector3(exp(-taken.x), exp(-taken.y), exp(-taken.z))


## The two tables of web_air.gdshaderinc. They only change with the air, not with the sun.
func _make_tables() -> void:
	_tables_old = false
	var level_top: float = sqrt(_TOP * (2.0 * _PLANET + _TOP))
	var image: Image = Image.create_empty(_SUNLIGHT_SIZE.x, _SUNLIGHT_SIZE.y, false, Image.FORMAT_RGBAH)
	_sunlight.resize(_SUNLIGHT_SIZE.x * _SUNLIGHT_SIZE.y)
	for y: int in _SUNLIGHT_SIZE.y:
		var level: float = level_top * float(y) / float(_SUNLIGHT_SIZE.y - 1)
		var height: float = minf(sqrt(level * level + _PLANET * _PLANET) - _PLANET, _TOP)
		var shortest: float = _TOP - height
		for x: int in _SUNLIGHT_SIZE.x:
			var far: float = shortest + (level + level_top - shortest) * float(x) / float(_SUNLIGHT_SIZE.x - 1)
			var mu: float = 1.0 if far <= 0.0 else clampf((level_top * level_top - level * level - far * far) / (2.0 * (_PLANET + height) * far), -1.0, 1.0)
			var left: Vector3 = _left_to_top(height, mu, 24)
			_sunlight[y * _SUNLIGHT_SIZE.x + x] = left
			image.set_pixel(x, y, Color(left.x, left.y, left.z))
	_sunlight_texture = ImageTexture.create_from_image(image)
	image = Image.create_empty(_BOUNCE_SIZE.x, _BOUNCE_SIZE.y, false, Image.FORMAT_RGBAH)
	var rays: Array[PackedVector3Array] = []
	var shares: Array[PackedVector3Array] = []
	for y: int in _BOUNCE_SIZE.y + 1:
		rays.append(PackedVector3Array())
		shares.append(_trace_round(y, rays[y]))
	for x: int in _BOUNCE_SIZE.x:
		var mu_s: float = _LOWEST_SUN + (1.0 - _LOWEST_SUN) * pow(float(x) / float(_BOUNCE_SIZE.x - 1), 2.0)
		var light: PackedVector3Array = _bounce(mu_s, rays, shares)
		for y: int in _BOUNCE_SIZE.y:
			image.set_pixel(x, y, Color(light[y].x, light[y].y, light[y].z))
	_bounce_texture = ImageTexture.create_from_image(image)


## Sunlight at a height, from the first table: sunlight_at() in web_air.gdshaderinc.
func _sunlight_at(height: float, mu_s: float) -> Vector3:
	var shown: float = _disc_shown(height, mu_s)
	if shown <= 0.0:
		return Vector3.ZERO
	var level: float = sqrt(height * (2.0 * _PLANET + height))
	var level_top: float = sqrt(_TOP * (2.0 * _PLANET + _TOP))
	var shortest: float = _TOP - height
	var x: float = clampf((_to_top(height, mu_s) - shortest) / (level + level_top - shortest), 0.0, 1.0) * float(_SUNLIGHT_SIZE.x - 1)
	var y: float = clampf(level / level_top, 0.0, 1.0) * float(_SUNLIGHT_SIZE.y - 1)
	var column: int = mini(int(x), _SUNLIGHT_SIZE.x - 2)
	var at: int = mini(int(y), _SUNLIGHT_SIZE.y - 2) * _SUNLIGHT_SIZE.x + column
	var across: float = x - float(column)
	var low: Vector3 = _sunlight[at].lerp(_sunlight[at + 1], across)
	var high: Vector3 = _sunlight[at + _SUNLIGHT_SIZE.x].lerp(_sunlight[at + _SUNLIGHT_SIZE.x + 1], across)
	return low.lerp(high, y - floorf(minf(y, float(_SUNLIGHT_SIZE.y - 2)))) * shown


## The height (km) of a row of the second table. One row more stands for the ground.
func _row_height(row: int) -> float:
	return _TOP * pow(float(row) / float(_BOUNCE_SIZE.y - 1), 2.0) if row < _BOUNCE_SIZE.y else 0.0


## Looks all round from the height of a row. Returns, for each row, the share of its light that arrives here: the average over all views, or
## for the ground, what lands on it. The same rays are kept for sunlight, in pairs: (mu, distance, height, or -1 on the ground), share.
func _trace_round(row: int, rays: PackedVector3Array) -> PackedVector3Array:
	const VIEWS: int = 12
	const STEPS: int = 10
	var on_ground: bool = row == _BOUNCE_SIZE.y
	var height: float = _row_height(row)
	var r: float = _PLANET + height
	var dust: float = _dust()
	var shares: PackedVector3Array = PackedVector3Array()
	shares.resize(_BOUNCE_SIZE.y + 1)
	for i: int in VIEWS:
		var mu: float = (float(i) + 0.5) / float(VIEWS)
		var weight: float = 2.0 * mu / float(VIEWS)
		if not on_ground:
			mu = mu * 2.0 - 1.0
			weight = 1.0 / float(VIEWS)
		var under: float = r * r * mu * mu - height * (2.0 * _PLANET + height)
		var ground: bool = mu < 0.0 and under >= 0.0
		var far: float = maxf(-r * mu - sqrt(under), 0.0) if ground else _to_top(height, mu)
		var left: Vector3 = Vector3.ONE
		var from: float = 0.0
		for step: int in STEPS:
			var part: float = float(step + 1) / float(STEPS)
			var to: float = far * part * part
			var t: float = (from + to) * 0.5
			var up: float = clampf(height + t * mu + t * t * (1.0 - mu * mu) / (2.0 * r), 0.0, _TOP)
			var from_air: Vector3 = _AIR * (density * exp(-up / 8.0))
			var from_dust: float = dust * exp(-up / 1.2)
			var ozone: float = clampf(up / 15.0 - 2.0 / 3.0 if up < 25.0 else 8.0 / 3.0 - up / 15.0, 0.0, 1.0)
			var taken: Vector3 = from_air + Vector3.ONE * from_dust + _OZONE * (density * ozone)
			var through: Vector3 = Vector3(exp(-taken.x * (to - from)), exp(-taken.y * (to - from)), exp(-taken.z * (to - from)))
			var share: Vector3 = left * (from_air + Vector3.ONE * (from_dust * _DUST_KEPT)) * (Vector3.ONE - through) / taken.max(Vector3.ONE * 1e-9) * weight
			var at: float = sqrt(up / _TOP) * float(_BOUNCE_SIZE.y - 1)
			var low: int = mini(int(at), _BOUNCE_SIZE.y - 2)
			shares[low] += share * (float(low + 1) - at)
			shares[low + 1] += share * (at - float(low))
			rays.append(Vector3(mu, t, up))
			rays.append(share)
			left *= through
			from = to
		if ground: # All the light that falls on it comes back: it is white, as in SunshineAtmosphere.
			shares[_BOUNCE_SIZE.y] += left * weight
			rays.append(Vector3(mu, far, -1.0))
			rays.append(left * weight)
	return shares


## Light that has bounced at least once, for each row, taken to come from all sides alike: sunlight after one bounce, and then what that lights
## in turn: 8 bounces in all, as in SunshineAtmosphere.
func _bounce(mu_s: float, rays: Array[PackedVector3Array], shares: Array[PackedVector3Array]) -> PackedVector3Array:
	const MORE: int = 6 # (The first is not in here, and the last is made in the shader.)
	var rows: int = _BOUNCE_SIZE.y + 1
	var first: PackedVector3Array = PackedVector3Array()
	var sun_flat: float = sqrt(maxf(1.0 - mu_s * mu_s, 0.0))
	for row: int in rows:
		var r: float = _PLANET + _row_height(row)
		var light: Vector3 = Vector3.ZERO
		for i: int in range(0, rays[row].size(), 2):
			var ray: Vector3 = rays[row][i]
			# Towards the sun and away from it, which matters at dusk.
			for side: float in ([-0.7, 0.7] as Array[float]):
				var along: float = r * mu_s + ray.y * (ray.x * mu_s + sqrt(1.0 - ray.x * ray.x) * sun_flat * side)
				if ray.z < 0.0:
					light += rays[row][i + 1] * _sunlight_at(0.0, along / _PLANET) * (maxf(along / _PLANET, 0.0) / PI * 0.5)
				else:
					light += rays[row][i + 1] * _sunlight_at(ray.z, along / (_PLANET + ray.z)) / (8.0 * PI)
		first.append(light)
	var total: PackedVector3Array = first.duplicate()
	for order: int in MORE:
		var next: PackedVector3Array = first.duplicate()
		for row: int in rows:
			for other: int in rows:
				next[row] += shares[row][other] * total[other]
		total = next
	return total
