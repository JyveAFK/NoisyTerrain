@tool
class_name SunshineAtmosphere
extends CompositorEffect

## A physically based sky, sun and distance haze, with nothing else to set up.
##
## Add it to the Compositor of a [WorldEnvironment] (or a [Camera3D]) in a scene with a
## [DirectionalLight3D], and rotate the light to change the time of day. It needs the Forward+
## renderer. With several directional lights, put the sun in the [code]atmosphere_sun[/code] group;
## otherwise the brightest is used.
## [br][br]
## The sky is Eric Bruneton's Precomputed Atmospheric Scattering, taken from the SunshineSDF clouds.
## All the shaders are in SunshineAtmosphere.glsl, which must stay next to this script.

const SUN_GROUP: StringName = &"atmosphere_sun"
const BUFFERS_CONTEXT: StringName = &"SunshineAtmosphere"
## The versions in SunshineAtmosphere.glsl, in the order of the PASS constants.
const PASS_NAMES: Array[StringName] = [&"transmittance", &"direct_irradiance", &"single_scattering", &"scattering_density",
	&"indirect_irradiance", &"multiple_scattering", &"panorama", &"composite", &"composite_msaa"]
enum { PASS_TRANSMITTANCE, PASS_DIRECT_IRRADIANCE, PASS_SINGLE_SCATTERING, PASS_SCATTERING_DENSITY,
	PASS_INDIRECT_IRRADIANCE, PASS_MULTIPLE_SCATTERING, PASS_PANORAMA, PASS_COMPOSITE, PASS_COMPOSITE_MSAA }

## Lookup texture sizes, as in SunshineAtmosphere.glsl.
const TRANSMITTANCE_SIZE: Vector3i = Vector3i(256, 64, 1)
const SCATTERING_SIZE: Vector3i = Vector3i(256, 128, 32)
const IRRADIANCE_SIZE: Vector3i = Vector3i(64, 16, 1)
const PANORAMA_SIZE: Vector3i = Vector3i(256, 128, 1)
const ATMOSPHERE_BYTES: int = 112
const VIEW_BYTES: int = 288

## Earth's air for light of 680, 550 and 440 nm, from Bruneton's demo: the sun's light, and how much
## the air scatters and the ozone absorbs per metre where they are densest.
const SOLAR_IRRADIANCE: Vector3 = Vector3(1.474, 1.8504, 1.91198)
const RAYLEIGH_SCATTERING: Vector3 = Vector3(5.802339e-6, 1.3557762e-5, 3.3100006e-5)
const OZONE_EXTINCTION: Vector3 = Vector3(6.497166e-7, 1.8809e-6, 8.501668e-8)
## Heights (m) over which the air and the haze thin to 1/e, and of the top of the atmosphere.
const RAYLEIGH_HEIGHT: float = 8000.0
const MIE_HEIGHT: float = 1200.0
const ATMOSPHERE_HEIGHT: float = 60000.0
## How much of the light it takes out the haze scatters; it absorbs the rest.
const MIE_ALBEDO: float = 0.9
## How many times light bounces in the air.
const SCATTERING_ORDERS: int = 8
## The sun leaves the sky below this cosine to the vertical: the end of twilight, 102 degrees, with a
## margin for places far enough away for the vertical to have tilted.
const SUN_MIN_MU: float = -0.238

## Blends the composite pass's result into multisampled colour, each sample taking its own surface's.
## Drawn twice: multiplying the scene, then adding to it.
const MSAA_VERTEX: String = "#version 450
void main() {
	gl_Position = vec4(vec2(float((gl_VertexIndex << 1) & 2), float(gl_VertexIndex & 2)) * 2.0 - 1.0, 0.0, 1.0);
}"
const MSAA_FRAGMENT: String = "#version 450
layout(set = 0, binding = 0) uniform usampler2D near_texture;
layout(set = 0, binding = 1) uniform usampler2D far_texture;
layout(constant_id = 0) const bool ADD = false;
layout(location = 0) out vec4 frag_color;
void main() {
	ivec2 pixel = ivec2(gl_FragCoord.xy);
	uvec4 packed = texelFetch(near_texture, pixel, 0);
	if (((packed.w >> uint(gl_SampleID)) & 1u) != 0u) {
		packed = texelFetch(far_texture, pixel, 0);
	}
	frag_color = ADD ? vec4(unpackHalf2x16(packed.y).y, unpackHalf2x16(packed.z), 0.0)
			: vec4(unpackHalf2x16(packed.x), unpackHalf2x16(packed.y).x, 1.0);
}"
## Shows the panorama as Godot's sky. Godot only filters a sky again when a parameter changes: refresh.
const SKY_SHADER: String = "shader_type sky;
render_mode disable_fog;
uniform sampler2D panorama : filter_linear, repeat_enable, hint_default_black;
uniform float refresh;
void sky() {
	COLOR = texture(panorama, SKY_COORDS).rgb;
}"

