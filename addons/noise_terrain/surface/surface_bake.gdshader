shader_type texture_blit;
render_mode blend_disabled; // Compatibility blends by alpha without it.
// Mixes the layers into one ground tile, border included. COLOR0 goes to the colour atlas (square root of the
// colour, share of own colour) and COLOR1 to the relief atlas (slope x, slope z, roughness, cavity).

const int MAX_LAYERS = 8; // The same as in noise_terrain_surface.gd.
const float PAGE_PIXELS = 256.0; // These two are the same as in surface_baker.gd.
const float BORDER_PIXELS = 4.0;
const int GRID_WRAP = 65536;
const float EDGE_GRID = 4.0; // The same as in surface_baker.gd.
const float GREY = 0.18; // Leaves the ground's own colour as it is. SURFACE_GREY in surface_lookup.gdshaderinc.

// The order of BreakUp in noise_terrain_surface_layer.gd.
const int BREAK_NONE = 0;
const int BREAK_MIX = 1;
const int BREAK_CUT = 2;
const float SLAB_ROWS = 7.0; // Cut patches are shifted by whole rows. The same as ROWS in surface_noise.gdshader.

uniform sampler2DArray colour_layers : repeat_enable, filter_linear_mipmap;
uniform sampler2DArray relief_layers : repeat_enable, filter_linear_mipmap;
uniform sampler2D fields : repeat_disable, filter_linear; // SurfaceFields: patch noise, height (m), steepness (degrees), moisture.
uniform int layer_count = 1;
uniform vec4 layer_place[MAX_LAYERS]; // Where the page starts in the texture (xy), pages to textures, mipmap.
uniform vec4 layer_look[MAX_LAYERS]; // Tint, share of own colour.
uniform vec4 layer_rule[MAX_LAYERS]; // Patch noise from, to, softness; what to multiply slopes by.
// Where a layer goes: from, to, softness. Its patch noise is in layer_rule.
uniform vec4 layer_height[MAX_LAYERS];
uniform vec4 layer_steep[MAX_LAYERS];
uniform vec4 layer_moist[MAX_LAYERS];
uniform vec4 layer_grid[MAX_LAYERS]; // Patch at the page's corner: number (xy), place in it (zw).
uniform vec4 layer_break[MAX_LAYERS]; // BREAK_ number, pages to patches, patches to textures, metres across the texture.
// Makes the edges between surfaces ragged: spot of the page's corner on a grid of EDGE_GRID metres (number, place in it).
uniform vec4 edge_place;
uniform float edge_step = 0.25; // Pages to that grid.
uniform float edge_wander = 0.0;
uniform float height_blend = 1.0;
uniform float sharpness = 5.0;
uniform float coarse_roughness = 0.0;
uniform bool pack_slopes = false;

// After pcg4d in "Hash Functions for GPU Rendering" by Jarzynski and Olano, see CREDITS.md.
vec4 random4(ivec2 cell, int salt) {
	uvec4 v = uvec4(uint(cell.x), uint(cell.y), uint(salt), 77u);
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	v ^= v >> 16u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	return vec4(v >> 8u) / 16777215.0;
}

// Smooth noise, -1 to 1 in both parts, with `count` bumps per patch.
vec2 wobble(ivec2 number, vec2 grid, int count, int salt) {
	vec2 p = grid * float(count);
	ivec2 cell = number * count + ivec2(floor(p));
	vec2 f = p - floor(p);
	f = f * f * (3.0 - 2.0 * f);
	int wrap = GRID_WRAP * count;
	vec2 corner[4];
	for (int i = 0; i < 4; i++) {
		corner[i] = random4((cell + ivec2(i & 1, i >> 1) + wrap) % wrap, salt).xy * 2.0 - 1.0;
	}
	return mix(mix(corner[0], corner[1], f.x), mix(corner[2], corner[3], f.x), f.y);
}

