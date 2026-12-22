shader_type spatial;
render_mode cull_disabled;
// Distant trees as octahedral impostors baked from the tree model (see TreeImpostorBaker and
// impostor/tree_impostor.gdshaderinc). Takes the place of tree_billboard.gdshader when
// NoiseTerrain.impostor_layout is not OFF: same fades, but the card is cut to the tree's
// silhouette for the view nearest the camera (bands or triangles), it turns with the tree and
// shows it from above as well as from the side.

#include "tree_fade.gdshaderinc"
#include "tree_fresh.gdshaderinc"
#include "res://addons/noise_terrain/impostor/tree_impostor.gdshaderinc"

varying flat float tint;
varying flat float thin;
varying flat float share;
varying flat vec4 cells;
varying flat vec2 cell2;
varying flat vec3 weights;
varying vec3 local;

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float m = tree_metric(base);
	thin = tree_thin(m, INSTANCE_CUSTOM.x) * tree_fresh(INSTANCE_CUSTOM.x);
	share = tree_model_share(m);
	tint = 0.75 + 0.5 * INSTANCE_CUSTOM.y;
	if (thin <= 0.0 || share >= 1.0) {
		VERTEX = vec3(0.0); // Hidden: collapse to a point so nothing is drawn.
	} else {
		vec3 centre = (MODEL_MATRIX * vec4(impostor_center, 1.0)).xyz;
		vec3 d = imp_view_dir(transpose(mat3(MODEL_MATRIX)) * (CAMERA_POSITION_WORLD - centre));
		vec4 fc;
		vec2 fc2;
		vec3 fw;
		imp_frames(d, fc, fc2, fw);
		cells = fc;
		cell2 = fc2;
		weights = fw;
		local = imp_card_point(d, imp_corner(UV, imp_layout_frame(d)));
		VERTEX = (impostor_center + local * impostor_radius) * tree_grow(m) * tree_fade_scale(thin);
		VERTEX.y += tree_ride(INSTANCE_CUSTOM) / length(MODEL_MATRIX[1].xyz);
		NORMAL = normalize(d * 0.5 + vec3(0.0, 1.0, 0.0));
	}
}

void fragment() {
	// The card takes exactly the pixels the model gives up, so the swap is a dissolve.
	if (tree_dither(FRAGCOORD.xy) < share || tree_dither(FRAGCOORD.yx + 7.0) >= tree_fade_cover(thin)) {
		discard;
	}
	vec4 t = imp_sample(local, cells, cell2, weights);
	// Sharpen the alpha edge so distant (mipmapped) impostors keep their shape.
	float a = (t.a - 0.5) / max(fwidth(t.a), 0.0001) + 0.5;
	if (a < 0.5) {
		discard;
	}
	ALBEDO = tree_fade_colour(t.rgb / max(t.a, 0.001) * tint, thin);
	if (impostor_normals) {
		NORMAL = imp_view_normal(imp_normal(local, cells, cell2, weights), MODEL_MATRIX, VIEW_MATRIX);
	}
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
}
