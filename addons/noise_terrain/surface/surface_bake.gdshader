shader_type texture_blit;
render_mode blend_disabled; // Compatibility blends by alpha without it.
// Mixes the layers into one ground tile, border included. COLOR0 goes to the colour atlas (square root of the
// colour, share of own colour) and COLOR1 to the relief atlas (slope x, slope z, roughness, cavity).

const int MAX_LAYERS = 8; // The same as in noise_terrain_surface.gd.
const float PAGE_PIXELS = 256.0; // These two are the same as in surface_baker.gd.
const float BORDER_PIXELS = 4.0;
const float FIELD_STEPS = 8.0;

uniform sampler2DArray colour_layers : repeat_enable, filter_linear_mipmap;
uniform sampler2DArray relief_layers : repeat_enable, filter_linear_mipmap;
uniform sampler2D fields : repeat_disable, filter_linear; // The field patch: r = patch noise.
uniform int layer_count = 1;
uniform vec4 layer_place[MAX_LAYERS]; // Where the page starts in the texture (xy), pages to textures, mipmap.
uniform vec4 layer_look[MAX_LAYERS]; // Tint, share of own colour.
uniform vec4 layer_rule[MAX_LAYERS]; // Patch noise from, to, softness; what to multiply slopes by.
uniform float height_blend = 1.0;
uniform float sharpness = 5.0;
uniform float coarse_roughness = 0.0;
uniform bool pack_slopes = false;

void blit() {
	vec2 page = (UV * (PAGE_PIXELS + 2.0 * BORDER_PIXELS) - BORDER_PIXELS) / PAGE_PIXELS; // 0 to 1 without the border.
	float patch = textureLod(fields, (page * FIELD_STEPS + 1.5) / (FIELD_STEPS + 3.0), 0.0).r;
	float total = 0.0;
	vec4 colour = vec4(0.0);
	vec4 relief = vec4(0.0);
	for (int i = 0; i < layer_count; i++) {
		vec4 rule = layer_rule[i];
		float weight = smoothstep(rule.x - rule.z, rule.x, patch) * (1.0 - smoothstep(rule.y, rule.y + rule.z, patch));
		if (weight <= 0.0) {
			continue;
		}
		vec4 place = layer_place[i];
		vec3 at = vec3(place.xy + page * place.z, float(i));
		vec4 a = textureLod(colour_layers, at, place.w);
		vec4 b = textureLod(relief_layers, at, place.w);
		// High parts win: stones stand out of sand, and sand fills the cracks.
		weight *= mix(1.0, pow(max(a.a, 0.05), sharpness), height_blend);
		colour += weight * vec4(a.rgb * a.rgb * layer_look[i].rgb, layer_look[i].a);
		relief += weight * vec4(b.xy * rule.w, b.zw);
		total += weight;
	}
	if (total <= 0.0) { // No layer wants to be here: plain, flat and in the ground's own colour.
		colour = vec4(vec3(0.18), 0.0);
		relief = vec4(0.0, 0.0, 0.95, 1.0);
	} else {
		colour /= total;
		relief /= total;
	}
	relief.z = mix(relief.z, 1.0, coarse_roughness);
	if (pack_slopes) { // For RGBA8: any slope fits into 0 to 1, with the finest steps near level ground.
		relief.xy = 0.5 + 0.5 * relief.xy / (1.0 + abs(relief.xy));
	}
	COLOR0 = vec4(sqrt(clamp(colour.rgb, 0.0, 1.0)), colour.a);
	COLOR1 = relief;
}
