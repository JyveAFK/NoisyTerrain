// Smooth (Perlin) noise for trees, about -1 to 1 and 0 on average. For the colour patches of tree_fade.gdshaderinc.

// After pcg3d in "Hash Functions for GPU Rendering" by Jarzynski and Olano, see CREDITS.md.
vec3 tree_noise_slope(vec3 cell) {
	uvec3 v = uvec3(ivec3(cell)) * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return vec3(v >> 8u) / 8388607.5 - 1.0;
}

float tree_noise(vec3 p) {
	vec3 cell = floor(p);
	vec3 f = p - cell;
	vec3 w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float total = 0.0;
	for (int i = 0; i < 8; i++) {
		vec3 corner = vec3(float(i & 1), float((i >> 1) & 1), float((i >> 2) & 1));
		vec3 share = mix(1.0 - w, w, corner);
		total += share.x * share.y * share.z * dot(tree_noise_slope(cell + corner), f - corner);
	}
	return clamp(total * 1.5, -1.0, 1.0);
}
