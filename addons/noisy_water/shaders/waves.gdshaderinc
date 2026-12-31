#ifndef NOISY_WATER_WAVES
#define NOISY_WATER_WAVES
// The shape of the water. noisy_water_waves.gd does the same sums on the processor, for floating objects and
// the underwater view: keep the two in step.

const float SHORE_STEP = 0.05; // How far along the shore wave its slope is measured (radians).

uniform vec4 waves[6]; // Direction times wave number (x, z), height either way (m), phase now.
uniform float wave_sharpness = 0.12;

// Six even waves would cross in a grid that shows from the air. So each one is bent, and made higher and lower from place to
// place, by its own mix of four broad sines. Those repeat every 4096 m.
const float SWELL_BEND = 1.5; // Metres a sine moves the waves. Much more, and the crests curl into rings.
const float SWELL_VARY = 0.33; // How much of their height it changes.
const vec4 SWELL_X = vec4(29.0, -17.0, 37.0, -11.0) * 0.00153398079;
const vec4 SWELL_Z = vec4(13.0, 31.0, -25.0, -43.0) * 0.00153398079;
const vec4 SWELL_STARTS = vec4(0.0, 1.9, 4.1, 5.3);
const vec4 SWELL_MIX[6] = vec4[6](vec4(1.0, 0.5, 0.0, 0.0), vec4(-0.5, 0.0, 1.0, 0.0), vec4(0.0, -1.0, 0.0, 0.5),
		vec4(0.0, 0.5, 0.0, -1.0), vec4(0.0, 0.0, -1.0, 0.5), vec4(-1.0, 0.0, 0.0, -0.5));

uniform float swash_reach = 3.0; // The most metres the water runs up the beach.
uniform vec4 shore; // Height (m), phase now, how fast the phase grows with sqrt(depth), depth where waves begin (m).

// Water depth without waves, read from the ground. "near" is fine and close, "far" coarse and wide. Both wrap
// round, so they can follow the camera by replacing only their edges.
uniform sampler2D ground_near : repeat_enable, filter_linear, hint_default_black;
uniform sampler2D ground_far : repeat_enable, filter_linear, hint_default_black;
uniform vec4 ground_near_area; // Centre (scene x, z), size (m), 1 once it can be used.
uniform vec4 ground_far_area;
uniform float level_rise = 0.0; // How far the level has moved since the ground was read.
uniform float open_depth = 60.0;
uniform vec2 world_wrap = vec2(0.0); // Scene position to world position, wrapped at 4096 m.

float ground_weight(vec2 at, vec4 area) {
	vec2 away = abs(at - area.xy) / max(area.z, 1.0);
	return area.w * (1.0 - smoothstep(0.38, 0.46, max(away.x, away.y)));
}

float water_depth(vec2 at) {
	vec2 world = at + world_wrap;
	float near = ground_weight(at, ground_near_area);
	float depth = open_depth;
	if (near < 1.0) {
		float w = ground_weight(at, ground_far_area);
		if (w > 0.0) {
			depth = mix(depth, textureLod(ground_far, world / ground_far_area.z, 0.0).r + level_rise, w);
		}
	}
	if (near > 0.0) {
		depth = mix(depth, textureLod(ground_near, world / ground_near_area.z, 0.0).r + level_rise, near);
	}
	return depth;
}

const float SMOOTH_STEP = 3.0; // Metres between the depths that are averaged.

// Depth averaged over some 6 m round a place, and how it changes in x and z. The map is made of straight pieces;
// waves that followed it exactly would show its corners, and bunch up round every sharp piece of land.
vec3 smooth_depth(vec2 at, float here) {
	float w = water_depth(at + vec2(-SMOOTH_STEP, 0.0));
	float e = water_depth(at + vec2(SMOOTH_STEP, 0.0));
	float n = water_depth(at + vec2(0.0, -SMOOTH_STEP));
	float s = water_depth(at + vec2(0.0, SMOOTH_STEP));
	float nw = water_depth(at + vec2(-SMOOTH_STEP, -SMOOTH_STEP));
	float ne = water_depth(at + vec2(SMOOTH_STEP, -SMOOTH_STEP));
	float sw = water_depth(at + vec2(-SMOOTH_STEP, SMOOTH_STEP));
	float se = water_depth(at + vec2(SMOOTH_STEP, SMOOTH_STEP));
	return vec3((4.0 * here + 2.0 * (w + e + n + s) + nw + ne + sw + se) / 16.0,
			(2.0 * (e - w) + ne + se - nw - sw) / (8.0 * SMOOTH_STEP), (2.0 * (s - n) + sw + se - nw - ne) / (8.0 * SMOOTH_STEP));
}

