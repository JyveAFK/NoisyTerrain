shader_type spatial;
render_mode cull_disabled, unshaded, blend_add, depth_draw_never, depth_test_disabled, fog_disabled;
// Impostor lab: counts fragments (see impostor_lab_common.gdshaderinc).
#define LAB_OVERDRAW
#include "res://addons/noise_terrain/impostor/impostor_lab_common.gdshaderinc"
