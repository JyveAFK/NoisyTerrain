shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// WebAtmosphere's haze over the water, drawn after it. Water is see-through, so neither the depth nor the screen texture has it: its
// surface is taken to be level, at water_height, and the haze is blended over what is there.

#include "web_haze.gdshaderinc"

const vec3 USUAL_WATER = vec3(0.08, 0.14, 0.2); // Its light, times the sun's. Blending is exact for water like this, and close for other.

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	float depth = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec3 at = view_point(SCREEN_UV, depth, INV_PROJECTION_MATRIX);
	float surface = length(at);
	vec3 ray = at / surface;
	vec3 view = (INV_VIEW_MATRIX * vec4(ray, 0.0)).xyz;
	float reach = to_water(view, CAMERA_POSITION_WORLD.y);
	if (reach >= surface) {
		discard; // Land in front of the water, or no water.
	}
	vec3 left;
	vec3 light = haze(CAMERA_POSITION_WORLD, view, ray, reach, VIEW_MATRIX, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, 1.0 / VIEWPORT_SIZE, left);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// The screen holds finished colours, so the share that is kept is worked out in those.
	vec3 seen = max(USUAL_WATER * sun_light, vec3(0.02));
	float kept = dot((light_to_screen(seen * left + light) - light_to_screen(light)) / light_to_screen(seen), vec3(0.2, 0.5, 0.3));
#else
	float kept = dot(left, vec3(0.2, 0.5, 0.3));
#endif
	ALBEDO = as_colour(light);
	ALPHA = 1.0 - clamp(kept, 0.0, 1.0);
}
