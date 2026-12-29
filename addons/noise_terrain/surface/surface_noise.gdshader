shader_type texture_blit;
render_mode blend_disabled; // Compatibility blends by alpha without it.
// Draws the raw shape of a noise-made surface: r = height (0 to 1), g = place on the colour gradient,
// b = roughness. surface_pack.gdshader turns that into slopes and colours. Every recipe repeats exactly
// at the edges of the texture, because cells are wrapped before they are hashed.

const int RECIPE_LOOSE_ROCK = 0;
const int RECIPE_GRAVEL = 1;
const int RECIPE_SLABS = 2;
const int RECIPE_FINE_ROCK = 3;
const int RECIPE_GRASS = 4;

uniform int recipe = 0;
uniform int noise_seed = 1;

// After pcg4d in "Hash Functions for GPU Rendering" by Jarzynski and Olano, see CREDITS.md.
vec4 random4(ivec2 cell, int count, int salt) {
	cell = (cell + count * 16) % count; // Never % of a negative number: what that gives differs between renderers.
	uvec4 v = uvec4(uint(cell.x), uint(cell.y), uint(salt), uint(noise_seed));
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	v ^= v >> 16u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	return vec4(v >> 8u) / 16777215.0;
}

// Smooth noise, about -1 to 1, with `count` bumps across the texture.
float smooth_noise(vec2 uv, int count, int salt) {
	vec2 p = uv * float(count);
	ivec2 cell = ivec2(floor(p));
	vec2 f = p - floor(p);
	vec2 s = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float corner[4];
	for (int i = 0; i < 4; i++) {
		ivec2 o = ivec2(i & 1, i >> 1);
		float angle = random4(cell + o, count, salt).x * TAU;
		corner[i] = dot(vec2(cos(angle), sin(angle)), f - vec2(o));
	}
	return 1.5 * mix(mix(corner[0], corner[1], s.x), mix(corner[2], corner[3], s.x), s.y);
}

float layered_noise(vec2 uv, int count, int octaves, int salt) {
	float sum = 0.0;
	float strength = 0.5;
	for (int i = 0; i < octaves; i++) {
		sum += strength * smooth_noise(uv, count, salt + i);
		count *= 2;
		strength *= 0.5;
	}
	return sum;
}

// One size of angular stones, on a grid of `count` cells. Each is a many-sided block with a flat, slightly
// tilted top. `ground` is the best so far: height, colour, roughness. Heights are in widths of the texture.
void add_stones(vec2 uv, int count, int salt, float chance, float thickness, float sink, inout vec3 ground) {
	vec2 p = uv * float(count);
	ivec2 cell = ivec2(floor(p));
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 c = cell + ivec2(x, y);
			vec4 a = random4(c, count, salt);
			if (a.x > chance) {
				continue;
			}
			vec4 b = random4(c, count, salt + 1);
			vec2 d = p - (vec2(c) + 0.5 + (a.yz - 0.5) * 0.9);
			float turn = a.w * TAU;
			d = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * d;
			d.y *= mix(1.0, 2.0, b.x);
			float radius = mix(0.32, 0.72, b.y * b.y);
			float edge = 10.0; // How far inside the outline, in cells.
			float side = 10.0; // Height of the sides here.
			for (int k = 0; k < 7; k++) {
				vec4 r = random4(c, count, salt + 2 + k);
				float angle = (float(k) + 0.75 * r.x) * TAU / 7.0;
				float inside = radius * mix(0.62, 1.0, r.y) - dot(d, vec2(cos(angle), sin(angle)));
				edge = min(edge, inside);
				side = min(side, inside * mix(0.7, 2.6, r.z));
			}
			if (edge <= 0.0) {
				continue;
			}
			vec4 t = random4(c, count, salt + 9);
			float top = radius * thickness * mix(0.5, 1.3, b.z) + dot(d, (t.xy - 0.5) * 0.42);
			// A second, tilted cut takes a corner off some stones.
			top = min(top, radius * thickness * 1.2 + dot(d, (t.zw - 0.5) * 1.1));
			float h = (min(side, top) - sink) / float(count);
			if (h > ground.x) {
				float flat_top = smoothstep(-0.06, 0.06, side - top);
				ground = vec3(h, 0.42 + 0.32 * b.w + 0.14 * flat_top, 0.78 + 0.1 * t.x);
			}
		}
	}
}