// The three patches that meet round a place on the slanted grid, and the share of each.
vec3 find_patches(vec2 grid, out ivec2 near[3]) {
	ivec2 cell = ivec2(floor(grid));
	vec2 f = grid - floor(grid);
	float rest = 1.0 - f.x - f.y;
	if (rest > 0.0) {
		near[0] = cell;
		near[1] = cell + ivec2(0, 1);
		near[2] = cell + ivec2(1, 0);
		return vec3(rest, f.y, f.x);
	}
	near[0] = cell + ivec2(1, 1);
	near[1] = cell + ivec2(1, 0);
	near[2] = cell + ivec2(0, 1);
	return vec3(-rest, 1.0 - f.y, 1.0 - f.x);
}

vec2 bend(ivec2 number, vec2 grid) {
	return grid + 0.30 * wobble(number, grid, 1, 10) + 0.095 * wobble(number, grid, 3, 11) + 0.018 * wobble(number, grid, 13, 12);
}

// How far a place is from the nearest edge between two patches, roughly, in patches.
float edge_distance(ivec2 number, vec2 grid) {
	ivec2 near[3];
	vec3 share = find_patches(bend(number, grid), near);
	float most = max(share.x, max(share.y, share.z));
	float least = min(share.x, min(share.y, share.z));
	return (most - (1.0 - most - least)) * 0.45;
}

vec2 to_grid(vec2 p) {
	return vec2(p.x - p.y / sqrt(3.0), p.y * 2.0 / sqrt(3.0));
}

// One layer at a place on the page: a = colour, height; b = slope, roughness, cavity.
void read_layer(int i, vec2 page, out vec4 a, out vec4 b) {
	vec4 place = layer_place[i];
	int mode = int(layer_break[i].x + 0.5);
	if (mode == BREAK_NONE) {
		vec3 at = vec3(place.xy + page * place.z, float(i));
		a = textureLod(colour_layers, at, place.w);
		b = textureLod(relief_layers, at, place.w);
		return;
	}
	ivec2 number = ivec2(layer_grid[i].xy + 0.5);
	vec2 grid = layer_grid[i].zw + to_grid(page * layer_break[i].y);
	ivec2 near[3];
	vec3 share = find_patches(mode == BREAK_CUT ? bend(number, grid) : grid, near);
	float most = max(share.x, max(share.y, share.z));
	a = vec4(0.0);
	b = vec4(0.0);
	float total = 0.0;
	for (int k = 0; k < 3; k++) {
		if (mode == BREAK_CUT && share[k] < most) {
			continue;
		}
		vec4 r = random4((number + near[k] + GRID_WRAP) % GRID_WRAP, 20 + i);
		vec2 way = grid - vec2(near[k]);
		way = vec2(way.x + 0.5 * way.y, way.y * 0.5 * sqrt(3.0)) * layer_break[i].z; // From the patch's middle, in textures.
		vec2 turn = vec2(1.0, 0.0);
		vec2 shift = r.xy;
		if (mode == BREAK_MIX) {
			turn = vec2(cos(r.z * TAU), sin(r.z * TAU));
		} else {
			shift.y = floor(r.y * SLAB_ROWS) / SLAB_ROWS - way.y + place.y + page.y * place.z;
		}
		vec3 at = vec3(vec2(turn.x * way.x - turn.y * way.y, turn.y * way.x + turn.x * way.y) + shift, float(i));
		vec4 one = textureLod(colour_layers, at, place.w);
		vec4 two = textureLod(relief_layers, at, place.w);
		two.xy = vec2(turn.x * two.x + turn.y * two.y, turn.x * two.y - turn.y * two.x); // Turned back.
		// Whole stones win over the soil beside them, so that few are cut in half.
		float weight = pow(share[k], 5.0) * pow(max(one.a, 0.05), 3.0);
		a += weight * one;
		b += weight * two;
		total += weight;
	}
	a /= total;
	b /= total;
	if (mode == BREAK_CUT) {
		float metres = layer_break[i].z * layer_break[i].w; // Across a patch.
		float reach = 1.0 / PAGE_PIXELS;
		// As wide as the joints between slabs, narrower in places, and never thinner than the tile can show.
		float pixel = layer_break[i].y * metres * reach;
		float width = mix(-0.004, 0.012, 0.5 + 0.5 * wobble(number, grid, 4, 13).x);
		vec2 open = vec2(width, width + max(0.022, 2.0 * pixel)) / metres;
		float here = smoothstep(open.x, open.y, edge_distance(number, grid));
		vec2 across = to_grid(vec2(reach, 0.0) * layer_break[i].y);
		vec2 along = to_grid(vec2(0.0, reach) * layer_break[i].y);
		float left = smoothstep(open.x, open.y, edge_distance(number, grid - across));
		float right = smoothstep(open.x, open.y, edge_distance(number, grid + across));
		float up = smoothstep(open.x, open.y, edge_distance(number, grid - along));
		float down = smoothstep(open.x, open.y, edge_distance(number, grid + along));
		b.xy = b.xy * here + a.a * vec2(right - left, down - up) / (2.0 * reach * place.z);
		a *= vec4(vec3(mix(0.62, 1.0, here)), here);
		b.w *= mix(0.5, 1.0, here);
	}
}

