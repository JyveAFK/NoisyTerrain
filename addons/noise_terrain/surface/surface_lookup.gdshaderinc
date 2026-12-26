// Looks up the baked ground tiles round the camera. surface_stream.gd fills in all the uniforms.
// Call surface_sample() once, outside any branch.

const float SURFACE_PAGE_PIXELS = 256.0; // These two are the same as in surface_baker.gd.
const float SURFACE_BORDER_PIXELS = 4.0;
const int SURFACE_LEVELS = 9; // These three are the same as in surface_pages.gd.
const int SURFACE_WINDOW = 16;
const float SURFACE_NEAR_PAGES = 3.5;

// A tile this bright (linear) leaves the ground's own colour as it is. GREY in surface_bake.gdshader.
const float SURFACE_GREY = 0.18;

uniform sampler2D surface_colour_atlas : filter_linear, repeat_disable;
uniform sampler2D surface_relief_atlas : filter_linear, repeat_disable;
// One layer per level: slot across, slot down, level of the tile, 1 if there is one.
uniform sampler2DArray surface_lookup : filter_nearest, repeat_disable;
// Per level: where its window starts (xy, metres) and the number of its first page, modulo 1024 (zw).
uniform vec4 surface_windows[9];
// Where the camera was when the windows were last moved.
uniform vec2 surface_centre;
uniform float surface_reach = 900.0;
// Levels to add, so that what is needed fits in the atlas.
uniform float surface_coarser = 0.0;
uniform int surface_slant = 4;
uniform bool surface_packed = false; // Slopes in 8 bits.

// The lookup entry at a place, for one level: slot across, slot down, level of the tile there, or -1 if there is none.
// spot: the place within that tile, 0 to 1.
ivec3 surface_find(vec2 place, int level, out vec2 spot) {
	vec2 at = (place - surface_windows[level].xy) / exp2(float(level));
	spot = vec2(0.0);
	if (min(at.x, at.y) < 0.0 || max(at.x, at.y) >= float(SURFACE_WINDOW)) {
		return ivec3(0, 0, -1);
	}
	ivec2 inside = ivec2(floor(at));
	ivec2 page = inside + ivec2(surface_windows[level].zw);
	vec4 entry = texelFetch(surface_lookup, ivec3(page & ivec2(SURFACE_WINDOW - 1), level), 0);
	if (entry.a < 0.5) {
		return ivec3(0, 0, -1);
	}
	ivec3 found = ivec3(round(entry.rgb * 255.0));
	int scale = 1 << (found.z - level); // The tile may be a coarser one, standing in.
	spot = (vec2(page & ivec2(scale - 1)) + at - vec2(inside)) / float(scale);
	return found;
}

// Reads one place of a tile. The colour is linear.
void surface_read(ivec2 slot, vec2 spot, out vec4 colour, out vec4 relief) {
	vec2 corner = vec2(slot) * (SURFACE_PAGE_PIXELS + 2.0 * SURFACE_BORDER_PIXELS) + SURFACE_BORDER_PIXELS;
	vec2 uv = (corner + spot * SURFACE_PAGE_PIXELS) / vec2(textureSize(surface_colour_atlas, 0));
	colour = textureLod(surface_colour_atlas, uv, 0.0);
	colour.rgb *= colour.rgb;
	relief = textureLod(surface_relief_atlas, uv, 0.0);
	if (surface_packed) {
		vec2 s = relief.xy * 2.0 - 1.0;
		relief.xy = s / max(1.0 - abs(s), 0.004);
	}
}

void surface_add(vec2 place, int level, float share, inout vec4 colour, inout vec4 relief, inout float total) {
	if (share <= 0.0) {
		return;
	}
	vec2 spot;
	ivec3 found = surface_find(place, level, spot);
	if (found.z < 0) {
		return;
	}
	vec4 c;
	vec4 r;
	surface_read(found.xy, spot, c, r);
	colour += share * c;
	relief += share * r;
	total += share;
}

// The ground at a place in the scene (metres). colour: rgb, share of own colour. relief: slope x, slope z, roughness,
// cavity, all linear. level: the level this pixel asked for. Gives how much of it to show: 0 beyond the reach, or with no tile yet.
float surface_sample(vec2 place, out vec4 colour, out vec4 relief, out float level) {
	vec2 across = dFdx(place);
	vec2 along = dFdy(place);
	vec2 far_way = length(across) > length(along) ? across : along;
	float longest = length(far_way);
	float shortest = min(length(across), length(along));
	// Seen at a slant, a pixel covers a long thin strip. Several samples along it allow a finer level: as many as it is
	// longer than wide, at most.
	float samples = clamp(ceil(longest / max(shortest, 0.000001) - 0.05), 1.0, float(surface_slant));
	level = log2(max(max(shortest, longest / samples), 0.00001) * SURFACE_PAGE_PIXELS) + surface_coarser;
	// Past the coarsest level, flatten the bumps instead of letting them glitter.
	float flatten = exp2(-max(level - float(SURFACE_LEVELS - 1), 0.0));
	vec2 away = abs(place - surface_centre);
	level = max(level, log2(max(max(away.x, away.y) / SURFACE_NEAR_PAGES, 0.0001)));
	level = clamp(level, 0.0, float(SURFACE_LEVELS - 1));
	int fine = int(floor(level));
	int coarse = min(fine + 1, SURFACE_LEVELS - 1);
	// The levels blend into each other over the middle half only, so that every other pixel needs just one.
	float to_coarse = clamp((level - float(fine)) * 2.0 - 0.5, 0.0, 1.0);

	colour = vec4(0.0);
	relief = vec4(0.0);
	float gone = length(place - surface_centre);
	if (gone >= surface_reach) {
		return 0.0;
	}
	float total = 0.0;
	for (int i = 0; i < int(samples); i++) {
		vec2 spot = place + far_way * ((float(i) + 0.5) / samples - 0.5);
		surface_add(spot, fine, 1.0 - to_coarse, colour, relief, total);
		surface_add(spot, coarse, to_coarse, colour, relief, total);
	}
	if (total <= 0.0) {
		return 0.0;
	}
	colour /= total;
	relief /= total;
	relief.xy *= flatten;
	return 1.0 - smoothstep(surface_reach * 0.667, surface_reach, gone);
}

// The Compatibility renderer wants ALBEDO in sRGB: use this where OUTPUT_IS_SRGB.
vec3 surface_to_srgb(vec3 linear) {
	vec3 c = max(linear, vec3(0.0));
	return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, c * 12.92, lessThan(c, vec3(0.0031308)));
}

// A colour for each level, for the debug pictures.
vec3 surface_level_colour(int level) {
	vec3 hue = clamp(abs(fract(vec3(0.0, 0.667, 0.333) + float(level) * 0.115) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
	return mix(vec3(1.0), hue, 0.75);
}
