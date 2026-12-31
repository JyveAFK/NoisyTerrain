shader_type canvas_item;
render_mode blend_disabled, unshaded;
// Turns the packed ripples into what the water reads: slope in rg (as a signed square root, for fine steps near
// level) and height in b. Plain numbers, so the water can sample it smoothly.

uniform sampler2D ripples : filter_nearest, repeat_disable;
uniform ivec2 grid = ivec2(256);
uniform float square = 0.125;

float height(ivec2 p) {
	vec2 v = texelFetch(ripples, clamp(p, ivec2(0), grid - 1), 0).rg;
	if (v.x + v.y == 0.0) {
		return 0.0; // Never drawn.
	}
	return (floor(v.x * 255.0 + 0.5) * 256.0 + floor(v.y * 255.0 + 0.5) - 32768.0) / 32767.0 * 0.5;
}

void fragment() {
	ivec2 p = ivec2(UV * vec2(grid));
	vec2 slope = vec2(height(p + ivec2(1, 0)) - height(p - ivec2(1, 0)), height(p + ivec2(0, 1)) - height(p - ivec2(0, 1))) / (2.0 * square);
	slope = clamp(slope, vec2(-1.0), vec2(1.0));
	vec3 v = vec3(sign(slope) * sqrt(abs(slope)), clamp(height(p) / 0.25, -1.0, 1.0));
	COLOR = vec4((v * 127.0 + 128.0) / 255.0, 1.0);
}
