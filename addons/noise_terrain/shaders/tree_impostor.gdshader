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

varying flat vec3 tint;
varying flat vec2 fade; // Thin and share, together to save a varying.
varying flat vec3 axis_x; // The tree's own axes: in fragment() MODEL_MATRIX leaves out the turn of each tree.
varying flat vec3 axis_y;
varying flat vec4 cells;
varying flat vec2 cell2;
varying flat vec3 weights;
varying vec3 local;
varying flat vec4 sun_here; // Towards the sun in the tree's own space, and how much of its shade shows.
varying float sunlit;

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float m = tree_metric(base);
	float thin = tree_thin(m, INSTANCE_CUSTOM.x) * tree_fresh(INSTANCE_CUSTOM.x);
	float share = tree_model_share(m);
	fade = vec2(thin, share);
	sun_here = vec4(0.0);
	tint = tree_tint(INSTANCE_CUSTOM.y) * tree_patch(base);
	axis_x = MODEL_MATRIX[0].xyz;
	axis_y = MODEL_MATRIX[1].xyz;
	if (thin <= 0.0 || share >= 1.0) {
		VERTEX = vec3(0.0); // Hidden: collapse to a point so nothing is drawn.
	} else {
		vec3 centre = (MODEL_MATRIX * vec4(impostor_center, 1.0)).xyz;
		vec3 d = imp_view_dir(transpose(mat3(MODEL_MATRIX)) * (CAMERA_POSITION_WORLD - centre));
		if (impostor_sun) {
			sun_here = vec4(normalize(transpose(mat3(MODEL_MATRIX)) * tree_sun), tree_sun_shade_strength * tree_fake_share(-(VIEW_MATRIX * vec4(base, 1.0)).z));
		}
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
	float thin = fade.x;
	float share = fade.y;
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
	ALBEDO = scene_colour(tree_fade_colour(source_light(t.rgb) / max(t.a, 0.001) * tint, thin));
	if (impostor_normals) {
		NORMAL = imp_view_normal(imp_normal(local, cells, cell2, weights), axis_x, axis_y, VIEW_MATRIX);
	}
	sunlit = 1.0;
	if (sun_here.w > 0.0) {
		sunlit = tree_sun_light(imp_sun(local, cells, cell2, weights), sun_here.xyz, sun_here.w);
	}
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
}

void light() {
	DIFFUSE_LIGHT += tree_light(NORMAL, LIGHT, VIEW, ROUGHNESS, LIGHT_COLOR) * ATTENUATION * (LIGHT_IS_DIRECTIONAL ? sunlit : 1.0);
}