vec3 loose_rock(vec2 uv) {
	float soil = layered_noise(uv, 9, 6, 100);
	float grain = layered_noise(uv, 90, 3, 120);
	vec3 ground = vec3(0.004 * soil + 0.0010 * grain, 0.17 + 0.12 * soil + 0.10 * grain, 0.95);
	vec2 bent = uv + 0.0022 * vec2(layered_noise(uv, 40, 3, 140), layered_noise(uv, 40, 3, 150));
	add_stones(bent, 110, 200, 0.8, 0.5, 0.05, ground);
	add_stones(bent, 62, 210, 0.85, 0.5, 0.05, ground);
	add_stones(bent, 36, 220, 0.85, 0.45, 0.05, ground);
	add_stones(bent, 22, 240, 0.8, 0.42, 0.04, ground);
	add_stones(bent, 13, 260, 0.6, 0.36, 0.02, ground);
	add_stones(bent, 8, 280, 0.16, 0.32, 0.02, ground);
	float on_stone = step(0.36, ground.y);
	float chips = layered_noise(uv, 40, 5, 160);
	ground.x += on_stone * (0.0024 * chips - 0.0012 * smoothstep(0.08, 0.14, layered_noise(uv, 26, 4, 165)));
	ground.y += on_stone * (0.16 * layered_noise(uv, 32, 5, 170) + 0.10 * chips);
	return vec3(clamp((ground.x + 0.006) / 0.046, 0.0, 1.0), ground.yz);
}

vec3 gravel(vec2 uv) {
	float soil = layered_noise(uv, 7, 6, 300);
	float grain = layered_noise(uv, 120, 3, 320);
	vec3 ground = vec3(0.004 * soil + 0.0009 * grain, 0.20 + 0.10 * soil + 0.12 * grain, 0.95);
	vec2 bent = uv + 0.0012 * vec2(layered_noise(uv, 70, 2, 340), layered_noise(uv, 70, 2, 350));
	float drift = clamp(0.5 + 1.3 * layered_noise(uv, 5, 3, 360), 0.0, 1.0); // Where stones gather.
	add_stones(bent, 180, 400, mix(0.25, 0.8, drift), 0.6, 0.08, ground);
	add_stones(bent, 100, 420, mix(0.10, 0.6, drift), 0.55, 0.06, ground);
	add_stones(bent, 56, 440, mix(0.02, 0.22, drift), 0.5, 0.05, ground);
	float on_stone = step(0.36, ground.y);
	ground.y += on_stone * 0.16 * layered_noise(uv, 60, 4, 370);
	return vec3(clamp((ground.x + 0.005) / 0.020, 0.0, 1.0), ground.yz);
}

