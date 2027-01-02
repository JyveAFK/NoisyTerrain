// WebClouds: wisps right at the camera (see WebCloudVeil). A few sheets of noise
// across the view, each standing still in the world while the camera flies through
// it. Drawn after the clouds and with nothing kept from earlier frames, so it has
// no smear of its own. Ships and land in front of a sheet hide it.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, blend_mix;

uniform sampler2D texSceneDepth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler3D texDetailLow : filter_linear, repeat_enable;

uniform float fltMiddle = 0.0;       // cloud at the camera, 0..1
uniform vec3 vc3Slope = vec3(0.0);   // how that changes per metre
uniform float fltStrength = 1.0;
uniform float fltSpacing = 34.0;     // metres between sheets
uniform float fltTravel = 0.0;       // flown since the last sheet
uniform vec3 vc3Place = vec3(0.0);   // of the camera, within one repeat of the noise

// As in the clouds (web_cloud_march)
uniform vec3 vc3SunDir = vec3(0.4, 0.55, 0.3);
uniform vec3 vc3SunColor = vec3(6.0);
uniform vec3 vc3AmbientTop = vec3(0.6);
uniform vec3 vc3AmbientBottom = vec3(0.4);
uniform vec3 vc3CloudColor = vec3(1.0);
uniform float fltOptical = 1.0;      // cloud between here and the sun
uniform float fltStorm = 0.0;
uniform float fltHeight = 0.5;       // in the cloud layer

const int intLayers = 4;

float henyey_greenstein(float fltCos, float fltG) {
	float fltG2 = fltG * fltG;
	return (1.0 - fltG2) / (12.5663706 * pow(max(1.0 + fltG2 - 2.0 * fltG * fltCos, 1e-4), 1.5));
}

vec3 lit(float fltThick, float fltPhase, float fltPhaseSoft, vec3 vc3Sky) {
	float fltDeep = fltOptical * fltThick * (1.0 + 2.5 * fltStorm);
	vec3 vc3Lit = vc3CloudColor * (vc3SunColor * (exp(-fltDeep) * fltPhase + 0.5 * exp(-fltDeep * 0.25) * fltPhaseSoft + 0.02 * exp(-fltDeep * 0.0625)) + vc3Sky);
	return vc3Lit * (1.0 - 0.6 * fltStorm * (1.0 - smoothstep(0.0, 0.7, fltHeight)));
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
}

void fragment() {
	float fltRawDepth = texture(texSceneDepth, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 vc3Ndc = vec3(SCREEN_UV, fltRawDepth) * 2.0 - 1.0;
#else
	vec3 vc3Ndc = vec3(SCREEN_UV * 2.0 - 1.0, fltRawDepth);
#endif
	vec4 vc4View = INV_PROJECTION_MATRIX * vec4(vc3Ndc, 1.0);
	vec3 vc3ViewPos = vc4View.xyz / vc4View.w;
	float fltSceneZ = -vc3ViewPos.z;
	// A metre further along the view axis for each unit.
	vec3 vc3Ray = mat3(INV_VIEW_MATRIX) * (vc3ViewPos / max(fltSceneZ, 1e-3));

	float fltCosSun = dot(normalize(vc3Ray), vc3SunDir);
	float fltPhase = mix(henyey_greenstein(fltCosSun, 0.75), henyey_greenstein(fltCosSun, -0.2), 0.35);
	float fltPhaseSoft = henyey_greenstein(fltCosSun, 0.3);
	vec3 vc3Ambient = mix(vc3AmbientBottom, vc3AmbientTop, sqrt(fltHeight));

	vec3 vc3Thin = lit(0.55, fltPhase, fltPhaseSoft, vc3Ambient * 0.75);
	vec3 vc3Thick = lit(1.3, fltPhase, fltPhaseSoft, vc3Ambient * mix(0.75, 0.45, min(fltOptical * 0.3, 1.0)));

	float fltTransmit = 1.0;
	vec3 vc3Light = vec3(0.0);
	float fltFar = fltSpacing * float(intLayers);
	for (int intI = 0; intI < intLayers; intI++) {
		float fltZ = fltSpacing * (float(intI) + 1.0) - fltTravel;
		if (fltZ > fltSceneZ || fltTransmit < 0.02) {
			break;
		}
		vec3 vc3Away = vc3Ray * fltZ;
		float fltHere = clamp(fltMiddle + dot(vc3Slope, vc3Away), 0.0, 1.0) * fltStrength;
		if (fltHere <= 0.0) {
			continue;
		}
		vec3 vc3At = (vc3Place + vc3Away) / fltSpacing;
		float fltNoise = textureLod(texDetailLow, vc3At / 4.0, 0.0).r;
		// Little cloud: only the thick of the noise. Much: all of it.
		float fltAlpha = smoothstep(0.48 - fltHere, 0.95 - fltHere, fltNoise) * min(fltHere * 1.8, 1.0) * 0.9;
		// The nearest thins out as it passes, the furthest fades in.
		fltAlpha *= smoothstep(0.0, fltSpacing * 0.5, fltZ) * (1.0 - smoothstep(fltFar - fltSpacing, fltFar, fltZ));
		// The thick of a wisp is darker than its edges.
		vec3 vc3Lit = mix(vc3Thin, vc3Thick, fltNoise);
		vc3Light += fltTransmit * fltAlpha * vc3Lit;
		fltTransmit *= 1.0 - fltAlpha;
	}
	float fltSum = 1.0 - fltTransmit;
	vec3 vc3Shown = vc3Light / max(fltSum, 1e-4);
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
	// Made in the colours of a screen: turn them into light, as the clouds do.
	vc3Shown = vc3Shown * (vc3Shown * (vc3Shown * 0.305306011 + 0.682171111) + 0.012522878);
#endif
	ALBEDO = vc3Shown;
	ALPHA = fltSum;
}