// 1 between the first two numbers of a rule, thinning out over the third beyond them. ragged: moves the edge, in
// parts of that third number.
float within(vec4 rule, float value, float ragged) {
	value += ragged * rule.z;
	return smoothstep(rule.x - rule.z, rule.x, value) * (1.0 - smoothstep(rule.y, rule.y + rule.z, value));
}

void blit() {
	vec2 page = (UV * (PAGE_PIXELS + 2.0 * BORDER_PIXELS) - BORDER_PIXELS) / PAGE_PIXELS; // 0 to 1 without the border.
	float samples = float(textureSize(fields, 0).x); // One step fewer across, and a step on each side for the border.
	vec4 ground = textureLod(fields, (page * (samples - 3.0) + 1.5) / samples, 0.0);
	float ragged = 0.0;
	if (edge_wander > 0.0) {
		ivec2 number = ivec2(edge_place.xy + 0.5);
		vec2 grid = edge_place.zw + page * edge_step;
		// Bumps too small for the tile's pixels are left out.
		float pixel = edge_step * EDGE_GRID / PAGE_PIXELS;
		ragged = 0.6 * wobble(number, grid, 1, 40).x + 0.55 * wobble(number, grid, 3, 41).x * smoothstep(0.5, 0.2, pixel)
				+ 0.35 * wobble(number, grid, 9, 42).x * smoothstep(0.16, 0.06, pixel);
		ragged *= edge_wander;
	}
	float total = 0.0;
	float taken = 0.0;
	vec4 colour = vec4(0.0);
	vec4 relief = vec4(0.0);
	for (int i = 0; i < layer_count; i++) {
		vec4 rule = layer_rule[i];
		float weight = within(rule, ground.r, ragged) * within(layer_height[i], ground.g, ragged)
				* within(layer_steep[i], ground.b, ragged) * within(layer_moist[i], ground.a, ragged);
		if (weight <= 0.0) {
			continue;
		}
		taken += weight;
		vec4 a;
		vec4 b;
		read_layer(i, page, a, b);
		// High parts win: stones stand out of sand, and sand fills the cracks.
		weight *= mix(1.0, pow(max(a.a, 0.05), sharpness), height_blend);
		colour += weight * vec4(a.rgb * a.rgb * layer_look[i].rgb, layer_look[i].a);
		relief += weight * vec4(b.xy * rule.w, b.zw);
		total += weight;
	}
	// What no layer takes stays bare: flat, and in the ground's own colour. Stones stand out of that too.
	float bare = max(1.0 - taken, 0.0) * mix(1.0, pow(0.35, sharpness), height_blend);
	if (total <= 0.0) {
		bare = 1.0;
	}
	total += bare;
	colour = (colour + bare * vec4(vec3(GREY), 0.0)) / total;
	relief = (relief + bare * vec4(0.0, 0.0, 0.95, 1.0)) / total;
	relief.z = mix(relief.z, 1.0, coarse_roughness);
	if (pack_slopes) { // For RGBA8: any slope fits into 0 to 1, with the finest steps near level ground.
		relief.xy = 0.5 + 0.5 * relief.xy / (1.0 + abs(relief.xy));
	}
	COLOR0 = vec4(sqrt(clamp(colour.rgb, 0.0, 1.0)), colour.a);
	COLOR1 = relief;
}
