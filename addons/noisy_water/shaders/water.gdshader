shader_type spatial;
render_mode cull_disabled, depth_draw_always, shadows_disabled;
// The water surface, from above and below. Its settings come from noisy_water.gd.

#include "colour.gdshaderinc"
#include "waves.gdshaderinc"
#include "caustics.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D detail_normal : repeat_enable, filter_linear_mipmap_anisotropic, hint_normal;
uniform sampler2D lace : repeat_enable, filter_linear_mipmap, hint_default_black; // Bright lines, for foam and caustics.
uniform sampler2D ripple_texture : repeat_disable, filter_linear, hint_default_black;
uniform vec4 ripple_area = vec4(0.0, 0.0, 1.0, 1.0); // Corner (scene x, z) and size.
uniform bool ripples_on = false;
uniform bool ripple_edge_fade = true;

uniform bool endless = true;
uniform bool dry_holes = false; // Leave out water where the ground map says there is land well above it.
uniform vec4 surface_time = vec4(0.0); // Offsets of the small waves (xy) and the foam (zw), wrapped at 1.

uniform vec3 tint : source_color = vec3(0.35, 0.75, 0.75); // What white looks like through "clarity" metres of water.
uniform float clarity = 6.0;
uniform vec3 deep_color : source_color = vec3(0.02, 0.14, 0.2);
uniform vec3 underwater_color : source_color = vec3(0.05, 0.3, 0.36);
uniform float detail_strength = 0.35;
uniform float detail_size = 5.0;
uniform float surface_roughness = 0.05;
uniform float refraction = 0.35;
uniform float caustics = 0.6;
uniform float foam = 1.0;
uniform float edge_foam = 0.25;
uniform bool reflect_scene = false;

varying vec3 at; // Scene position.
varying float blur; // Size of a mesh square here (m).

vec3 ripple_at(vec2 p) {
	vec2 uv = (p - ripple_area.xy) / ripple_area.zw;
	if (!ripples_on || uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec3(0.0);
	}
	vec3 v = textureLod(ripple_texture, uv, 0.0).xyz * 2.0 - 1.00392157; // 128 of 255 is level.
	v.xy *= abs(v.xy);
	v.z *= 0.25;
	if (ripple_edge_fade) {
		vec2 edge = smoothstep(vec2(0.0), vec2(0.1), uv) * smoothstep(vec2(0.0), vec2(0.1), 1.0 - uv);
		v *= edge.x * edge.y;
	}
	return v;
}

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	blur = endless ? length(VERTEX.xz) * 0.028 : 0.0;
	float depth = water_depth(at.xz);
	VERTEX.y += swell(at.xz, depth, blur).x + shore_wave(at.xz, depth, blur).x + ripple_at(at.xz).z;
	at.y = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	if (endless) {
		// Reaches the horizon whatever the camera's far distance is. (The far plane is at -w in OpenGL and at 0 in Vulkan.)
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		POSITION.z = max(POSITION.z, POSITION.w * -0.999999);
#else
		POSITION.z = max(POSITION.z, POSITION.w * 0.0000001);
#endif
	}
}

// Follows a reflected ray across the screen. Returns the light it finds, and how sure it is.
vec4 screen_reflection(vec3 from, vec3 dir, mat4 projection, mat4 inv_projection, float jitter) {
	float reach = 0.15;
	float last = 0.0;
	for (int i = 0; i < 28; i++) {
		float t = reach * (0.95 + 0.1 * jitter);
		vec3 p = from + dir * t;
		vec4 clip = projection * vec4(p, 1.0);
		if (clip.w <= 0.0) {
			break;
		}
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
			break;
		}
		float behind = view_point(uv, textureLod(depth_texture, uv, 0.0).r, inv_projection).z - p.z;
		if (behind > 0.0 && behind < (t - last) * 2.0 + 0.1) {
			// Halve the last step a few times to find the edge.
			float a = last;
			float b = t;
			for (int j = 0; j < 5; j++) {
				float m = (a + b) * 0.5;
				vec3 q = from + dir * m;
				vec4 c = projection * vec4(q, 1.0);
				vec2 test = c.xy / c.w * 0.5 + 0.5;
				if (view_point(test, textureLod(depth_texture, test, 0.0).r, inv_projection).z > q.z) {
					b = m;
					uv = test;
				} else {
					a = m;
				}
			}
			vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uv) * smoothstep(vec2(0.0), vec2(0.08), 1.0 - uv);
			return vec4(scene_light(textureLod(screen_texture, uv, 0.0).rgb), edge.x * edge.y);
		}
		last = t;
		reach *= 1.28;
	}
	return vec4(0.0);
}

