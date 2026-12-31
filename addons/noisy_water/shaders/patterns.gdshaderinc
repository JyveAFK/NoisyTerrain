#ifndef NOISY_WATER_PATTERNS
#define NOISY_WATER_PATTERNS
// Hides that textures repeat. The world is divided in soft-edged patches, and each reads the texture from a place
// of its own. Layers are also turned against each other, by matrices of whole 256ths: that way a
// layer still fits where world positions wrap, at 4096 m.

const mat2 TURN_A = mat2(vec2(0.21875, -0.125), vec2(0.125, 0.21875)); // 30 degrees, 4.0 m a repeat.
const mat2 TURN_B = mat2(vec2(0.0703125, 0.0859375), vec2(-0.0859375, 0.0703125)); // 51 degrees the other way, 9.0 m.

float patch_hash(ivec2 p, int wrap) {
	uvec2 q = uvec2(p & ivec2(wrap - 1)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	n = (n ^ (n >> 16u)) * 2246822519u;
	return float((n ^ (n >> 13u)) & 65535u) / 65535.0;
}

// Smooth noise in squares of the given size: 4096 m divided by a power of two.
float patch_noise(vec2 world, float square) {
	int wrap = int(4096.0 / square + 0.5);
	vec2 p = world / square;
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(patch_hash(i, wrap), patch_hash(i + ivec2(1, 0), wrap), f.x), mix(patch_hash(i + ivec2(0, 1), wrap), patch_hash(i + ivec2(1, 1), wrap), f.x), f.y);
}

// Two offsets into a texture, and how much of the second to use. square: as for patch_noise(); patches are about that size.
void find_patch(vec2 world, float square, out vec4 offsets, out float blend) {
	float k = patch_noise(world, square) * 8.0;
	float i = floor(k);
	offsets = fract(vec4(0.754877666, 0.569840291, 0.754877666, 0.569840291) * vec4(i, i, i + 1.0, i + 1.0));
	blend = smoothstep(0.35, 0.65, k - i);
}

// The slope in a normal map, read in patches.
vec2 patched_slope(sampler2D normals, vec2 uv, vec2 world, float square) {
	vec4 offsets;
	float blend;
	find_patch(world, square, offsets, blend);
	vec2 dx = dFdx(uv); // The offsets jump, so the size of a pixel must come from before them.
	vec2 dy = dFdy(uv);
	return mix(textureGrad(normals, uv + offsets.xy, dx, dy).xy, textureGrad(normals, uv + offsets.zw, dx, dy).xy, blend) - 0.5;
}
#endif
