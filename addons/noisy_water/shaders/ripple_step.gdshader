shader_type canvas_item;
render_mode blend_disabled, unshaded;
// One step of the ripples, from the step before it, which is in another viewport.
// Heights are packed in two 8-bit channels each: now in rg, one step ago in ba. That works on every device.

uniform sampler2D last_step : filter_nearest, repeat_disable;
uniform ivec2 grid = ivec2(256);
uniform ivec2 scroll = ivec2(0); // Squares the area has moved since the last step.
uniform float speed = 0.2; // (wave speed * step time / square size) squared, at most 0.5.
uniform float keep = 0.995;
uniform bool reset = true;
uniform bool walls = false; // Ripples bounce off the edges (a pool), or fade away there.
uniform float square = 0.125; // Metres.
uniform vec4 pushes[32]; // Pairs of was and is: x, z (m from the corner), size (m), water pushed aside (m).
uniform int push_count = 0;

const float RANGE = 0.5; // Highest ripple (m).

float unpack(vec2 v) {
	if (v.x + v.y == 0.0) {
		return 0.0; // Never drawn, as when the first step fell in a frame that was skipped.
	}
	return (floor(v.x * 255.0 + 0.5) * 256.0 + floor(v.y * 255.0 + 0.5) - 32768.0) / 32767.0 * RANGE;
}

vec2 pack(float h) {
	float n = clamp(floor(h / RANGE * 32767.0 + 0.5) + 32768.0, 0.0, 65535.0);
	float high = floor(n / 256.0);
	return vec2(high, n - high * 256.0) / 255.0;
}

vec4 read(ivec2 p) {
	if (walls) {
		p = clamp(p, ivec2(0), grid - 1);
	} else {
		p += scroll;
		if (p.x < 0 || p.y < 0 || p.x >= grid.x || p.y >= grid.y) {
			return vec4(pack(0.0), pack(0.0));
		}
	}
	return texelFetch(last_step, p, 0);
}

void fragment() {
	ivec2 p = ivec2(UV * vec2(grid));
	if (reset) {
		COLOR = vec4(pack(0.0), pack(0.0));
	} else {
		vec4 here = read(p);
		float now = unpack(here.rg);
		float before = unpack(here.ba);
		float round_it = unpack(read(p + ivec2(1, 0)).rg) + unpack(read(p - ivec2(1, 0)).rg)
				+ unpack(read(p + ivec2(0, 1)).rg) + unpack(read(p - ivec2(0, 1)).rg);
		float next = now + (now - before) * keep + (round_it - 4.0 * now) * speed;
		next *= 0.9995;
		vec2 metres = (vec2(p) + 0.5) * square;
		for (int i = 0; i < push_count; i++) {
			vec4 push = pushes[i];
			vec2 off = (metres - push.xy) / push.z;
			float amount = push.w * exp(-2.0 * dot(off, off));
			next += (i & 1) == 0 ? amount : -amount;
		}
		if (!walls) {
			vec2 at = (vec2(p) + 0.5) / vec2(grid);
			vec2 edge = smoothstep(vec2(0.0), vec2(0.08), at) * smoothstep(vec2(0.0), vec2(0.08), 1.0 - at);
			next *= mix(0.9, 1.0, edge.x * edge.y);
		}
		COLOR = vec4(pack(next), here.rg);
	}
}
