#ifndef NOISE_TERRAIN_COLOUR
#define NOISE_TERRAIN_COLOUR
// Colours that come out the same in every renderer.
//
// Forward+ and Mobile take ALBEDO as linear light, and turn source_color uniforms and textures into it.
// Compatibility (web and phones) leaves those as they are (sRGB, as on a screen), and turns ALBEDO into light
// itself. The shaders here do their sums in light, so in Compatibility colours are turned into light as
// they are read, and back at the end.
//
// source_light(): round a source_color uniform or texture, before any sum with it.
// scene_colour(): round what goes into ALBEDO (or a sky's COLOR).

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
vec3 source_light(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878); // As Godot's own.
}

vec3 scene_colour(vec3 light) {
	return max(1.055 * pow(max(light, vec3(0.0)), vec3(0.416666667)) - 0.055, vec3(0.0));
}
#else
vec3 source_light(vec3 c) {
	return c;
}

vec3 scene_colour(vec3 light) {
	return light;
}
#endif
#endif
