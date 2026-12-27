shader_type spatial;
render_mode cull_disabled;
// Hedgerows (COLOR.r = 0) and dry stone walls (COLOR.r = 1) on field borders, built by
// NoiseTerrainFields. COLOR.g is how far up they are (0 to 1), UV is metres along and up.
// They dissolve with distance, down to the line that fields.gdshaderinc draws on the ground.

#include "colour.gdshaderinc"
#include "clouds.gdshaderinc"
#include "tree_fade.gdshaderinc"

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 hedge_color : source_color = vec3(0.20, 0.34, 0.11);
uniform vec3 wall_color : source_color = vec3(0.52, 0.49, 0.43);
uniform vec2 edge_fade = vec2(500.0, 750.0); // They dissolve between these distances (m).
uniform vec3 sun_direction = vec3(0.3, 0.8, 0.3); // Towards the sun.
uniform float cloud_shadow_strength : hint_range(0.0, 1.0) = 0.65;

varying vec3 world_pos;

float stone_hash(vec2 stone) {
	return fract(sin(dot(stone, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (tree_dither(FRAGCOORD.xy) >= 1.0 - smoothstep(edge_fade.x, edge_fade.y, tree_metric(world_pos))) {
		discard;
	}
	vec3 colour;
	if (COLOR.r < 0.5) {
		float clumps = texture(detail_noise, UV / vec2(14.0, 9.0)).r;
		float leaves = smoothstep(0.3, 0.7, texture(detail_noise, UV.yx / vec2(1.7, 2.3)).r);
		float gaps = smoothstep(0.35, 0.65, texture(detail_noise, UV / vec2(5.3, 4.1)).r);
		// Light on top, dark down in the leaves.
		colour = source_light(hedge_color) * mix(0.6, 1.2, COLOR.g) * (0.4 + 0.5 * clumps + 0.5 * leaves + 0.35 * gaps);
		// Leaves face every way, so the hedge is not lit like a flat box.
		vec3 jitter = vec3(leaves - 0.5, gaps - 0.5, clumps - 0.5);
		NORMAL = normalize(NORMAL + jitter * 0.9);
	} else {
		// Courses of stones, each its own length of the row and shade of grey.
		vec2 uneven = vec2(texture(detail_noise, UV / 3.7).r, texture(detail_noise, UV.yx / 2.9).r) - 0.5;
		vec2 stone = UV / vec2(0.42, 0.19) + uneven * vec2(0.9, 0.8);
		float course = floor(stone.y);
		stone.x += stone_hash(vec2(course, 3.0));
		vec2 cell = vec2(floor(stone.x), course);
		vec2 to_joint = min(fract(stone), 1.0 - fract(stone)) * vec2(0.42, 0.19);
		// The pixel size comes from UV, which has no jumps in it.
		float pixel = max(max(fwidth(UV.x), fwidth(UV.y)), 0.0001);
		float close = 1.0 - smoothstep(0.05, 0.2, pixel); // Too small to see: the average instead.
		float joint = 1.0 - smoothstep(0.008, 0.025 + pixel, min(to_joint.x, to_joint.y));
		float shade = mix(0.8, (0.55 + 0.7 * stone_hash(cell)) * (1.0 - 0.6 * joint), close);
		colour = source_light(wall_color) * shade * (0.75 + 0.5 * texture(detail_noise, UV / 5.0).r);
	}
	ALBEDO = scene_colour(colour);
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
}

void light() {
	float shade = 1.0;
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 world = world_pos + vec3(world_origin.x, 0.0, world_origin.y);
		shade = 1.0 - cloud_shadow_strength * cloud_shadow_at(world, normalize(sun_direction), TIME);
	}
	DIFFUSE_LIGHT += clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION * LIGHT_COLOR / PI * shade;
}
