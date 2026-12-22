// Used by the terrain and tree shaders: eases a cell's ground between its own shape and that of
// a coarser cell (NoiseTerrain.swap_style = EASE). See NoiseTerrainSwap.
uniform float swap_clock = 0.0; // Seconds, from NoiseTerrain.
uniform float swap_seconds = 0.5;

// x, y: the shape it comes from and goes to, in levels coarser than the cell (0 = its own).
// z: when it began.
instance uniform vec3 cell_ease = vec3(0.0, 0.0, -100.0);

float swap_progress(float start) {
	return smoothstep(0.0, 1.0, (swap_clock - start) / swap_seconds);
}

// The value stored for a shape 1 to 4 levels coarser, or 0 for the cell's own.
float shape_value(vec4 stored, float levels) {
	return levels < 0.5 ? 0.0 : (levels < 1.5 ? stored.x : (levels < 2.5 ? stored.y : (levels < 3.5 ? stored.z : stored.w)));
}
