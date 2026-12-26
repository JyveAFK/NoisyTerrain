shader_type spatial;
// Ground of surface_test.tscn: the detailed ground tiles on a flat plane, and nothing else.
#include "res://addons/noise_terrain/surface/surface_lookup.gdshaderinc"

uniform bool detail_on = true; // Off = plain ground without looking any tile up, to compare drawing times.
uniform bool plain_grey = false;
uniform bool show_levels = false;
uniform bool show_missing = false; // Red where a coarser tile stands in, or there is none.
// What a layer with little colour of its own varies, in place of the terrain's grass, sand and so on.
uniform vec3 ground_colour : source_color = vec3(0.35, 0.40, 0.22);
// What the detail fades to. The terrain's own ground takes this place in stage 3.
uniform vec3 far_colour : source_color = vec3(0.45, 0.40, 0.33);

varying vec3 scene_pos;

void vertex() {
	scene_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 colour = vec4(0.0);
	vec4 relief = vec4(0.0, 0.0, 0.9, 1.0);
	float level = 0.0;
	float share = 0.0;
	if (detail_on) {
		share = surface_sample(scene_pos.xz, colour, relief, level);
	}
	float light = dot(colour.rgb, vec3(0.2126, 0.7152, 0.0722));
	float lighter = light / SURFACE_GREY;
	if (OUTPUT_IS_SRGB) { // Compatibility: colours are sRGB there, those of source_color uniforms too.
		colour.rgb = surface_to_srgb(colour.rgb);
		lighter = pow(lighter, 1.0 / 2.2);
	}
	vec3 albedo = mix(far_colour, mix(ground_colour * lighter, colour.rgb, colour.a), share);
	if (plain_grey) {
		albedo = vec3(0.25);
	}
	if (show_levels) {
		albedo = mix(albedo, surface_level_colour(int(floor(level))) * (0.15 + light * 2.0), 0.75 * share);
	}
	if (show_missing && detail_on) {
		vec2 spot;
		ivec3 found = surface_find(scene_pos.xz, int(floor(level)), spot);
		albedo = found.z != int(floor(level)) && length(scene_pos.xz - surface_centre) < surface_reach ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 0.3, 0.0);
	}
	ALBEDO = albedo;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(-relief.x * share, 1.0, -relief.y * share)), 0.0)).xyz);
	ROUGHNESS = mix(0.9, relief.z, share);
	SPECULAR = 0.3;
	AO = mix(1.0, relief.w, share);
	AO_LIGHT_AFFECT = 0.7; // Gaps between stones get little sun when it is this low.
}