void fragment() {
	float depth = water_depth(at.xz);
	if (dry_holes && depth < -1.5) {
		discard;
	}
	float away = length(VERTEX);
	vec2 world = at.xz + world_wrap; // Patterns repeat a whole number of times in 4096 m, so moves of the origin do not show.

	// The shape: large waves, ripples of objects, and small waves from a texture.
	vec3 big = swell(at.xz, depth, away * 0.006);
	vec4 beach = shore_wave(at.xz, depth, away * 0.006);
	vec3 ripple = ripple_at(at.xz);
	vec2 slope = big.yz + beach.yz + ripple.xy;
	vec2 uv = world / detail_size;
	// Three layers, each turned another way and none a multiple of another, so their repeats never line up.
	vec2 uv_a = mat2(vec2(0.875, -0.5), vec2(0.5, 0.875)) * uv + surface_time.xy;
	vec2 uv_b = mat2(vec2(0.25, 0.5), vec2(-0.5, 0.25)) * uv - surface_time.yx;
	vec2 uv_c = mat2(vec2(0.125, 0.125), vec2(-0.125, 0.125)) * uv + surface_time.yx;
	// Each layer hides its own repeats too: from the air, hundreds of them are in view at once.
	vec2 small = patched_slope(detail_normal, uv_a, world, 8.0);
	small += patched_slope(detail_normal, uv_b, world + 1111.0, 16.0);
	small += patched_slope(detail_normal, uv_c, world + 2222.0, 32.0) * 0.7;
	small *= mix(0.55, 1.3, smoothstep(0.15, 0.85, patch_noise(world, 64.0))); // Smoother and rougher stretches, as wind leaves them.
	float calm = smoothstep(-0.05, 0.5, depth);
	slope += small * detail_strength * mix(0.4, 1.0, calm) * mix(1.0, 0.35, smoothstep(30.0, 600.0, away));
	vec3 n = normalize(vec3(-slope.x, 1.0, -slope.y));
	vec3 n_view = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	vec3 behind = view_point(SCREEN_UV, textureLod(depth_texture, SCREEN_UV, 0.0).r, INV_PROJECTION_MATRIX);
	vec2 bend = (n_view.xy - (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xy) * refraction / max(away * 0.5, 1.0);

	if (FRONT_FACING) {
		float thick = distance(behind, VERTEX);
		// Bend what is seen through the water, but never pick up something in front of it.
		vec2 seen_uv = clamp(SCREEN_UV + bend * clamp(thick, 0.0, 1.0), vec2(0.001), vec2(0.999));
		vec3 seen = view_point(seen_uv, textureLod(depth_texture, seen_uv, 0.0).r, INV_PROJECTION_MATRIX);
		if (seen.z > VERTEX.z) {
			seen = behind;
			seen_uv = SCREEN_UV;
		}
		vec3 seen_at = (INV_VIEW_MATRIX * vec4(seen, 1.0)).xyz;
		float under = max(at.y - seen_at.y, 0.0);
		float through = distance(seen, VERTEX) + under * 0.5; // To the eye, and some of the way down from the sun.
		vec3 clear = exp(log(max(source_light(tint), vec3(0.001))) * through / clarity);

		vec3 light = scene_light(textureLod(screen_texture, seen_uv, 0.0).rgb);
		if (caustics > 0.0 && under < clarity * 2.0 && away < 80.0) {
			float c = caustic_light(lace, seen_at.xz + world_wrap, surface_time, under, away);
			light *= 1.0 + (c * 3.0 - 0.25) * caustics * smoothstep(0.03, 0.6, under) * smoothstep(80.0, 30.0, away);
		}

		// Foam: along the edge, on waves near the beach and what they leave behind, and where ripples are steep.
		float edge_depth = max(at.y - (INV_VIEW_MATRIX * vec4(behind, 1.0)).y, 0.0);
		float froth = edge_foam > 0.0 ? (1.0 - smoothstep(0.0, edge_foam, edge_depth)) * 0.62 * smoothstep(200.0, 40.0, away) : 0.0;
		if (beach.w != 0.0) {
			float shallow = shore.x * 2.0 * smoothstep(shore.w * 0.55, 0.25, depth);
			float since = fract(beach.w / TAU);
			froth *= mix(1.0, mix(1.0, 0.25, smoothstep(0.3, 0.9, since)), smoothstep(0.6, 0.1, depth)); // The edge leaves its foam behind as it drains.
			float crest = smoothstep(0.9, 1.0, since) + exp(-since * 16.0) * step(since, 0.9);
			froth = max(froth, min(shallow, 1.0) * (crest * 0.9 + exp(-since * 3.0) * 0.5) * mix(0.55, 1.15, texture(lace, world * 0.03125 - surface_time.zw).r));
		}
		froth = max(froth, smoothstep(0.25, 0.9, length(ripple.xy)) * 0.6);
		froth = clamp(froth * foam, 0.0, 1.0);
		float white = 0.0;
		if (froth > 0.02) {
			float bubbles = texture(lace, world * 0.5625 + surface_time.zw).r * 0.5 + texture(lace, world.yx * 0.171875 - surface_time.xy).r * 0.5;
			white = smoothstep(1.0 - froth, 1.45 - froth, bubbles) * smoothstep(0.0, 0.15, froth);
			white *= smoothstep(0.0, 0.02, edge_depth);
		}

		vec3 to_eye = normalize(-VERTEX);
		float facing = max(dot(n_view, to_eye), 0.0);
		float mirror = 0.02 + 0.98 * pow(1.0 - facing, 5.0);
		vec3 body = source_light(deep_color) * (1.0 + clamp((big.x + beach.x) * 0.6, -0.3, 0.8)); // Light shows through crests.

		// Fades out over the last few millimetres, so the edge is never a hard line.
		float film = smoothstep(0.0, 0.03, thick);
		ALBEDO = scene_colour(mix(body * (1.0 - clear), vec3(0.85), white) * film);
		EMISSION = scene_colour(light * clear * (1.0 - mirror * film) * (1.0 - white));
		ROUGHNESS = mix(clamp(surface_roughness + smoothstep(20.0, 1500.0, away) * 0.22, 0.0, 1.0), 0.8, white);
		SPECULAR = 0.35 * film;
		NORMAL = n_view;
		if (reflect_scene && away < 150.0) {
			vec3 dir = reflect(-to_eye, normalize(mix((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, n_view, 0.6)));
			float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
			vec4 found = screen_reflection(VERTEX, dir, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, jitter);
			RADIANCE = vec4(found.rgb, found.a * smoothstep(150.0, 80.0, away) * (1.0 - white));
		}
	} else {
		// From below: the world above shows in a round window overhead, and past its edge the water mirrors itself.
		float facing = clamp(dot(-n_view, normalize(-VERTEX)), 0.0, 1.0);
		float open = smoothstep(0.62, 0.74, facing); // The edge is where cos = sqrt(1 - 1 / 1.33^2) = 0.66.
		vec2 seen_uv = clamp(SCREEN_UV + bend * 1.5, vec2(0.001), vec2(0.999));
		vec3 light = scene_light(textureLod(screen_texture, seen_uv, 0.0).rgb);
		ALBEDO = vec3(0.0);
		EMISSION = scene_colour(mix(source_light(underwater_color) * (0.7 + 0.6 * facing), light, open * 0.95));
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		NORMAL = -n_view;
	}
}
