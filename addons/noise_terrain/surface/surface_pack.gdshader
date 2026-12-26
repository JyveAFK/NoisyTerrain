shader_type texture_blit;
render_mode blend_disabled; // Compatibility blends by alpha without it.
// Turns the output of surface_noise.gdshader into the two packed textures of a layer (see surface_library.gd):
// one = square root of the colour, height. Two = slope x, slope z, roughness, cavity (1 = open, 0 = deep in a gap).
// They are drawn one after the other. OpenGL ES and browsers can only read back 8 bits, so the second is drawn as bytes.

uniform int size = 1024;
uniform sampler2D shape : repeat_enable, filter_nearest; // Not every browser can smooth full floats.
uniform bool relief_bytes = false; // Second pass: the relief as the bytes of half floats, twice as wide.
uniform sampler2D gradient : repeat_disable, filter_linear;

float height_at(vec2 uv) {
	return textureLod(shape, uv, 0.0).r;
}

float smooth_height(vec2 uv) {
	vec2 at = uv * float(size) - 0.5;
	vec2 f = fract(at);
	vec2 corner = (floor(at) + 0.5) / float(size);
	float px = 1.0 / float(size);
	return mix(mix(height_at(corner), height_at(corner + vec2(px, 0.0)), f.x),
			mix(height_at(corner + vec2(0.0, px)), height_at(corner + vec2(px, px)), f.x), f.y);
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

// The 16 bits of a half float. Desktop OpenGL 3.3 has no packHalf2x16().
uint half_bits(float value) {
	uint bits = floatBitsToUint(clamp(value, -65000.0, 65000.0));
	uint sign_bit = (bits >> 16u) & 32768u;
	bits &= 2147483647u;
	return abs(value) < 0.0001 ? 0u : sign_bit | ((bits - 939524096u + 4096u) >> 13u);
}

void blit() {
	vec2 uv = UV;
	int column = 0;
	if (relief_bytes) {
		column = int(floor(UV.x * float(size) * 2.0));
		uv.x = (float(column >> 1) + 0.5) / float(size);
	}
	float px = 1.0 / float(size);
	float h = height_at(uv);
	// How far the surroundings stand above this spot, in two rings.
	float shut = 0.0;
	for (int i = 0; i < 16; i++) {
		float angle = float(i) * TAU / 16.0;
		vec2 way = vec2(cos(angle), sin(angle));
		shut += max(smooth_height(uv + way * 5.0 / 1024.0) - h, 0.0) + max(smooth_height(uv + way * 14.0 / 1024.0) - h, 0.0) * 0.7;
	}
	float cavity = 1.0 / (1.0 + shut * 0.45);
	vec4 s = textureLod(shape, uv, 0.0);
	vec3 colour = to_linear(textureLod(gradient, vec2(s.g, 0.5), 0.0).rgb);
	// Rise of the 0 to 1 height over one width of the texture.
	vec2 slope = 0.5 * float(size) * vec2(height_at(uv + vec2(px, 0.0)) - height_at(uv - vec2(px, 0.0)),
			height_at(uv + vec2(0.0, px)) - height_at(uv - vec2(0.0, px)));
	if (relief_bytes) {
		vec2 two = (column & 1) == 0 ? slope : vec2(s.b, cavity);
		uint bits = half_bits(two.x) | (half_bits(two.y) << 16u);
		COLOR0 = vec4(uvec4(bits, bits >> 8u, bits >> 16u, bits >> 24u) & uvec4(255u)) / 255.0;
	} else {
		COLOR0 = vec4(sqrt(clamp(colour, 0.0, 1.0)), h);
	}
	COLOR1 = vec4(0.0);
}
