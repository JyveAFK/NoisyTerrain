shader_type spatial;
render_mode unshaded, cull_disabled;
// TreeImpostorBaker's normal pass: the surface normal in the tree's own space, packed to 0-1.
#include "res://addons/noise_terrain/impostor/impostor_normal_bake.gdshaderinc"
