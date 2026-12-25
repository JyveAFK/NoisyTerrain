shader_type spatial;
// Ground of surface_test.tscn: looks up the fixed set of tiles baked by surface_test.gd. The tiles are four squares
// round the middle, 8 x 8 pages each, and each twice as wide and half as fine as the one before.
// Stage 2 of planTextures.md replaces this fixed lookup with a real one.

const float PAGE_PIXELS = 256.0; // These two are the same as in surface_baker.gd.
const float BORDER_PIXELS = 4.0;
const int LEVELS = 4; // These three are the same as in surface_test.gd.
const int PAGES = 8;
const int SLOTS = 16;

uniform sampler2D colour_atlas : filter_linear, repeat_disable;
uniform sampler2D relief_atlas : filter_linear, repeat_disable;
uniform bool pack_slopes = false;
uniform bool plain_grey = false;
uniform bool show_levels = false;
// What a layer with little colour of its own varies, in place of the terrain's grass, sand and so on.
uniform vec3 ground_colour : source_color = vec3(0.35, 0.40, 0.22);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Adds one level's tile at a place on the ground (metres) to the two sums.
void add_level(vec2 place, int level, float share, inout vec4 colour, inout vec4 relief) {
	vec2 at = place / exp2(float(level));
	ivec2 page = clamp(ivec2(floor(at)), ivec2(-PAGES / 2), ivec2(PAGES / 2 - 1));
	int slot = level * PAGES * PAGES + (page.y + PAGES / 2) * PAGES + page.x + PAGES / 2;
	vec2 corner = vec2(float(slot % SLOTS), float(slot / SLOTS)) * (PAGE_PIXELS + 2.0 * BORDER_PIXELS) + BORDER_PIXELS;
	vec2 uv = (corner + (at - vec2(page)) * PAGE_PIXELS) / vec2(textureSize(colour_atlas, 0));
	vec4 c = textureLod(colour_atlas, uv, 0.0);
	vec4 r = textureLod(relief_atlas, uv, 0.0);
	if (pack_slopes) {
		vec2 s = r.xy * 2.0 - 1.0;
		r.xy = s / max(1.0 - abs(s), 0.004);
	}
	colour += share * vec4(c.rgb * c.rgb, c.a);
	relief += share * r;
}

void fragment() {
	vec2 place = world_pos.xz;
	vec2 across = dFdx(place);
	vec2 along = dFdy(place);
	vec2 far_way = length(across) > length(along) ? across : along;
	float longest = length(far_way);
	float shortest = min(length(across), length(along));
	// Seen at a slant, a pixel covers a long thin strip: four samples along it allow a finer level.
	float level = log2(max(max(shortest, longest * 0.25), 0.0001) * PAGE_PIXELS);
	// The finest level that reaches out this far, blended over its last quarter.
	float out_by = max(abs(place.x), abs(place.y)) / (0.5 * float(PAGES));
	float nearest = max(ceil(log2(max(out_by, 0.0001))), 0.0);
	nearest += smoothstep(0.75, 1.0, out_by / exp2(nearest));
	// There is no level coarse enough for the far edge, so flatten the bumps there instead of letting them glitter.
	float flatten = exp2(-max(level - float(LEVELS - 1), 0.0));
	level = clamp(max(level, nearest), 0.0, float(LEVELS - 1));
	int fine = int(floor(level));
	int coarse = min(fine + 1, LEVELS - 1);
	float to_coarse = level - float(fine);

	vec4 colour = vec4(0.0);
	vec4 relief = vec4(0.0);
	for (int i = 0; i < 4; i++) {
		vec2 spot = place + far_way * (float(i) - 1.5) * 0.25;
		add_level(spot, fine, 0.25 * (1.0 - to_coarse), colour, relief);
		add_level(spot, coarse, 0.25 * to_coarse, colour, relief);
	}

	relief.xy *= flatten;

	float light = dot(colour.rgb, vec3(0.2126, 0.7152, 0.0722));
	vec3 albedo = mix(ground_colour * light / 0.16, colour.rgb, colour.a);
	if (plain_grey) {
		albedo = vec3(0.25);
	}
	if (show_levels) {
		albedo *= 0.4 + 1.6 * vec3(float(fine == 0 || fine == 3), float(fine == 1 || fine == 3), float(fine == 2));
	}
	ALBEDO = albedo;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(-relief.x, 1.0, -relief.y)), 0.0)).xyz);
	ROUGHNESS = relief.z;
	SPECULAR = 0.3;
	AO = relief.w;
	AO_LIGHT_AFFECT = 0.7; // Gaps between stones get little sun when it is this low.
}
