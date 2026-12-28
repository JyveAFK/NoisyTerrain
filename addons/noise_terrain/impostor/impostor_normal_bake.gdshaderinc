// The normal pass of TreeImpostorBaker (the two .gdshader files pick the face culling, copied
// from the tree's own material). The tree sits at the origin unrotated, so world space is the
// tree's own space. Godot flips NORMAL for back faces, so double-sided leaves face the camera.
// Alpha-cut leaves (alpha scissor in a StandardMaterial3D) keep their cut-outs.
// With SUN_SHADE defined it draws the numbers of TreeSunShade (CUSTOM0) instead, packed the same way.
// With BAKE_NOISE defined it draws noise, for the baker to work into the colours.

#include "res://addons/noise_terrain/impostor/tree_noise.gdshaderinc"

uniform sampler2D albedo_texture : source_color, hint_default_white;
uniform float alpha_cut = -1.0; // Below 0: no cut-out.
uniform float noise_scale = 16.0; // Lumps of noise to a unit of the tree's space.
uniform float normal_noise = 0.0; // How far noise tips the normals. 0 = not at all.

#ifdef SUN_SHADE
varying vec3 sun_reach;

void vertex() {
	sun_reach = CUSTOM0.xyz;
}
#endif

void fragment() {
	if (alpha_cut >= 0.0 && texture(albedo_texture, UV).a < alpha_cut) {
		discard;
	}
#ifdef BAKE_NOISE
	// Where this point is on the tree, so that every view has the same noise on the same leaf.
	vec3 spot = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz * noise_scale;
	vec3 packed = vec3(tree_noise(spot) * 0.7 + tree_noise(spot * 2.0 + 19.0) * 0.3) * 0.5 + 0.5;
#elif defined(SUN_SHADE)
	vec3 packed = clamp(sun_reach * 0.5 + 0.5, 0.0, 1.0);
#else
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (normal_noise > 0.0) {
		vec3 spot = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz * noise_scale;
		n = normalize(n + vec3(tree_noise(spot + 31.0), tree_noise(spot + 57.0), tree_noise(spot + 83.0)) * normal_noise);
	}
	vec3 packed = n * 0.5 + 0.5;
#endif
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// Compatibility stores what it is given; Forward+ and Mobile store sRGB. Store sRGB in both,
	// since the impostor shader reads the atlas as a colour (source_color).
	packed = mix(packed * 12.92, 1.055 * pow(packed, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), packed));
#endif
	ALBEDO = packed;
}
