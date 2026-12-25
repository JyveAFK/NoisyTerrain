shader_type texture_blit;
render_mode blend_disabled; // Compatibility blends by alpha without it.
// Turns the output of surface_noise.gdshader into the two packed textures of a layer (see surface_library.gd):
// 0 = square root of the colour, height. 1 = slope x, slope z, roughness, cavity (1 = open, 0 = deep in a gap).

uniform int size = 1024;
uniform sampler2D shape : repeat_enable, filter_linear;
uniform sampler2D gradient : repeat_disable, filter_linear;

float height_at(vec2 uv) {
	return textureLod(shape, uv, 0.0).r;
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void blit() {
	float px = 1.0 / float(size);
	float h = height_at(UV);
	// How far the surroundings stand above this spot, in two rings.
	float shut = 0.0;
	for (int i = 0; i < 16; i++) {
		float angle = float(i) * TAU / 16.0;
		vec2 way = vec2(cos(angle), sin(angle));
		shut += max(height_at(UV + way * 5.0 / 1024.0) - h, 0.0) + max(height_at(UV + way * 14.0 / 1024.0) - h, 0.0) * 0.7;
	}
	float cavity = 1.0 / (1.0 + shut * 0.45);
	vec4 s = textureLod(shape, UV, 0.0);
	vec3 colour = to_linear(textureLod(gradient, vec2(s.g, 0.5), 0.0).rgb);
	// Rise of the 0 to 1 height over one width of the texture.
	vec2 slope = 0.5 * float(size) * vec2(height_at(UV + vec2(px, 0.0)) - height_at(UV - vec2(px, 0.0)),
			height_at(UV + vec2(0.0, px)) - height_at(UV - vec2(0.0, px)));
	COLOR0 = vec4(sqrt(clamp(colour, 0.0, 1.0)), h);
	COLOR1 = vec4(slope, s.b, cavity);
}