// Rows of flat stones with wandering joints. Some are split in two, and each lies a little askew.
vec3 slabs(vec2 uv) {
	const int ROWS = 7;
	const int COLUMNS = 5;
	vec2 bent = uv + vec2(0.05, 0.075) * vec2(layered_noise(uv, 3, 3, 500), layered_noise(uv, 3, 3, 510))
			+ 0.0060 * vec2(layered_noise(uv, 24, 4, 520), layered_noise(uv, 24, 4, 530));
	float v = bent.y * float(ROWS);
	int row = int(floor(v));
	// Joints between rows are not evenly spaced.
	float low = float(row) + 0.36 * (random4(ivec2(0, row), ROWS, 540).x - 0.5);
	float high = float(row + 1) + 0.36 * (random4(ivec2(0, row + 1), ROWS, 540).x - 0.5);
	if (v < low) {
		high = low;
		row -= 1;
		low = float(row) + 0.36 * (random4(ivec2(0, row), ROWS, 540).x - 0.5);
	} else if (v > high) {
		low = high;
		row += 1;
		high = float(row + 1) + 0.36 * (random4(ivec2(0, row + 1), ROWS, 540).x - 0.5);
	}
	int wrapped_row = (row + ROWS * 16) % ROWS;
	float u = bent.x * float(COLUMNS) + random4(ivec2(1, row), ROWS, 541).y;
	int column = int(floor(u));
	int salt = 550 + wrapped_row * 4;
	float left = float(column) + 0.6 * (random4(ivec2(column, 0), COLUMNS, salt).x - 0.5);
	float right = float(column + 1) + 0.6 * (random4(ivec2(column + 1, 0), COLUMNS, salt).x - 0.5);
	if (u < left) {
		right = left;
		column -= 1;
		left = float(column) + 0.6 * (random4(ivec2(column, 0), COLUMNS, salt).x - 0.5);
	} else if (u > right) {
		left = right;
		column += 1;
		right = float(column + 1) + 0.6 * (random4(ivec2(column + 1, 0), COLUMNS, salt).x - 0.5);
	}
	vec4 a = random4(ivec2(column, 0), COLUMNS, salt + 1);
	vec4 b = random4(ivec2(column, 0), COLUMNS, salt + 2);
	// From here on in widths of the texture, measured from the middle of the slab.
	vec2 half_size = 0.5 * vec2((right - left) / float(COLUMNS), (high - low) / float(ROWS));
	vec2 d = vec2((u - 0.5 * (left + right)) / float(COLUMNS), (v - 0.5 * (low + high)) / float(ROWS));
	vec2 gap = half_size - abs(d);
	float inside = min(gap.x, gap.y);
	float corner = 0.018;
	if (gap.x < corner && gap.y < corner) {
		inside = corner - length(corner - gap); // Worn corners.
	}
	float part = 0.0;
	if (a.x < 0.25) { // Split across, at a slant.
		float split = d.x - (a.y - 0.5) * 0.7 * half_size.x - d.y * (a.z - 0.5) * 0.6;
		inside = min(inside, abs(split) * 0.9);
		part = step(0.0, split);
	}
	vec4 r = fract(b + part * vec4(0.37, 0.61, 0.23, 0.71));
	float open = clamp(0.45 + 1.4 * layered_noise(uv, 5, 3, 580), 0.0, 1.0); // Some joints are filled with earth.
	float width = mix(0.0008, 0.0046, open) * (1.0 + 0.9 * layered_noise(uv, 20, 3, 585));
	float body = smoothstep(width, width + 0.0045, inside);
	// Weathering in long streaks, bent so that they don't line up with the joints.
	vec2 streak = uv + 0.04 * vec2(layered_noise(uv, 5, 4, 600), layered_noise(uv, 5, 4, 605));
	float strata = layered_noise(vec2(streak.x, streak.y * 4.0), 7, 5, 590) + 0.6 * layered_noise(uv, 50, 5, 610);
	float broken = layered_noise(streak, 9, 6, 630) + 0.35 * (r.z - 0.5);
	float ledge = smoothstep(0.02, 0.30, broken) * 0.0034; // Flaked away.
	float top = 0.0145 + 0.007 * (r.x - 0.5) + dot(d, (r.yz - 0.5) * 0.11) + 0.0022 * strata - ledge;
	float earth = mix(0.0115, 0.001, open) + 0.0012 * layered_noise(uv, 70, 4, 620);
	float h = mix(earth, max(top, earth), body);
	float colour = mix(mix(0.27, 0.05, open) + 0.05 * strata, 0.55 + 0.26 * (r.w - 0.5) + 0.30 * strata - 0.22 * broken, body);
	return vec3(clamp(h / 0.024, 0.0, 1.0), colour, mix(0.96, 0.80, body));
}

// Bare rock broken into tilted faces: the highest of the pointed blocks round here, on a grid of `count` cells.
// Gives the height in cells and a random number for the block.
vec2 rock_faces(vec2 uv, int count, int salt) {
	vec2 p = uv * float(count);
	ivec2 cell = ivec2(floor(p));
	vec2 best = vec2(-10.0, 0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 c = cell + ivec2(x, y);
			vec4 a = random4(c, count, salt);
			vec4 b = random4(c, count, salt + 1);
			vec2 d = p - (vec2(c) + 0.5 + (a.xy - 0.5) * 0.8);
			float turn = a.z * TAU;
			d = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * d;
			// One long, gentle side and three short ones. All steep enough to end before the next cell but one.
			float side = max(max(-d.x * 1.5, d.x * 0.55), abs(d.y) * mix(0.7, 1.2, b.x));
			float h = 0.35 * a.w - side;
			if (h > best.x) {
				best = vec2(h, b.y);
			}
		}
	}
	return best;
}

// Weathered bedrock: broken faces in three sizes, fine cracks, and crumbs in the hollows.
vec3 fine_rock(vec2 uv) {
	vec2 bent = uv + 0.012 * vec2(layered_noise(uv, 8, 4, 700), layered_noise(uv, 8, 4, 710))
			+ 0.0030 * vec2(layered_noise(uv, 60, 3, 715), layered_noise(uv, 60, 3, 718));
	vec2 large = rock_faces(bent, 9, 720);
	vec2 middle = rock_faces(bent + 0.31, 24, 730);
	vec2 small = rock_faces(bent + 0.67, 64, 740);
	float broad = layered_noise(uv, 4, 4, 750);
	float worn = smoothstep(-0.25, 0.25, layered_noise(uv, 6, 3, 755)); // Smooth in places, broken in others.
	float grain = layered_noise(uv, 110, 3, 760);
	float h = 0.0085 * broad + 0.040 * large.x + mix(0.012, 0.026, worn) * middle.x + mix(0.003, 0.012, worn) * small.x;
	float crack = 1.0 - smoothstep(0.0, 0.035, abs(layered_noise(bent, 7, 4, 770)));
	crack *= smoothstep(0.0, 0.2, layered_noise(uv, 5, 2, 775));
	h += -0.0045 * crack + 0.0009 * grain;
	float colour = 0.56 + 0.16 * (large.y - 0.5) + 0.14 * (middle.y - 0.5) + 0.10 * (small.y - 0.5)
			+ 0.35 * middle.x + 0.25 * layered_noise(uv, 14, 5, 780) + 0.10 * grain - 0.22 * crack;
	vec3 ground = vec3(h, clamp(colour, 0.37, 1.0), 0.88);
	float floor_height = -0.021 + 0.006 * layered_noise(uv, 9, 4, 790);
	if (h < floor_height) { // Earth and crumbs fill the hollows.
		ground = vec3(floor_height + 0.0010 * grain, 0.24 + 0.14 * layered_noise(uv, 40, 4, 795), 0.95);
		vec3 crumbs = vec3(0.0, 0.0, 0.9);
		add_stones(uv, 90, 800, 0.55, 0.5, 0.05, crumbs);
		if (crumbs.y > 0.0) {
			ground = vec3(ground.x + crumbs.x, crumbs.y, crumbs.z);
		}
	}
	return vec3(clamp((ground.x + 0.036) / 0.056, 0.0, 1.0), ground.yz);
}