@export_group("Air")
## How thick the air is. 1 is Earth's; more makes distances look bigger and sunsets redder.
@export_range(0.01, 10.0, 0.01, "or_greater") var fltDensity: float = 3.0:
	set(value):
		fltDensity = value
		bolTablesDirty = true
## How hazy the air is, 1 being a clear day.
@export_range(0.0, 20.0, 0.01, "or_greater") var fltHaze: float = 1.0:
	set(value):
		fltHaze = value
		bolTablesDirty = true
## How tightly the haze's glow gathers around the sun.
@export_range(0.0, 0.99, 0.01) var fltGlowFocus: float = 0.93:
	set(value):
		fltGlowFocus = value
		bolTablesDirty = true
## Keeps the glow out of air in the scene's shadow, so a hill hiding the sun has no halo. Only what's
## on screen gives shadow.
@export var bolGlowShadows: bool = true
## Multiplies the light of the sky and haze, but not the sun's.
@export_color_no_alpha var colTint: Color = Color.WHITE
## Scales the sky, sun disc and haze together. The light's own energy scales them too.
@export_range(0.0, 10.0, 0.01, "or_greater") var fltBrightness: float = 1.0

@export_group("Sun")
## The sun disc's radius. The real sun's is 0.27 degrees.
@export_range(0.05, 5.0, 0.01, "suffix:°") var fltSunRadius: float = 0.9:
	set(value):
		fltSunRadius = value
		bolTablesDirty = true
## Sets the light's colour from the air its light comes through: red at sunset, black once it has set.
## This replaces the light's own colour, so set colSunlight instead. Off leaves the light alone.
@export var bolColorSunlight: bool = true
## The sunlight's colour before it goes through the air, while bolColorSunlight is on.
@export_color_no_alpha var colSunlight: Color = Color.WHITE

@export_group("World")
## World Y of sea level.
@export var fltGroundHeight: float = 0.0
@export_range(100.0, 100000.0, 1.0, "or_greater", "suffix:km") var fltPlanetRadius: float = 6360.0:
	set(value):
		fltPlanetRadius = value
		bolTablesDirty = true
## Uses this sky as the environment's while it runs, so reflections and ambient light match it.
@export var bolReplaceSky: bool = true
## The ground below the horizon in that sky. It isn't drawn on screen.
@export var colGround: Color = Color(0.1875, 0.176, 0.13)

# Render thread.
var rdDevice: RenderingDevice
var arrShaders: Array[RID] = []
var arrPipelines: Array[RID] = []
var ridAtmosphereBuffer: RID
var ridViewBuffer: RID
var ridTransmittance: RID
var ridScattering: RID
var ridIrradiance: RID
var ridPanorama: RID
var ridNearest: RID
var ridLinear: RID
var ridMsaaShader: RID
var dicMsaaPipelines: Dictionary = {}
var bolTablesDirty: bool = true
var pbaView: PackedByteArray = PackedByteArray()
var vc3SunDirection: Vector3 = Vector3.UP
var vc3SunLight: Vector3 = Vector3.ZERO
var fltPanoramaHeight: float = 0.0
var arrPanoramaKey: Array = []
var vc3PanoramaSun: Vector3 = Vector3.ZERO
var intLastRendered: int = -100

# Main thread.
var nodSun: DirectionalLight3D
var intSearchCountdown: int = 0
var arrSentSun: Array = []
var nodColoredSun: DirectionalLight3D
var arrColoredKey: Array = []
var colLeft: Color = Color.WHITE
var resEnvironment: Environment
var arrSkyKey: Array = []
var resSky: Sky
var resSkyMaterial: ShaderMaterial
var resSkyTexture: Texture2DRD
var bolPanoramaReady: bool = false


func _init() -> void:
	effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	RenderingServer.call_on_render_thread(_create_resources)
	RenderingServer.frame_pre_draw.connect(_on_frame_pre_draw)


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	# Its own functions can't be called any more, so this repeats _restore_sunlight() and _restore_sky().
	if is_instance_valid(nodColoredSun):
		nodColoredSun.light_color = colSunlight
	if resEnvironment != null:
		RenderingServer.environment_set_sky(resEnvironment.get_rid(), resEnvironment.sky.get_rid() if resEnvironment.sky else RID())
		RenderingServer.environment_set_background(resEnvironment.get_rid(), resEnvironment.background_mode as RenderingServer.EnvironmentBG)
		RenderingServer.environment_set_sky_orientation(resEnvironment.get_rid(), Basis.from_euler(resEnvironment.sky_rotation))
	if resSkyTexture != null:
		resSkyTexture.texture_rd_rid = RID()
	if rdDevice == null:
		return
	# Pipelines and uniform sets go with these.
	var arrOwned: Array[RID] = [ridAtmosphereBuffer, ridViewBuffer, ridTransmittance, ridScattering, ridIrradiance,
		ridPanorama, ridNearest, ridLinear, ridMsaaShader]
	arrOwned.append_array(arrShaders)
	for ridOwned: RID in arrOwned:
		if ridOwned.is_valid():
			rdDevice.free_rid(ridOwned)


