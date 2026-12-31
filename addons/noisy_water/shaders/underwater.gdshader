shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, blend_mix;
// Drawn over the whole view while the camera is in or near the water. Each pixel works out for itself whether it
// is under the surface, so the waterline can cross the view.

#include "colour.gdshaderinc"
#include "caustics.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D lace : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec2 world_wrap = vec2(0.0);
uniform vec4 surface_time = vec4(0.0);
uniform float caustics = 0.6;
uniform vec3 surface_here; // At the camera: height (scene y), slope in x and z.
uniform vec3 underwater_color : source_color = vec3(0.05, 0.3, 0.36);
uniform float visibility = 18.0; // Metres until hardly anything is left to see.
uniform float dim_depth = 12.0; // Metres down until about a third of the light is left.

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	vec3 lens = view_point(SCREEN_UV, 1.0, INV_PROJECTION_MATRIX); // Depth is 1 at the near plane in every renderer.
	vec3 eye = CAMERA_POSITION_WORLD;
	vec3 lens_at = (INV_VIEW_MATRIX * vec4(lens, 1.0)).xyz;
	float line = surface_here.x + dot(surface_here.yz, lens_at.xz - eye.xz);
	float below = smoothstep(-0.001, 0.001, line - lens_at.y);
	if (below <= 0.0) {
		discard;
	}
	vec3 seen = view_point(SCREEN_UV, textureLod(depth_texture, SCREEN_UV, 0.0).r, INV_PROJECTION_MATRIX);
	vec3 seen_at = (INV_VIEW_MATRIX * vec4(seen, 1.0)).xyz;
	vec3 dir = normalize(lens_at - eye);
	float far = distance(seen_at, eye);
	float eye_depth = max(surface_here.x - eye.y, 0.0);
	if (dir.y > 0.0001) {
		far = min(far, eye_depth / dir.y); // Up to the surface; there is no water past it.
	}
	float haze = 1.0 - exp(-3.0 * far / visibility);
	float seen_depth = max(eye_depth - dir.y * far, 0.0);
	// Light scattered in comes mostly from the nearer water, so a view downwards darkens and one upwards brightens.
	float haze_depth = max(eye_depth - dir.y * min(far, visibility * 0.33), 0.0);
	float dim = exp(-seen_depth / dim_depth);
	float left = (1.0 - haze) * dim;
	vec3 light = source_light(underwater_color) * exp(-haze_depth / dim_depth) * haze;
	if (caustics > 0.0 && far > distance(seen_at, eye) - 0.01 && far < 60.0) {
		vec2 uv = seen_at.xz + world_wrap;
		light += source_light(underwater_color) * caustic_light(lace, uv, surface_time, seen_depth, far) * caustics * left * 1.1 * smoothstep(0.03, 0.6, seen_depth);
	}
	float cover = 1.0 - left;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	cover = 1.0 - (1.0 - haze) * pow(dim, 0.4545); // Blended as screen colours there, not as light.
#endif
	ALBEDO = scene_colour(light / max(cover, 0.01));
	ALPHA = cover * below;
}