// One lot of grass blades, on a grid of `count` cells. Each is a bent, pointed strip that rises from its root to its tip.
void add_blades(vec2 uv, int count, int salt, float chance, float tall, vec2 lean, inout vec3 ground) {
	vec2 p = uv * float(count);
	ivec2 cell = ivec2(floor(p));
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 c = cell + ivec2(x, y);
			vec4 a = random4(c, count, salt);
			if (a.x > chance) {
				continue;
			}
			vec4 b = random4(c, count, salt + 1);
			float turn = a.w * TAU;
			vec2 way = normalize(vec2(cos(turn), sin(turn)) + lean);
			float reach = mix(0.7, 1.3, b.x); // Blade length, in cells: it starts on one side of its middle, and ends on the other.
			vec2 d = p - (vec2(c) + 0.5 + (a.yz - 0.5) * 0.6) + way * reach * 0.5;
			float along = dot(d, way) / reach;
			if (along <= 0.0 || along >= 1.0) {
				continue;
			}
			float across = dot(d, vec2(-way.y, way.x)) + (b.y - 0.5) * 0.5 * along * (1.0 - along);
			float width = 0.075 * (1.0 - along * along) * mix(0.7, 1.2, b.z);
			float off = abs(across) / max(width, 0.001);
			if (off >= 1.0) {
				continue;
			}
			float h = tall * mix(0.6, 1.0, b.w) * (0.25 + 0.75 * along * (1.6 - 0.6 * along)) - 0.05 * off * off;
			if (h > ground.x) {
				ground = vec3(h, 0.40 + 0.34 * along + 0.24 * (b.z - 0.5) + (a.y > 0.93 ? 0.2 : 0.0), 0.85);
			}
		}
	}
}

// Short grass seen from above: tufts of blades with earth between them.
vec3 grass(vec2 uv) {
	float soil = layered_noise(uv, 10, 6, 900);
	float grain = layered_noise(uv, 110, 3, 910);
	vec3 ground = vec3(0.10 + 0.10 * soil + 0.04 * grain, 0.26 + 0.22 * soil + 0.16 * grain, 0.95); // Earth, and dead grass on it.
	float tuft = smoothstep(-0.28, 0.22, layered_noise(uv, 7, 3, 920) + 0.6 * layered_noise(uv, 17, 2, 925) + 0.12);
	vec2 lean = 1.8 * vec2(layered_noise(uv, 5, 2, 930), layered_noise(uv, 5, 2, 935));
	for (int i = 0; i < 16; i++) {
		int count = 34 + (i % 3) * 9;
		add_blades(uv + vec2(0.137, 0.071) * float(i), count, 940 + i * 2, mix(0.45, 1.0, tuft),
				mix(0.35, 0.85, tuft) * (0.7 + 0.02 * float(i)), lean, ground);
	}
	return vec3(clamp(ground.x, 0.0, 1.0), ground.yz);
}

void blit() {
	vec3 shape;
	if (recipe == RECIPE_LOOSE_ROCK) {
		shape = loose_rock(UV);
	} else if (recipe == RECIPE_GRAVEL) {
		shape = gravel(UV);
	} else if (recipe == RECIPE_SLABS) {
		shape = slabs(UV);
	} else if (recipe == RECIPE_FINE_ROCK) {
		shape = fine_rock(UV);
	} else {
		shape = grass(UV);
	}
	COLOR0 = vec4(clamp(shape, 0.0, 1.0), 1.0);
	COLOR1 = vec4(0.0); // Not used, see _make() in surface_library.gd.
}
