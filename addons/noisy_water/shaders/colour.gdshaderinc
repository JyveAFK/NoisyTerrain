#ifndef NOISY_WATER_COLOUR
#define NOISY_WATER_COLOUR
// Colours that come out the same in every renderer.
//
// Forward+ and Mobile work in linear light. Compatibility (web and phones) hands source_color uniforms and the
// screen texture over as they look on a screen (sRGB), and turns ALBEDO and EMISSION into light itself. The sums
// here are done in light, so colours are converted as they are read and again as they are written.
//
// source_light(): round a source_color uniform before any sum with it.
// scene_light(): round a sample of the screen texture.
// scene_colour(): round what goes into ALBEDO or EMISSION. (RADIANCE takes light as it is.)

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// Compatibility also hands over the screen with the tonemapper already applied, and applies it again to the water.
// x: 0 = nothing to undo, 1 = Reinhard, 2 = Filmic. y: exposure. z: white. Set by noisy_water.gd.
uniform vec3 screen_tone = vec3(0.0, 1.0, 1.0);

vec3 source_light(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878); // As Godot's own.
}

vec3 scene_colour(vec3 light) {
	return max(1.055 * pow(max(light, vec3(0.0)), vec3(0.416666667)) - 0.055, vec3(0.0));
}

float filmic_curve(float x) {
	return (x * (0.88 * x + 0.06) + 0.002) / (x * (0.88 * x + 0.6) + 0.06) - 0.0333333;
}

vec3 scene_light(vec3 c) {
	vec3 light = source_light(c);
	if (screen_tone.x > 1.5) {
		vec3 y = min(light, vec3(0.98)) * filmic_curve(screen_tone.z) + 0.0333333;
		vec3 a = 0.88 * (1.0 - y);
		vec3 b = 0.6 * (0.1 - y);
		vec3 k = 0.2 * (0.01 - y * 0.3);
		light = (-b + sqrt(max(b * b - 4.0 * a * k, vec3(0.0)))) / (2.0 * a);
		light /= screen_tone.y;
	} else if (screen_tone.x > 0.5) {
		vec3 y = min(light, vec3(0.98));
		float w = screen_tone.z * screen_tone.z;
		vec3 b = 1.0 - y;
		light = 0.5 * w * (-b + sqrt(b * b + 4.0 * y / w)) / screen_tone.y;
	}
	return light;
}
#else
vec3 source_light(vec3 c) {
	return c;
}

vec3 scene_colour(vec3 light) {
	return light;
}

vec3 scene_light(vec3 c) {
	return c;
}
#endif

// The view-space point drawn at a screen position, from the depth texture. The renderers store depth differently.
vec3 view_point(vec2 uv, float depth, mat4 inv_projection) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, depth);
#endif
	vec4 p = inv_projection * vec4(ndc, 1.0);
	return p.xyz / p.w;
}
#endif
