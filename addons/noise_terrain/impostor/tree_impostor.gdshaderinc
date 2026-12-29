// Octahedral tree impostor (upper hemisphere), shared by the terrain's impostor shader and the
// impostor lab. TreeImpostorBaker renders the tree from views x views directions folded into a
// square (hemi-octahedral mapping) and fits a card layout per view: a full quad, a tight quad,
// N stacked bands or K triangles. The layout texture holds, for every view, each slot's four
// corners in tile space (0-1, v up); the vertex shader reads the corners of the view nearest
// the camera, so the card hugs that view's silhouette. An empty slot has all four corners on
// one point, so it is a zero-area triangle the rasteriser drops at no cost.
//
// The mesh: UV.x = slot, UV.y = corner (0-3). Quads use corners 0 2 1 / 0 3 2, triangles 0 2 1
// (clockwise from the camera, Godot's front face).

#include "res://addons/noise_terrain/shaders/colour.gdshaderinc"

uniform sampler2D impostor_atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D impostor_layout : filter_nearest, repeat_disable;
uniform float impostor_views = 8.0;
uniform vec3 impostor_center = vec3(0.0, 0.5, 0.0);
uniform float impostor_radius = 0.6;
uniform bool impostor_blend = true; // Blend the three nearest views (else nearest only).
// The tree's normals for every view (its own space, packed to 0-1, premultiplied), if baked.
uniform sampler2D impostor_normal_atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform bool impostor_normals = false;
// Which parts of the tree the sun reaches (see TreeSunShade; packed like the normals), if baked.
uniform sampler2D impostor_sun_atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform bool impostor_sun = false;

vec2 imp_oct_encode(vec3 d) {
	d /= abs(d.x) + abs(d.y) + abs(d.z);
	return vec2(d.x + d.z, d.x - d.z) * 0.5 + 0.5;
}

vec3 imp_oct_decode(vec2 uv) {
	vec2 p = uv * 2.0 - 1.0;
	float x = (p.x + p.y) * 0.5;
	float z = (p.x - p.y) * 0.5;
	return normalize(vec3(x, 1.0 - abs(x) - abs(z), z));
}

// The card's right and up for a view direction (towards the camera). Matches the bake camera.
void imp_basis(vec3 d, out vec3 r, out vec3 u) {
	vec3 up0 = abs(d.y) > 0.999 ? vec3(0.0, 0.0, -1.0) : vec3(0.0, 1.0, 0.0);
	r = normalize(cross(up0, d));
	u = cross(d, r);
}

// View direction in the tree's own space, clamped to the upper hemisphere.
vec3 imp_view_dir(vec3 to_camera_local) {
	vec3 d = to_camera_local;
	d.y = max(d.y, 0.0);
	return normalize(d + vec3(0.0, 0.0001, 0.0));
}

// The frames to sample (two cells packed in f_cells, one in f_cell2) and their weights. Nearest only when not blending.
void imp_frames(vec3 d, out vec4 f_cells, out vec2 f_cell2, out vec3 f_weights) {
	float g = impostor_views;
	vec2 p = imp_oct_encode(d) * g;
	if (impostor_blend) {
		vec2 f = p - 0.5;
		vec2 b = floor(f);
		vec2 fr = f - b;
		vec2 c0;
		vec2 c1;
		vec2 c2;
		if (fr.x + fr.y < 1.0) {
			c0 = b;
			c1 = b + vec2(1.0, 0.0);
			c2 = b + vec2(0.0, 1.0);
			f_weights = vec3(1.0 - fr.x - fr.y, fr.x, fr.y);
		} else {
			c0 = b + vec2(1.0, 1.0);
			c1 = b + vec2(0.0, 1.0);
			c2 = b + vec2(1.0, 0.0);
			f_weights = vec3(fr.x + fr.y - 1.0, 1.0 - fr.x, 1.0 - fr.y);
		}
		f_cells = clamp(vec4(c0, c1), 0.0, g - 1.0);
		f_cell2 = clamp(c2, 0.0, g - 1.0);
	} else {
		vec2 n = clamp(floor(p), 0.0, g - 1.0);
		f_cells = vec4(n, n);
		f_cell2 = n;
		f_weights = vec3(1.0, 0.0, 0.0);
	}
}

// The layout frame (nearest view) for a direction.
int imp_layout_frame(vec3 d) {
	int g = int(impostor_views + 0.5);
	ivec2 n = clamp(ivec2(floor(imp_oct_encode(d) * impostor_views)), ivec2(0), ivec2(g - 1));
	return n.y * g + n.x;
}

