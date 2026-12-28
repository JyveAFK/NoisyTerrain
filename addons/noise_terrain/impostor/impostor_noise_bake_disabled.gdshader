shader_type spatial;
render_mode unshaded, cull_disabled;
// TreeImpostorBaker's noise pass: Perlin noise in the tree's own space, packed to 0-1.
#define BAKE_NOISE
#include "res://addons/noise_terrain/impostor/impostor_normal_bake.gdshaderinc"
