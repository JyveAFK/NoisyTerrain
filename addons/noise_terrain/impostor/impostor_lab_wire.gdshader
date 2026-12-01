shader_type spatial;
render_mode cull_disabled, unshaded, wireframe, depth_test_disabled, fog_disabled;
// Impostor lab: the card outline.
#define LAB_WIRE
#include "res://addons/noise_terrain/impostor/impostor_lab_common.gdshaderinc"
