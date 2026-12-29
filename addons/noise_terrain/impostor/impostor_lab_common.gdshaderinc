// Impostor lab shaders (lit, flat, overdraw counter, wireframe) share this. Defines before the
// include pick the variant: LAB_OVERDRAW, LAB_WIRE, LAB_FLAT.

#include "res://addons/noise_terrain/impostor/tree_impostor.gdshaderinc"

uniform int drop_bands = 0; // Interior trees (INSTANCE_CUSTOM.x > 0.5) skip this many bottom slots...
uniform float drop_distance = 0.0; // ...beyond this distance from the camera.
uniform int slot_count = 1;
uniform vec3 wire_color : source_color = vec3(0.55, 1.0, 0.6);

varying flat vec4 cells;
varying flat vec2 cell2;
varying flat vec3 weights;
varying vec3 local;
varying flat float tint;
varying flat vec3 axis_x; // See imp_view_normal().
varying flat vec3 axis_y;

void vertex() {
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
	VERTEX = impostor_center + local * impostor_radius;
	NORMAL = normalize(d * 0.5 + vec3(0.0, 1.0, 0.0));
	tint = 0.85 + 0.3 * INSTANCE_CUSTOM.y;
	axis_x = MODEL_MATRIX[0].xyz;
	axis_y = MODEL_MATRIX[1].xyz;
	if (drop_bands > 0 && slot_count > 1 && INSTANCE_CUSTOM.x > 0.5 && int(UV.x + 0.5) < drop_bands
			&& distance(CAMERA_POSITION_WORLD, centre) > drop_distance) {
		VERTEX = vec3(0.0); // Collapsed: a zero-area triangle, never rasterised.
	}
}

void fragment() {
#ifdef LAB_WIRE
	ALBEDO = wire_color;
#else
	vec4 t = imp_sample(local, cells, cell2, weights);
	float a = (t.a - 0.5) / max(fwidth(t.a), 0.0001) + 0.5;
#ifdef LAB_OVERDRAW
	// One count per fragment the rasteriser produced (red) and per fragment the tree really
	// covers (green), in steps of 1/64 so a half-float target adds them up exactly.
	ALBEDO = vec3(1.0 / 64.0, a >= 0.5 ? 1.0 / 64.0 : 0.0, 0.0);
#else
	if (a < 0.5) {
	discard;
	}
	vec3 c = t.rgb / max(t.a, 0.001);
#ifdef LAB_FLAT
	ALBEDO = scene_colour(c);
#else
	ALBEDO = scene_colour(c * tint);
	if (impostor_normals) {
		NORMAL = imp_view_normal(imp_normal(local, cells, cell2, weights), axis_x, axis_y, VIEW_MATRIX);
	}
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
#endif
#endif
#endif
}
