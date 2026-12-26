shader_type spatial;
render_mode unshaded, cull_disabled;
// TreeImpostorBaker's sun pass: which parts of the tree the sun reaches (see TreeSunShade).
#define SUN_SHADE
#include "res://addons/noise_terrain/impostor/impostor_normal_bake.gdshaderinc"