// Swells: height, and slope in x and z. blur is the size (m) of detail that is too fine to draw here.
vec3 swell(vec2 at, float depth, float blur) {
	vec3 sum = vec3(0.0);
	vec2 world = at + world_wrap;
	vec4 turn = world.x * SWELL_X + world.y * SWELL_Z + SWELL_STARTS;
	vec4 broad = sin(turn);
	vec4 broad_x = cos(turn) * SWELL_X; // Its slopes.
	vec4 broad_z = cos(turn) * SWELL_Z;
	for (int i = 0; i < 6; i++) {
		vec4 w = waves[i];
		float k = length(w.xy);
		float a = w.z * smoothstep(0.0, 1.0, depth * k * 1.5) * (1.0 - smoothstep(0.8, 2.5, blur * k));
		vec4 bend = SWELL_MIX[i];
		vec4 vary = bend.wxyz * SWELL_VARY;
		float angle = dot(w.xy, at) + w.w + k * SWELL_BEND * dot(bend, broad);
		vec2 angle_grad = w.xy + k * SWELL_BEND * vec2(dot(bend, broad_x), dot(bend, broad_z));
		float shape = cos(angle) + wave_sharpness * cos(2.0 * angle);
		float size = 1.0 + dot(vary, broad);
		sum.x += a * size * shape;
		sum.yz -= a * size * (sin(angle) + 2.0 * wave_sharpness * sin(2.0 * angle)) * angle_grad;
		sum.yz += a * shape * vec2(dot(vary, broad_x), dot(vary, broad_z));
	}
	return sum;
}

// So a long beach does not move as one. Repeats every 4096 m.
float shore_variation(vec2 at) {
	vec2 p = (at + world_wrap) * 0.00153398079;
	return sin(p.x * 28.0 + 1.3 * sin(p.y * 17.0)) * sin(p.y * 24.0 + 1.7 * sin(p.x * 13.0));
}

float shore_profile(float angle) {
	float c = 0.5 + 0.5 * cos(angle + 0.6 * cos(angle)); // Steeper in front than behind.
	return c * c;
}

// The water's edge on the beach, as a height over the level: each wave runs up quickly at first, slows to a stop, and
// drains back more slowly. Every wave starts from the same low point, so each can be a different size. Its height
// comes from how far it may run on this slope, which keeps the speed of the edge lifelike on flat and steep shores.
float swash(vec2 at, float angle, float slope) {
	float turn = angle / TAU;
	float wave = floor(turn);
	float since = turn - wave;
	vec2 p = (at + world_wrap) * 0.00153398079;
	float size = 0.75 + 0.15 * sin(wave * TAU * 23.0 / 64.0) + 0.2 * sin(p.x * 173.0 + wave * TAU * 11.0 / 64.0) * sin(p.y * 151.0 + wave * TAU * 19.0 / 64.0);
	float up = 1.0 - since / 0.35;
	float down = (since - 0.35) / 0.65;
	float run = since < 0.35 ? 1.0 - up * up : 1.0 - down * down * (3.0 - 2.0 * down);
	return min(shore.x * 0.6, slope * swash_reach) * (size * run - 0.15);
}

// Waves that roll towards shallower water and run up the beach. Their speed follows from the depth, as in real
// shallow water, so the crests bend to follow the shore.
// Returns height, slope in x and z, and the angle (0 at the crest, growing after it has passed).
vec4 shore_wave(vec2 at, float depth, float blur) {
	if (shore.x <= 0.0 || depth > shore.w + 2.0 || depth < -2.5) {
		return vec4(0.0);
	}
	vec3 even = smooth_depth(at, depth);
	float root = sqrt(max(even.x, 0.0) + 0.25);
	float inland = max(-even.x, 0.0) * 0.35; // Reaches the inner end of a narrow inlet a little later.
	float vary = shore_variation(at);
	float angle = shore.y + shore.z * (root - inland) + vary * 2.5;
	vec2 angle_grad = even.x > 0.0 ? even.yz * shore.z * 0.5 / root : even.yz * shore.z * 0.35;
	float tight = length(even.yz) * shore.z * 0.5 / root; // Radians a metre.
	float a = shore.x * (1.0 + 0.3 * vary) * (1.0 - smoothstep(shore.w * 0.35, shore.w, even.x)) * (1.0 - smoothstep(shore.w, shore.w + 2.0, depth));
	a *= smoothstep(-2.5, -1.0, depth);
	a *= 1.0 - smoothstep(0.7, 2.2, tight); // Steep shores squeeze the waves together, so there they stay low.
	a *= 1.0 - smoothstep(0.35, 1.2, tight * blur); // Too narrow for the mesh or the screen here.
	float p = shore_profile(angle);
	float rise = (shore_profile(angle + SHORE_STEP) - p) / SHORE_STEP;
	float on_beach = 1.0 - smoothstep(0.05, 0.6, depth);
	float edge = swash(at, angle, length(even.yz)) * smoothstep(-2.5, -1.0, depth);
	return vec4(mix(a * (p - 0.3), edge, on_beach), a * rise * angle_grad * (1.0 - on_beach), angle);
}
#endif
