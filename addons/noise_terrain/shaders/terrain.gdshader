shader_type spatial;
// Colours the ground from height, slope and the climate values stored per vertex
// (COLOR.r = moisture, COLOR.g = forest cover; COLOR.b is spare, see
// NoiseTerrainSettings.ground_extra; COLOR.a = farm fields, if there are any), and adds the cloud shadows.
// Where there is forest, the ground gets a darker forest-floor tint at every distance, and
// takes on the canopy colour as the trees thin out with distance (see tree_fade.gdshaderinc).

#include "colour.gdshaderinc"
#include "clouds.gdshaderinc"
#include "tree_fade.gdshaderinc"
#include "cell_ease.gdshaderinc"
#include "fields.gdshaderinc"
#include "wet.gdshaderinc"

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float sea_level = 0.0;
uniform float snow_line = 1650.0;
uniform vec3 sun_direction = vec3(0.3, 0.8, 0.3); // Towards the sun.
uniform float cloud_shadow_strength : hint_range(0.0, 1.0) = 0.65;

uniform vec3 desert_color_a : source_color = vec3(0.80, 0.52, 0.33);
uniform vec3 desert_color_b : source_color = vec3(0.87, 0.68, 0.45);
uniform vec3 beach_color : source_color = vec3(0.84, 0.78, 0.60);
uniform vec3 grass_dry_color : source_color = vec3(0.50, 0.47, 0.25);
uniform vec3 grass_lush_color : source_color = vec3(0.24, 0.40, 0.13);
uniform vec3 forest_color : source_color = vec3(0.09, 0.19, 0.07); // Canopy seen from afar.
uniform float forest_floor_strength : hint_range(0.0, 1.0) = 0.85;
uniform vec3 rock_color : source_color = vec3(0.36, 0.33, 0.30);
uniform vec3 rock_dry_color : source_color = vec3(0.55, 0.33, 0.22);
uniform vec3 snow_color : source_color = vec3(0.93, 0.95, 0.98);

#ifdef SURFACE_DETAIL
// NoiseTerrain includes surface_lookup.gdshaderinc above, if its `surface` is set.
uniform int surface_debug = 0; // The order of DebugView in noise_terrain_surface.gd.
#endif

varying vec3 world_pos;
varying vec3 world_normal;
varying float sun_shade;
varying float under_trees; // Shade from the trees round this point.
varying float wet_gloss; // How much the sun shines back from wet ground, and how smooth that is.
varying float wet_rough;
varying float tree_shadow; // Long shadows of trees, for past the real ones.

// How many levels coarser the shown cell across each edge is (z-, z+, x-, x+); set per cell
// by NoiseTerrain. Each edge has 8 numbers of 4 bits, one for every eighth of it. Edge points move
// onto the coarser cell's edge (CUSTOM0 holds the moves for 1 to 4 levels, CUSTOM2 for 5 to 8, UV.x
// which edge the point is on and how far along it, or which corner it is), so no crack or skirt
// wall shows.
instance uniform ivec4 edge_drop = ivec4(0);
// The same before the last change, and when that was, for each eighth of the four edges: they ease
// from one to the other.
instance uniform ivec4 edge_from = ivec4(0);
instance uniform vec4 edge_start_0 = vec4(-100.0);
instance uniform vec4 edge_start_1 = vec4(-100.0);
instance uniform vec4 edge_start_2 = vec4(-100.0);
instance uniform vec4 edge_start_3 = vec4(-100.0);
instance uniform vec4 edge_start_4 = vec4(-100.0);
instance uniform vec4 edge_start_5 = vec4(-100.0);
instance uniform vec4 edge_start_6 = vec4(-100.0);
instance uniform vec4 edge_start_7 = vec4(-100.0);

#ifdef SWAP_FADE
// x: 1 fading in, -1 fading out, 0 neither. y: when it began.
instance uniform vec2 cell_fade = vec2(0.0);
// Which of the 16 x 16 pieces of the cell are drawn, a bit each, and how wide they are (0 = draw all).
instance uniform ivec4 pieces_low = ivec4(0);
instance uniform ivec4 pieces_high = ivec4(0);
instance uniform float piece_size = 0.0;
varying vec2 in_cell; // Metres from the cell's corner.
#endif

