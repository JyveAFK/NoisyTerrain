shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// WebAtmosphere's haze over everything solid: a sheet over the whole screen, drawn before anything see-through.

#include "web_haze.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_nearest, repeat_disable;

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

// What the haze changes about something at a screen position: nothing about the sky.
vec3 hazed(vec2 uv, vec3 seen, float depth, vec3 eye, mat4 view_matrix, mat4 inv_view, mat4 projection, mat4 inv_projection, vec2 pixel) {
	if (is_sky(depth)) {
		return seen;
	}
	vec3 at = view_point(uv, depth, inv_projection);
	float surface = length(at);
	vec3 ray = at / surface;
	vec3 left;
	vec3 light = haze(eye, (inv_view * vec4(ray, 0.0)).xyz, ray, surface, view_matrix, projection, inv_projection, pixel, left);
	return light_to_screen(screen_to_light(seen) * left + light);
}

void fragment() {
	vec2 pixel = 1.0 / VIEWPORT_SIZE;
	float depth = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec3 seen = textureLod(screen_texture, SCREEN_UV, 0.0).rgb;
	// The nearest and the farthest thing next to this pixel. (Depth goes with 1 / distance.)
	vec2 to_near = vec2(0.0);
	vec2 to_far = vec2(0.0);
	float nearest = -1.0;
	float farthest = 2.0;
	for (int i = 0; i < 9; i++) {
		if (i == 4) {
			continue;
		}
		vec2 to = vec2(float(i % 3) - 1.0, float(i / 3) - 1.0) * pixel;
		float d = textureLod(depth_texture, SCREEN_UV + to, 0.0).r;
		if (d > nearest) {
			nearest = d;
			to_near = to;
		}
		if (d < farthest) {
			farthest = d;
			to_far = to;
		}
	}
	if (depth * 0.5 > nearest) { // A thing smaller than a pixel.
		nearest = depth;
		to_near = vec2(0.0);
	}
	if (is_sky(nearest)) {
		discard;
	}
	vec3 result;
	if (farthest > nearest * 0.5) {
		result = hazed(SCREEN_UV, seen, depth, CAMERA_POSITION_WORLD, VIEW_MATRIX, INV_VIEW_MATRIX, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, pixel);
	} else {
		// An edge, which anti-aliasing may have mixed from both, though it has one depth. How much of each is told from their colours.
		// This pixel's neighbours along the edge may be such mixes too, so the two are read on opposite sides of it where they can be.
		vec2 near_uv = SCREEN_UV + (textureLod(depth_texture, SCREEN_UV - to_far, 0.0).r > nearest * 0.5 ? -to_far : to_near);
		vec2 far_uv = SCREEN_UV + (textureLod(depth_texture, SCREEN_UV - to_near, 0.0).r <= farthest * 2.0 ? -to_near : to_far);
		vec3 near_seen = textureLod(screen_texture, near_uv, 0.0).rgb;
		vec3 far_seen = textureLod(screen_texture, far_uv, 0.0).rgb;
		vec3 step_between = near_seen - far_seen;
		float room = dot(step_between, step_between);
		float share = room > 1e-4 ? clamp(dot(seen - far_seen, step_between) / room, 0.0, 1.0) : (depth > farthest ? 1.0 : 0.0);
		vec3 unlike = seen - mix(far_seen, near_seen, share);
		if (dot(unlike, unlike) > room * 0.05 + 0.0005) {
			// Not a mix of those two, but a third thing between them.
			result = hazed(SCREEN_UV, seen, is_sky(depth) ? nearest : depth, CAMERA_POSITION_WORLD, VIEW_MATRIX, INV_VIEW_MATRIX, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, pixel);
		} else {
			vec3 near_hazed = hazed(near_uv, near_seen, nearest, CAMERA_POSITION_WORLD, VIEW_MATRIX, INV_VIEW_MATRIX, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, pixel);
			vec3 far_hazed = hazed(far_uv, far_seen, farthest, CAMERA_POSITION_WORLD, VIEW_MATRIX, INV_VIEW_MATRIX, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, pixel);
			result = max(seen + mix(far_hazed - far_seen, near_hazed - near_seen, share), vec3(0.0));
		}
	}
	ALBEDO = as_colour(screen_to_light(result));
	ALPHA = 1.0;
}
