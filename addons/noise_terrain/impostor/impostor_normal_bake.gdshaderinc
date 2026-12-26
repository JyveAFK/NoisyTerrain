// The normal pass of TreeImpostorBaker (the two .gdshader files pick the face culling, copied
// from the tree's own material). The tree sits at the origin unrotated, so world space is the
// tree's own space. Godot flips NORMAL for back faces, so double-sided leaves face the camera.
// Alpha-cut leaves (alpha scissor in a StandardMaterial3D) keep their cut-outs.
// With SUN_SHADE defined it draws the numbers of TreeSunShade (CUSTOM0) instead, packed the same way.

uniform sampler2D albedo_texture : source_color, hint_default_white;
uniform float alpha_cut = -1.0; // Below 0: no cut-out.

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
#ifdef SUN_SHADE
	vec3 packed = clamp(sun_reach * 0.5 + 0.5, 0.0, 1.0);
#else
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 packed = n * 0.5 + 0.5;
#endif
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// Compatibility stores what it is given; Forward+ and Mobile store sRGB. Store sRGB in both,
	// since the impostor shader reads the atlas as a colour (source_color).
	packed = mix(packed * 12.92, 1.055 * pow(packed, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), packed));
#endif
	ALBEDO = packed;
}