float edge_start(int e, int part) {
	vec4 starts = part < 4
			? (part < 2 ? (part == 0 ? edge_start_0 : edge_start_1) : (part == 2 ? edge_start_2 : edge_start_3))
			: (part < 6 ? (part == 4 ? edge_start_4 : edge_start_5) : (part == 6 ? edge_start_6 : edge_start_7));
	return starts[e];
}

// Ground normal (x, z) and forest cover of a coarser shape at this point, packed in 8 bits each by
// NoiseTerrain._coarser_shapes(). Returns the cell's own for its own shape, or if none is stored.
vec4 shape_look(vec4 stored, float levels, vec4 own) {
	float v = shape_value(stored, levels);
	if (v < 0.5) {
		return own;
	}
	float nx = floor(v / 65536.0) / 127.0 - 1.0;
	float nz = floor(mod(v, 65536.0) / 256.0) / 127.0 - 1.0;
	return vec4(nx, sqrt(max(1.0 - nx * nx - nz * nz, 0.0)), nz, mod(v, 256.0) / 255.0);
}

void vertex() {
	under_trees = UV.y;
	tree_shadow = UV2.x;
	if (UV.y > 0.0 || UV2.x > 0.0) { // UV2.y holds three whole numbers: level, shade left, shadow left.
		float m = tree_metric((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
		float level = floor(UV2.y / 65536.0);
		float shade_left = floor(mod(UV2.y, 65536.0) / 256.0) / 255.0;
		float shadow_left = mod(UV2.y, 256.0) / 255.0;
		under_trees = tree_shade_left(UV.y, shade_left, level, m);
		tree_shadow = tree_shade_left(UV2.x, shadow_left, level, m);
	}
#ifdef SWAP_FADE
	in_cell = VERTEX.xz;
#endif
	int edge = int(UV.x);
	if (edge > 0) {
		int e = edge - 1;
		int part = min(int(fract(UV.x) / 0.875 * 8.0 + 0.01), 7);
		if (edge > 4) { // A corner, which has two edges: the coarser one counts, or the one that changed last.
			int row = (edge - 5) & 1;
			int column = (edge - 5) >> 1;
			e = row;
			part = column * 7;
			int drop = (edge_drop[e] >> (part * 4)) & 15;
			int other = (edge_drop[2 + column] >> (row * 28)) & 15;
			if (other > drop || (other == drop && edge_start(2 + column, row * 7) > edge_start(e, part))) {
				e = 2 + column;
				part = row * 7;
			}
		}
		int to = (edge_drop[e] >> (part * 4)) & 15;
		int from = (edge_from[e] >> (part * 4)) & 15;
		float move = to > 4 ? CUSTOM2[to - 5] : (to > 0 ? CUSTOM0[to - 1] : 0.0);
		if (from != to) {
			float old = from > 4 ? CUSTOM2[from - 5] : (from > 0 ? CUSTOM0[from - 1] : 0.0);
			move = mix(old, move, swap_progress(edge_start(e, part)));
		}
		VERTEX.y += move;
	}
	float eased = swap_progress(cell_ease.z);
	if (cell_ease.x + cell_ease.y * eased > 0.0 && (eased < 1.0 || cell_ease.y > 0.0)) {
		if (edge == 0) {
			VERTEX.y += mix(shape_value(CUSTOM0, cell_ease.x), shape_value(CUSTOM0, cell_ease.y), eased);
		}
		vec4 own = vec4(NORMAL, COLOR.g);
		vec4 look = mix(shape_look(CUSTOM1, cell_ease.x, own), shape_look(CUSTOM1, cell_ease.y, own), eased);
		NORMAL = normalize(look.xyz);
		COLOR.g = look.w;
	}
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
#ifdef SWAP_FADE
	if (piece_size > 0.0) {
		ivec2 piece = clamp(ivec2(in_cell / piece_size), ivec2(0), ivec2(15));
		int number = piece.y * 16 + piece.x;
		int word = number >> 5;
		int bits = word < 4 ? pieces_low[word] : pieces_high[word - 4];
		if (((bits >> (number & 31)) & 1) == 0) {
			discard;
		}
	}
	if (cell_fade.x != 0.0) {
		// The new ground takes exactly the pixels the old gives up.
		bool taken = tree_dither(FRAGCOORD.xy) < swap_progress(cell_fade.y);
		if (taken != (cell_fade.x > 0.0)) {
			discard;
		}
	}
#endif
	vec3 n = normalize(world_normal);
	vec2 xz = world_pos.xz;
	float dist = length(VERTEX);
	float n_fine = texture(detail_noise, xz / 16.0).r;
	float n_mid = texture(detail_noise, xz / 128.0).r;
	float n_big = texture(detail_noise, xz / 1024.0).r;

#ifdef SURFACE_DETAIL
	vec3 n_land = n;
	vec4 detail;
	vec4 relief;
	float detail_level;
	float detailed = surface_sample(xz, detail, relief, detail_level);
	// The tiles are laid from above, so they are stretched on cliffs.
	detailed *= smoothstep(0.55, 0.38, 1.0 - n.y);
#endif

	// Fine bumps close to the camera.
	vec3 bump = texture(detail_normal, xz / 32.0).rgb * 2.0 - 1.0;
	n = normalize(n + vec3(bump.x, 0.0, bump.y) * 0.35 * smoothstep(500.0, 30.0, dist));

	float h = world_pos.y;
	float slope = 1.0 - n.y;
	float moist = COLOR.r + (n_big - 0.5) * 0.12;
	float forest = COLOR.g;

	vec3 sand = mix(source_light(desert_color_a), source_light(desert_color_b), n_big);
	vec3 grass = mix(source_light(grass_dry_color), source_light(grass_lush_color), smoothstep(0.4, 0.75, moist)) * (0.8 + 0.4 * n_mid);
	vec3 colour = mix(sand, grass, smoothstep(0.34, 0.46, moist));
#ifdef SURFACE_DETAIL
	float detail_light = dot(detail.rgb, vec3(0.2126, 0.7152, 0.0722)) / SURFACE_GREY;
	colour = mix(colour, mix(colour * detail_light, detail.rgb, detail.a), detailed);
	float relief_shown = detailed; // Farmland, beach and snow bury the stones.
	if (fields_on) {
		relief_shown *= 1.0 - COLOR.a;
	}
#endif
	if (fields_on) {
		FieldLook field = field_look(xz + world_origin);
		vec3 farmed = mix(field.ground * (0.82 + 0.36 * n_fine), field.border * (0.7 + 0.6 * n_fine), field.border_share);
		colour = mix(colour, farmed, COLOR.a);
	}
	// Forest: the same weighting the trees are placed with, so tint and trees match.
	float trees_here = pow(clamp(forest, 0.0, 1.0), 0.6);
	colour = mix(colour, source_light(forest_floor_color) * (0.75 + 0.5 * n_mid), trees_here * forest_floor_strength);
	float canopy = trees_here * (1.0 - tree_drawn_share(tree_metric(world_pos)));
	colour = mix(colour, source_light(forest_color) * (0.7 + 0.6 * n_mid), canopy * 0.9);
	colour = mix(colour, source_light(beach_color), smoothstep(sea_level + 6.0, sea_level + 1.5, h + (n_mid - 0.5) * 3.0));

#ifdef SURFACE_DETAIL
	relief_shown *= 1.0 - 0.8 * smoothstep(sea_level + 6.0, sea_level + 1.5, h + (n_mid - 0.5) * 3.0);
#endif

	vec3 rock = mix(source_light(rock_dry_color), source_light(rock_color), smoothstep(0.3, 0.5, moist)) * (0.65 + 0.7 * n_fine * n_mid * 2.0);
	colour = mix(colour, rock, smoothstep(0.2, 0.38, slope + (n_mid - 0.5) * 0.14));

	float snow = smoothstep(snow_line - 200.0, snow_line + 200.0, h + (n_big - 0.5) * 500.0) * smoothstep(0.55, 0.3, slope + (n_mid - 0.5) * 0.2);
	colour = mix(colour, source_light(snow_color), snow);
	colour *= tree_shade(under_trees, world_pos, -VERTEX.z);
	colour *= mix(1.0, 0.55, smoothstep(sea_level, sea_level - 5.0, h)); // Wet ground under water.

	float wet = 0.0;
	float puddle = 0.0;
	if (rain_on) {
		wet = ground_wetness(world_pos) * (1.0 - 0.85 * snow);
		puddle = puddles_at(wet, normalize(world_normal).y, mix(n_mid, n_big, 0.3) + (n_fine - 0.5) * 0.45) * (1.0 - snow);
		// Water fills the pores: darker, and its own colour comes out more.
		float grey = dot(colour, vec3(0.2126, 0.7152, 0.0722));
		colour = max(mix(vec3(grey), colour, 1.0 + 0.25 * wet), vec3(0.0)) * (1.0 - wet_darkness * wet);
		colour *= 1.0 - 0.45 * puddle;
	}
	ALBEDO = scene_colour(colour);
	ROUGHNESS = mix(0.95, 0.55, snow);
	SPECULAR = 0.2;
#ifdef SURFACE_DETAIL
	relief_shown *= 1.0 - 0.8 * snow;
	// Where stones lie, theirs are the fine bumps.
	n = normalize(n_land + vec3(bump.x, 0.0, bump.y) * 0.35 * smoothstep(500.0, 30.0, dist) * (1.0 - relief_shown * detail.a));
	n = normalize(vec3(n.x / n.y - relief.x * relief_shown, 1.0, n.z / n.y - relief.y * relief_shown));
	ROUGHNESS = mix(ROUGHNESS, relief.z, relief_shown);
	AO = mix(1.0, relief.w, relief_shown);
	AO_LIGHT_AFFECT = 0.7;
	if (surface_debug == 1) {
		ALBEDO = mix(ALBEDO, surface_level_colour(int(floor(detail_level))) * 0.5, 0.75 * detailed);
	} else if (surface_debug == 2) {
		vec2 spot;
		int level = int(floor(detail_level));
		ALBEDO = mix(ALBEDO, surface_find(xz, level, spot).z == level ? vec3(0.0, 0.3, 0.0) : vec3(0.8, 0.0, 0.0), 0.75 * step(length(xz - surface_centre), surface_reach));
	}
#endif
	wet_gloss = 0.0;
	if (wet > 0.0) {
		// What it mirrors is the sky, which the clouds overhead hide.
		float open_sky = rain_open_sky(world_pos);
		ROUGHNESS = mix(mix(ROUGHNESS, 0.6, wet), 0.08, puddle);
		SPECULAR = mix(mix(SPECULAR, 0.16, wet), 0.5, puddle) * mix(1.0, mix(open_sky, max(open_sky, 0.4), puddle), wet);
		n = normalize(mix(n, vec3(0.0, 1.0, 0.0), 0.9 * puddle));
		wet_gloss = wet * rain_sunlight(world_pos, normalize(sun_direction));
		wet_rough = mix(0.42, 0.16, puddle);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	vec3 world = world_pos + vec3(world_origin.x, 0.0, world_origin.y);
	sun_shade = 1.0 - cloud_shadow_strength * cloud_shadow_at(world, normalize(sun_direction), TIME);
	sun_shade *= tree_cast_light(tree_shadow, world_pos, -VERTEX.z);
}

void light() {
	float shade = LIGHT_IS_DIRECTIONAL ? sun_shade : 1.0;
	DIFFUSE_LIGHT += clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION * LIGHT_COLOR / PI * shade;
	if (wet_gloss > 0.0 && LIGHT_IS_DIRECTIONAL) {
		// Dry ground has no glint of its own here; wet ground shines toward the sun.
		vec3 halfway = normalize(LIGHT + VIEW);
		float a2 = wet_rough * wet_rough * wet_rough * wet_rough;
		float spread = clamp(dot(NORMAL, halfway), 0.0, 1.0);
		float peak = spread * spread * (a2 - 1.0) + 1.0;
		float fresnel = 0.02 + 0.98 * pow(1.0 - clamp(dot(VIEW, halfway), 0.0, 1.0), 5.0);
		float glint = a2 / (PI * peak * peak) * fresnel * 0.25 / max(mix(1.0, dot(NORMAL, VIEW), 0.7), 0.1);
		SPECULAR_LIGHT += min(glint, 4.0) * clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION * LIGHT_COLOR * shade * wet_gloss;
	}
}
