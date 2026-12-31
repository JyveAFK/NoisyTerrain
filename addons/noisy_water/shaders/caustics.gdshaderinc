#ifndef NOISY_WATER_CAUSTICS
#define NOISY_WATER_CAUSTICS
#include "patterns.gdshaderinc"

float caustic_lines(sampler2D lines, vec2 uv, vec4 offsets, float blend, float lod) {
	return mix(textureLod(lines, uv + offsets.xy, lod).r, textureLod(lines, uv + offsets.zw, lod).r, blend);
}

// Light gathered by the waves on the ground below, 0 to 1. at: world x and z on the ground. under: metres of water
// over it; the light blurs with depth. away: metres from the camera.
float caustic_light(sampler2D lines, vec2 at, vec4 time, float under, float away) {
	vec4 offsets;
	float blend;
	find_patch(at, 8.0, offsets, blend);
	at += vec2(sin(at.y * 0.7992039 + time.x * TAU), sin(at.x * 0.7010292 + time.y * TAU)) * 0.25; // Lines bend and breathe.
	float lod = max(log2(max(away, 0.1) * 0.2), 0.0) + clamp(under * 0.25 - 0.25, 0.0, 2.0);
	float a = caustic_lines(lines, TURN_A * at + time.zw, offsets, blend, lod);
	float b = caustic_lines(lines, TURN_B * at - time.wz, offsets.yxwz, blend, lod);
	float light = min(pow(min(a, b), 6.0) * 1.5, 1.0); // Only the lines themselves: blurred, they fade away.
	// Waves gather the light more in one place than in another.
	return light * mix(0.35, 1.3, smoothstep(0.2, 0.8, patch_noise(at + 100.0, 16.0)));
}
#endif