// This vertex's corner in tile space (0-1, v up).
vec2 imp_corner(vec2 slot_corner, int frame) {
	int slot = int(slot_corner.x + 0.5);
	int corner = int(slot_corner.y + 0.5);
	vec4 t = texelFetch(impostor_layout, ivec2(slot * 2 + corner / 2, frame), 0);
	return (corner % 2 == 0) ? t.xy : t.zw;
}

// Card point in the tree's space, relative to the centre and in radius units.
vec3 imp_card_point(vec3 d, vec2 corner) {
	vec3 r;
	vec3 u;
	imp_basis(d, r, u);
	return r * (corner.x * 2.0 - 1.0) + u * (corner.y * 2.0 - 1.0);
}

// Where a point on the card falls in one view's tile of the atlas; off the tile gives x < 0.
vec2 imp_cell_uv(vec2 cell, vec3 f_local) {
	vec3 d = imp_oct_decode((cell + 0.5) / impostor_views);
	vec3 r;
	vec3 u;
	imp_basis(d, r, u);
	vec2 uv = vec2(dot(f_local, r), dot(f_local, u)) * 0.5 + 0.5;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec2(-1.0);
	}
	return (cell + vec2(uv.x, 1.0 - uv.y)) / impostor_views;
}

// One view's texel as light, before views are blended: Compatibility leaves the atlases in sRGB.
vec4 imp_light(vec4 s) {
	return vec4(source_light(s.rgb), s.a);
}

// The atlas is premultiplied (baked over clear black), so colour = rgb / a, in light (see scene_colour()).
vec4 imp_sample_cell(vec2 cell, vec3 f_local) {
	vec2 uv = imp_cell_uv(cell, f_local);
	return uv.x < 0.0 ? vec4(0.0) : imp_light(texture(impostor_atlas, uv));
}

vec4 imp_sample(vec3 f_local, vec4 f_cells, vec2 f_cell2, vec3 f_weights) {
	vec4 s = imp_sample_cell(f_cells.xy, f_local) * f_weights.x;
	if (f_weights.y > 0.0) {
		s += imp_sample_cell(f_cells.zw, f_local) * f_weights.y;
	}
	if (f_weights.z > 0.0) {
		s += imp_sample_cell(f_cell2, f_local) * f_weights.z;
	}
	return s;
}

vec4 imp_sample_normal_cell(vec2 cell, vec3 f_local) {
	vec2 uv = imp_cell_uv(cell, f_local);
	return uv.x < 0.0 ? vec4(0.0) : imp_light(texture(impostor_normal_atlas, uv));
}

// The tree's normal here, in its own space, blended over the same views as the colour.
vec3 imp_normal(vec3 f_local, vec4 f_cells, vec2 f_cell2, vec3 f_weights) {
	vec4 s = imp_sample_normal_cell(f_cells.xy, f_local) * f_weights.x;
	if (f_weights.y > 0.0) {
		s += imp_sample_normal_cell(f_cells.zw, f_local) * f_weights.y;
	}
	if (f_weights.z > 0.0) {
		s += imp_sample_normal_cell(f_cell2, f_local) * f_weights.z;
	}
	return normalize(s.rgb / max(s.a, 0.001) * 2.0 - 1.0 + vec3(0.0, 0.0001, 0.0));
}

vec4 imp_sample_sun_cell(vec2 cell, vec3 f_local) {
	vec2 uv = imp_cell_uv(cell, f_local);
	return uv.x < 0.0 ? vec4(0.0) : imp_light(texture(impostor_sun_atlas, uv));
}

// The numbers of TreeSunShade here, blended over the same views as the colour.
vec3 imp_sun(vec3 f_local, vec4 f_cells, vec2 f_cell2, vec3 f_weights) {
	vec4 s = imp_sample_sun_cell(f_cells.xy, f_local) * f_weights.x;
	if (f_weights.y > 0.0) {
		s += imp_sample_sun_cell(f_cells.zw, f_local) * f_weights.y;
	}
	if (f_weights.z > 0.0) {
		s += imp_sample_sun_cell(f_cell2, f_local) * f_weights.z;
	}
	return s.rgb / max(s.a, 0.001) * 2.0 - 1.0;
}

// View-space NORMAL for the fragment shader from the tree's own-space normal. axis_x and axis_y are the
// first two columns of MODEL_MATRIX as vertex() sees it: in fragment() a MultiMesh's MODEL_MATRIX is the node's
// only, without each tree's own turn, and would light every tree from another side.
vec3 imp_view_normal(vec3 n_local, vec3 axis_x, vec3 axis_y, mat4 view) {
	vec3 x = normalize(axis_x);
	vec3 y = normalize(axis_y);
	return normalize((view * vec4(mat3(x, y, cross(x, y)) * n_local, 0.0)).xyz);
}