#region Main thread: the scene's sun and sky

func _on_frame_pre_draw() -> void:
	# Stops when it's disabled, or no longer drawn (e.g. taken off its compositor).
	var bolActive: bool = enabled && Engine.get_frames_drawn() - intLastRendered <= 3
	if enabled:
		nodSun = _find_sun()
		_send_sun()
	if bolActive && bolColorSunlight && nodSun != null:
		_color_sunlight()
	else:
		_restore_sunlight()
	if bolActive && bolReplaceSky && bolPanoramaReady && nodSun != null:
		_replace_sky(nodSun.get_world_3d().environment)
	else:
		_restore_sky()


func _find_sun() -> DirectionalLight3D:
	var objTree: SceneTree = Engine.get_main_loop() as SceneTree
	if objTree == null:
		return null
	var nodGrouped: DirectionalLight3D = objTree.get_first_node_in_group(SUN_GROUP) as DirectionalLight3D
	if nodGrouped != null:
		return nodGrouped
	if is_instance_valid(nodSun) && nodSun.is_inside_tree() && nodSun.is_visible_in_tree():
		return nodSun
	# Searching a big scene is slow, so not every frame.
	intSearchCountdown -= 1
	if intSearchCountdown > 0:
		return null
	intSearchCountdown = 30
	# In the editor, only the scene being edited: the editor has lights of its own.
	var nodRoot: Node = objTree.edited_scene_root if Engine.is_editor_hint() else objTree.root
	if nodRoot == null:
		return null
	var arrLights: Array[Node] = nodRoot.find_children("*", "DirectionalLight3D", true, false)
	if nodRoot is DirectionalLight3D:
		arrLights.append(nodRoot)
	var nodBrightest: DirectionalLight3D = null
	for nodFound: Node in arrLights:
		var nodLight: DirectionalLight3D = nodFound as DirectionalLight3D
		if nodLight.is_visible_in_tree() && (nodBrightest == null || nodLight.light_energy > nodBrightest.light_energy):
			nodBrightest = nodLight
	return nodBrightest


## Tells the render thread about the sun, when it has changed.
func _send_sun() -> void:
	var vc3Direction: Vector3 = Vector3.UP
	var vc3Light: Vector3 = Vector3.ZERO
	var fltHeight: float = fltGroundHeight
	if nodSun != null:
		vc3Direction = nodSun.global_basis.z.normalized()
		if nodSun.is_visible_in_tree() && vc3Direction.y >= SUN_MIN_MU:
			var colLight: Color = (colSunlight if bolColorSunlight else nodSun.light_color).srgb_to_linear() * nodSun.light_energy
			vc3Light = Vector3(colLight.r, colLight.g, colLight.b)
		fltHeight = _camera_height()
	var arrSun: Array = [vc3Direction, vc3Light, fltHeight]
	if arrSun != arrSentSun:
		arrSentSun = arrSun
		RenderingServer.call_on_render_thread(_set_sun.bind(vc3Direction, vc3Light, fltHeight))


## The camera's world Y in 50 m steps, so that the sky isn't drawn again for every small move.
func _camera_height() -> float:
	var nodCamera: Camera3D = nodSun.get_viewport().get_camera_3d()
	return snappedf(nodCamera.global_position.y, 50.0) if nodCamera != null else fltGroundHeight


func _color_sunlight() -> void:
	if nodColoredSun != nodSun:
		_restore_sunlight()
		nodColoredSun = nodSun
	var arrKey: Array = [colSunlight, nodSun.global_basis.z, _camera_height(), fltDensity, fltHaze, fltSunRadius, fltPlanetRadius, fltGroundHeight]
	if arrKey != arrColoredKey:
		arrColoredKey = arrKey
		colLeft = colSunlight * get_sunlight_color(nodSun.global_basis.z, _camera_height())
	if !nodSun.light_color.is_equal_approx(colLeft):
		nodSun.light_color = colLeft


