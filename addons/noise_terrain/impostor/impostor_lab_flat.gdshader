shader_type spatial;
render_mode cull_disabled, unshaded;
// Impostor lab: baked colours only, for comparing with the real mesh.
#define LAB_FLAT
#include "res://addons/noise_terrain/impostor/impostor_lab_common.gdshaderinc"