func _restore_sunlight() -> void:
	if is_instance_valid(nodColoredSun):
		nodColoredSun.light_color = colSunlight
	nodColoredSun = null
	arrColoredKey = []


## Only on the RenderingServer, so the scene isn't changed. Sent again when the Environment has sent its own settings.
func _replace_sky(resWorldEnvironment: Environment) -> void:
	if resEnvironment != resWorldEnvironment:
		_restore_sky()
	if resWorldEnvironment == null:
		return
	if resSky == null:
		var resShader: Shader = Shader.new()
		resShader.code = SKY_SHADER
		resSkyTexture = Texture2DRD.new()
		resSkyTexture.texture_rd_rid = ridPanorama
		resSkyMaterial = ShaderMaterial.new()
		resSkyMaterial.shader = resShader
		resSkyMaterial.set_shader_parameter(&"panorama", resSkyTexture)
		resSky = Sky.new()
		resSky.sky_material = resSkyMaterial
		resSky.radiance_size = Sky.RADIANCE_SIZE_128
		# Filtered over a few frames instead of all at once.
		resSky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	resEnvironment = resWorldEnvironment
	var arrKey: Array = [resEnvironment.sky, resEnvironment.background_mode, resEnvironment.sky_rotation]
	if arrKey == arrSkyKey:
		return
	arrSkyKey = arrKey
	RenderingServer.environment_set_sky(resEnvironment.get_rid(), resSky.get_rid())
	RenderingServer.environment_set_background(resEnvironment.get_rid(), RenderingServer.ENV_BG_SKY)
	RenderingServer.environment_set_sky_orientation(resEnvironment.get_rid(), Basis.IDENTITY)


func _restore_sky() -> void:
	if resEnvironment != null:
		RenderingServer.environment_set_sky(resEnvironment.get_rid(), resEnvironment.sky.get_rid() if resEnvironment.sky else RID())
		RenderingServer.environment_set_background(resEnvironment.get_rid(), resEnvironment.background_mode as RenderingServer.EnvironmentBG)
		RenderingServer.environment_set_sky_orientation(resEnvironment.get_rid(), Basis.from_euler(resEnvironment.sky_rotation))
	resEnvironment = null
	arrSkyKey = []


func _on_panorama_drawn(intFrame: int) -> void:
	bolPanoramaReady = true
	if resSkyMaterial != null:
		resSkyMaterial.set_shader_parameter(&"refresh", float(intFrame % 4096))


## The colour sunlight from vc3Direction has left after the air, at world height fltHeight: white from
## straight above, black once the sun has set.
func get_sunlight_color(vc3Direction: Vector3, fltHeight: float) -> Color:
	var fltBottom: float = fltPlanetRadius * 1000.0
	var fltRadius: float = clampf(fltBottom + fltHeight - fltGroundHeight, fltBottom, fltBottom + ATMOSPHERE_HEIGHT)
	var fltMu: float = vc3Direction.normalized().y
	var vc3Left: Vector3 = _transmittance_to_top(fltRadius, fltMu) / _transmittance_to_top(fltRadius, 1.0)
	# How much of the disc is above the horizon.
	var fltSinHorizon: float = fltBottom / fltRadius
	var fltCosHorizon: float = -sqrt(maxf(1.0 - fltSinHorizon * fltSinHorizon, 0.0))
	var fltDisc: float = fltSinHorizon * deg_to_rad(fltSunRadius)
	vc3Left *= smoothstep(-fltDisc, fltDisc, fltMu - fltCosHorizon)
	return Color(vc3Left.x, vc3Left.y, vc3Left.z)


func _transmittance_to_top(fltRadius: float, fltMu: float) -> Vector3:
	const STEPS: int = 64
	var fltBottom: float = fltPlanetRadius * 1000.0
	var fltTop: float = fltBottom + ATMOSPHERE_HEIGHT
	var fltDistance: float = -fltRadius * fltMu + sqrt(maxf(fltRadius * fltRadius * (fltMu * fltMu - 1.0) + fltTop * fltTop, 0.0))
	var vc3Depth: Vector3 = Vector3.ZERO
	for intStep: int in STEPS + 1:
		var fltAlong: float = fltDistance * intStep / STEPS
		var fltAltitude: float = sqrt(fltAlong * fltAlong + 2.0 * fltRadius * fltMu * fltAlong + fltRadius * fltRadius) - fltBottom
		var fltOzone: float = clampf(fltAltitude / 15000.0 - 2.0 / 3.0 if fltAltitude < 25000.0 else 8.0 / 3.0 - fltAltitude / 15000.0, 0.0, 1.0)
		var vc3Extinction: Vector3 = RAYLEIGH_SCATTERING * exp(-fltAltitude / RAYLEIGH_HEIGHT) \
			+ Vector3.ONE * _mie_extinction() * exp(-fltAltitude / MIE_HEIGHT) + OZONE_EXTINCTION * fltOzone
		vc3Depth += vc3Extinction * (0.5 if intStep == 0 || intStep == STEPS else 1.0)
	vc3Depth *= fltDistance / STEPS * fltDensity
	return Vector3(exp(-vc3Depth.x), exp(-vc3Depth.y), exp(-vc3Depth.z))


## How much light the haze takes out per metre at the ground: Bruneton's clear day, times fltHaze. Never
## quite 0, as the shader divides by it.
func _mie_extinction() -> float:
	return 5.328e-3 / MIE_HEIGHT * maxf(fltHaze, 1e-4)

#endregion

#region Render thread

func _create_resources() -> void:
	rdDevice = RenderingServer.get_rendering_device()
	if rdDevice == null:
		push_error("SunshineAtmosphere needs the Forward+ renderer.")
		return
	var strPath: String = (get_script() as Script).resource_path.get_base_dir().path_join("SunshineAtmosphere.glsl")
	var resShaderFile: RDShaderFile = load(strPath) as RDShaderFile
	if resShaderFile == null:
		push_error("SunshineAtmosphere could not load %s." % strPath)
		return
	for strPass: StringName in PASS_NAMES:
		var resSpirv: RDShaderSPIRV = resShaderFile.get_spirv(strPass)
		if !resSpirv.compile_error_compute.is_empty():
			push_error("SunshineAtmosphere.glsl %s: %s" % [strPass, resSpirv.compile_error_compute])
			return
		var ridShader: RID = rdDevice.shader_create_from_spirv(resSpirv)
		arrShaders.append(ridShader)
		arrPipelines.append(rdDevice.compute_pipeline_create(ridShader))
	ridAtmosphereBuffer = rdDevice.uniform_buffer_create(ATMOSPHERE_BYTES)
	ridViewBuffer = rdDevice.uniform_buffer_create(VIEW_BYTES)
	pbaView.resize(VIEW_BYTES)
	ridTransmittance = _create_texture(TRANSMITTANCE_SIZE, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	ridScattering = _create_texture(SCATTERING_SIZE, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	ridIrradiance = _create_texture(IRRADIANCE_SIZE, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	ridPanorama = _create_texture(PANORAMA_SIZE, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	var objSampler: RDSamplerState = RDSamplerState.new()
	ridNearest = rdDevice.sampler_create(objSampler)
	objSampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	objSampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ridLinear = rdDevice.sampler_create(objSampler)


func _set_sun(vc3Direction: Vector3, vc3Light: Vector3, fltHeight: float) -> void:
	vc3SunDirection = vc3Direction
	vc3SunLight = vc3Light
	fltPanoramaHeight = fltHeight


func _render_callback(_effect_callback_type: int, render_data: RenderData) -> void:
	if arrPipelines.size() != PASS_NAMES.size() || !ridLinear.is_valid():
		return
	var objBuffers: RenderSceneBuffersRD = render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var objScene: RenderSceneData = render_data.get_render_scene_data()
	if objBuffers == null || objScene == null:
		return
	var vc2Size: Vector2i = objBuffers.get_internal_size()
	if vc2Size.x == 0 || vc2Size.y == 0:
		return
	intLastRendered = Engine.get_frames_drawn()
	if bolTablesDirty:
		bolTablesDirty = false
		_build_tables()
		arrPanoramaKey = []
	var trnCamera: Transform3D = objScene.get_cam_transform()
	_draw_panorama(trnCamera)

	var bolMsaa: bool = objBuffers.get_msaa_3d() != RenderingServer.VIEWPORT_MSAA_DISABLED
	var intViews: int = objBuffers.get_view_count()
	if bolMsaa:
		_ensure_msaa_textures(objBuffers, vc2Size, intViews)
	for intView: int in intViews:
		var vc3Eye: Vector3 = objScene.get_view_eye_offset(intView) if intViews > 1 else Vector3.ZERO
		_encode_view(objScene.get_view_projection(intView), trnCamera, vc3Eye, vc2Size)
		var arrUniforms: Array[RDUniform] = _view_uniforms()
		arrUniforms.append(_texture(5, objBuffers.get_depth_layer(intView, bolMsaa), ridNearest))
		if bolMsaa:
			var ridNear: RID = objBuffers.get_texture_slice(BUFFERS_CONTEXT, &"near", intView, 0, 1, 1)
			var ridFar: RID = objBuffers.get_texture_slice(BUFFERS_CONTEXT, &"far", intView, 0, 1, 1)
			arrUniforms.append(_image(6, ridNear))
			arrUniforms.append(_image(7, ridFar))
			_dispatch(PASS_COMPOSITE_MSAA, arrUniforms, Vector3i(vc2Size.x, vc2Size.y, 1))
			_blend_msaa(objBuffers.get_color_layer(intView, true), ridNear, ridFar)
		else:
			arrUniforms.append(_image(6, objBuffers.get_color_layer(intView)))
			_dispatch(PASS_COMPOSITE, arrUniforms, Vector3i(vc2Size.x, vc2Size.y, 1))


## Fills the lookup textures: Bruneton's precomputation, one more bounce of light at a time.
func _build_tables() -> void:
	_encode_atmosphere()
	var ridDeltaIrradiance: RID = _create_texture(IRRADIANCE_SIZE, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	# Holds the air's single scattering, then each bounce's: the first is only needed for the second bounce.
	var ridDelta: RID = _create_texture(SCATTERING_SIZE, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	var ridDeltaMie: RID = _create_texture(SCATTERING_SIZE, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	var ridDensity: RID = _create_texture(SCATTERING_SIZE, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	var objAtmosphere: RDUniform = _buffer(0, ridAtmosphereBuffer)
	var objTransmittance: RDUniform = _texture(1, ridTransmittance, ridLinear)
	_dispatch(PASS_TRANSMITTANCE, [objAtmosphere, _image(1, ridTransmittance)], TRANSMITTANCE_SIZE)
	_dispatch(PASS_DIRECT_IRRADIANCE, [objAtmosphere, objTransmittance, _image(5, ridDeltaIrradiance), _image(6, ridIrradiance)], IRRADIANCE_SIZE)
	_dispatch(PASS_SINGLE_SCATTERING, [objAtmosphere, objTransmittance, _image(2, ridDelta), _image(3, ridDeltaMie), _image(4, ridScattering)], SCATTERING_SIZE)
	for intOrder: int in range(2, SCATTERING_ORDERS + 1):
		var arrPrevious: Array[RDUniform] = [objAtmosphere, objTransmittance, _texture(2, ridDelta, ridLinear),
			_texture(3, ridDeltaMie, ridLinear), _texture(4, ridDelta, ridLinear)]
		_dispatch(PASS_SCATTERING_DENSITY, arrPrevious + ([_texture(5, ridDeltaIrradiance, ridLinear), _image(6, ridDensity)] as Array[RDUniform]),
			SCATTERING_SIZE, intOrder)
		_dispatch(PASS_INDIRECT_IRRADIANCE, arrPrevious + ([_image(5, ridDeltaIrradiance), _image(6, ridIrradiance)] as Array[RDUniform]),
			IRRADIANCE_SIZE, intOrder - 1)
		_dispatch(PASS_MULTIPLE_SCATTERING, [objAtmosphere, objTransmittance, _texture(2, ridDensity, ridLinear),
			_image(3, ridDelta), _image(4, ridScattering)], SCATTERING_SIZE)
	for ridTemporary: RID in [ridDeltaIrradiance, ridDelta, ridDeltaMie, ridDensity]:
		rdDevice.free_rid(ridTemporary)


## Draws the sky for reflections and ambient light, when it has changed enough to see.
func _draw_panorama(trnCamera: Transform3D) -> void:
	if !bolReplaceSky:
		return
	var arrKey: Array = [vc3SunLight, fltPanoramaHeight, colTint, fltBrightness, colGround, fltGroundHeight]
	if arrKey == arrPanoramaKey && vc3SunDirection.distance_to(vc3PanoramaSun) < deg_to_rad(0.2):
		return
	arrPanoramaKey = arrKey
	vc3PanoramaSun = vc3SunDirection
	var trnPanorama: Transform3D = Transform3D(Basis.IDENTITY, Vector3(trnCamera.origin.x, fltPanoramaHeight, trnCamera.origin.z))
	_encode_view(Projection.IDENTITY, trnPanorama, Vector3.ZERO, Vector2i.ONE)
	_dispatch(PASS_PANORAMA, _view_uniforms() + ([_image(6, ridPanorama)] as Array[RDUniform]), PANORAMA_SIZE)
	_on_panorama_drawn.call_deferred(Engine.get_frames_drawn())


## The Atmosphere block in SunshineAtmosphere.glsl. Lengths in km.
func _encode_atmosphere() -> void:
	var fltPerKm: float = 1000.0 * fltDensity
	var vc3Mie: Vector3 = Vector3.ONE * _mie_extinction() * fltPerKm
	var pbaAtmosphere: PackedByteArray = PackedByteArray()
	pbaAtmosphere.resize(ATMOSPHERE_BYTES)
	_encode_vec4(pbaAtmosphere, 0, SOLAR_IRRADIANCE, deg_to_rad(fltSunRadius))
	_encode_vec4(pbaAtmosphere, 16, RAYLEIGH_SCATTERING * fltPerKm, fltPlanetRadius)
	_encode_vec4(pbaAtmosphere, 32, vc3Mie * MIE_ALBEDO, fltPlanetRadius + ATMOSPHERE_HEIGHT / 1000.0)
	_encode_vec4(pbaAtmosphere, 48, vc3Mie, fltGlowFocus)
	_encode_vec4(pbaAtmosphere, 64, OZONE_EXTINCTION * fltPerKm, cos(deg_to_rad(102.0)))
	_encode_vec4(pbaAtmosphere, 80, Vector3.ONE, RAYLEIGH_HEIGHT / 1000.0)
	pbaAtmosphere.encode_float(96, MIE_HEIGHT / 1000.0)
	rdDevice.buffer_update(ridAtmosphereBuffer, 0, ATMOSPHERE_BYTES, pbaAtmosphere)


## The View block in SunshineAtmosphere.glsl.
func _encode_view(prjView: Projection, trnCamera: Transform3D, vc3Eye: Vector3, vc2Size: Vector2i) -> void:
	_encode_mat4(pbaView, 0, prjView)
	_encode_mat4(pbaView, 64, prjView.inverse())
	_encode_mat4(pbaView, 128, Projection(trnCamera))
	_encode_vec4(pbaView, 192, vc3SunDirection, fltBrightness)
	_encode_vec4(pbaView, 208, vc3SunLight, fltGroundHeight)
	var colLinearTint: Color = colTint.srgb_to_linear()
	_encode_vec4(pbaView, 224, Vector3(colLinearTint.r, colLinearTint.g, colLinearTint.b), 0.0)
	pbaView.encode_s32(236, int(bolGlowShadows))
	var colLinearGround: Color = colGround.srgb_to_linear()
	_encode_vec4(pbaView, 240, Vector3(colLinearGround.r, colLinearGround.g, colLinearGround.b), 0.0)
	_encode_vec4(pbaView, 256, vc3Eye, 0.0)
	pbaView.encode_s32(272, vc2Size.x)
	pbaView.encode_s32(276, vc2Size.y)
	rdDevice.buffer_update(ridViewBuffer, 0, VIEW_BYTES, pbaView)


func _encode_vec4(pbaTarget: PackedByteArray, intOffset: int, vc3Value: Vector3, fltW: float) -> void:
	pbaTarget.encode_float(intOffset, vc3Value.x)
	pbaTarget.encode_float(intOffset + 4, vc3Value.y)
	pbaTarget.encode_float(intOffset + 8, vc3Value.z)
	pbaTarget.encode_float(intOffset + 12, fltW)


func _encode_mat4(pbaTarget: PackedByteArray, intOffset: int, prjValue: Projection) -> void:
	for intColumn: int in 4:
		var vc4Column: Vector4 = prjValue[intColumn]
		_encode_vec4(pbaTarget, intOffset + intColumn * 16, Vector3(vc4Column.x, vc4Column.y, vc4Column.z), vc4Column.w)


## The bindings the panorama and composite passes share.
func _view_uniforms() -> Array[RDUniform]:
	return [_buffer(0, ridAtmosphereBuffer), _texture(1, ridTransmittance, ridLinear), _texture(2, ridScattering, ridLinear),
		_texture(3, ridIrradiance, ridLinear), _buffer(4, ridViewBuffer)]


func _dispatch(intPass: int, arrUniforms: Array[RDUniform], vc3Size: Vector3i, intOrder: int = 0) -> void:
	var intList: int = rdDevice.compute_list_begin()
	rdDevice.compute_list_bind_compute_pipeline(intList, arrPipelines[intPass])
	rdDevice.compute_list_bind_uniform_set(intList, UniformSetCacheRD.get_cache(arrShaders[intPass], 0, arrUniforms), 0)
	if intOrder > 0:
		var pbaPush: PackedByteArray = PackedInt32Array([intOrder, 0, 0, 0]).to_byte_array()
		rdDevice.compute_list_set_push_constant(intList, pbaPush, pbaPush.size())
	rdDevice.compute_list_dispatch(intList, ceili(vc3Size.x / 8.0), ceili(vc3Size.y / 8.0), vc3Size.z)
	rdDevice.compute_list_end()


func _create_texture(vc3Size: Vector3i, intFormat: RenderingDevice.DataFormat) -> RID:
	var objFormat: RDTextureFormat = RDTextureFormat.new()
	objFormat.texture_type = RenderingDevice.TEXTURE_TYPE_2D if vc3Size.z == 1 else RenderingDevice.TEXTURE_TYPE_3D
	objFormat.width = vc3Size.x
	objFormat.height = vc3Size.y
	objFormat.depth = vc3Size.z
	objFormat.format = intFormat
	objFormat.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return rdDevice.texture_create(objFormat, RDTextureView.new())


func _buffer(intBinding: int, ridBuffer: RID) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, intBinding, [ridBuffer])


func _texture(intBinding: int, ridTexture: RID, ridSampler: RID) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, intBinding, [ridSampler, ridTexture])


func _image(intBinding: int, ridTexture: RID) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, intBinding, [ridTexture])


func _uniform(intType: RenderingDevice.UniformType, intBinding: int, arrIds: Array[RID]) -> RDUniform:
	var objUniform: RDUniform = RDUniform.new()
	objUniform.uniform_type = intType
	objUniform.binding = intBinding
	for ridId: RID in arrIds:
		objUniform.add_id(ridId)
	return objUniform


func _ensure_msaa_textures(objBuffers: RenderSceneBuffersRD, vc2Size: Vector2i, intViews: int) -> void:
	if objBuffers.has_texture(BUFFERS_CONTEXT, &"near"):
		if objBuffers.get_texture_slice_size(BUFFERS_CONTEXT, &"near", 0) == vc2Size:
			return
		objBuffers.clear_context(BUFFERS_CONTEXT)
	for strName: StringName in [&"near", &"far"]:
		objBuffers.create_texture(BUFFERS_CONTEXT, strName, RenderingDevice.DATA_FORMAT_R32G32B32A32_UINT,
			RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT,
			RenderingDevice.TEXTURE_SAMPLES_1, vc2Size, intViews, 1, true, false)


func _blend_msaa(ridColor: RID, ridNear: RID, ridFar: RID) -> void:
	if !ridMsaaShader.is_valid():
		var objSource: RDShaderSource = RDShaderSource.new()
		objSource.source_vertex = MSAA_VERTEX
		objSource.source_fragment = MSAA_FRAGMENT
		ridMsaaShader = rdDevice.shader_create_from_spirv(rdDevice.shader_compile_spirv_from_source(objSource))
	var ridFramebuffer: RID = FramebufferCacheRD.get_cache_multipass([ridColor], [], 1)
	var intFormat: int = rdDevice.framebuffer_get_format(ridFramebuffer)
	if !dicMsaaPipelines.has(intFormat):
		var intSamples: RenderingDevice.TextureSamples = rdDevice.texture_get_format(ridColor).samples
		dicMsaaPipelines[intFormat] = [_create_msaa_pipeline(intFormat, intSamples, false), _create_msaa_pipeline(intFormat, intSamples, true)]
	var ridSet: RID = UniformSetCacheRD.get_cache(ridMsaaShader, 0, [_texture(0, ridNear, ridNearest), _texture(1, ridFar, ridNearest)])
	var intList: int = rdDevice.draw_list_begin(ridFramebuffer, RenderingDevice.DRAW_DEFAULT_ALL)
	for ridPipeline: RID in dicMsaaPipelines[intFormat]:
		rdDevice.draw_list_bind_render_pipeline(intList, ridPipeline)
		rdDevice.draw_list_bind_uniform_set(intList, ridSet, 0)
		rdDevice.draw_list_draw(intList, false, 1, 3)
	rdDevice.draw_list_end()


func _create_msaa_pipeline(intFormat: int, intSamples: RenderingDevice.TextureSamples, bolAdd: bool) -> RID:
	var objConstant: RDPipelineSpecializationConstant = RDPipelineSpecializationConstant.new()
	objConstant.constant_id = 0
	objConstant.value = bolAdd
	var objMultisample: RDPipelineMultisampleState = RDPipelineMultisampleState.new()
	objMultisample.sample_count = intSamples
	# The scene's colour times the shader's, or plus it. Alpha is kept.
	var objAttachment: RDPipelineColorBlendStateAttachment = RDPipelineColorBlendStateAttachment.new()
	objAttachment.enable_blend = true
	objAttachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE if bolAdd else RenderingDevice.BLEND_FACTOR_ZERO
	objAttachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE if bolAdd else RenderingDevice.BLEND_FACTOR_SRC_COLOR
	objAttachment.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ZERO
	objAttachment.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	var objBlend: RDPipelineColorBlendState = RDPipelineColorBlendState.new()
	objBlend.attachments = [objAttachment]
	return rdDevice.render_pipeline_create(ridMsaaShader, intFormat, RenderingDevice.INVALID_FORMAT_ID,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(), objMultisample,
		RDPipelineDepthStencilState.new(), objBlend, 0, 0, [objConstant])

#endregion
