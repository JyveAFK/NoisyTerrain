// Shared by the tree model and tree card shaders, so both agree exactly on which trees show,
// and by the terrain shader, so the ground takes over the forest colour as trees thin out.
// NoiseTerrain.tree_weights() in GDScript mirrors this maths; keep the two in step.
//
// Every tree is a fixed thing in the world: coarser cells hold a subset of the same trees.
// Each tree carries a rank (0 to 1) in INSTANCE_CUSTOM.x. The further away, the fewer ranks
// are kept, so trees thin out gradually by distance instead of per cell, and the trees a
// coarse cell drops are already faded out before that cell swaps in.

#include "res://addons/noise_terrain/shaders/colour.gdshaderinc"
#include "res://addons/noise_terrain/impostor/tree_noise.gdshaderinc"

uniform vec3 lod_center = vec3(0.0); // The point the terrain detail follows (scene space).
uniform float lod_altitude = 0.0; // Its height above ground x 0.6, as the cell picker uses.
uniform float density_distance = 200.0; // All trees show inside this; see tree_keep().
uniform float model_fade_start = 500.0; // Models dissolve into cards between these two.
uniform float model_fade_end = 700.0;
uniform float far_fade_start = 2300.0; // All trees fade out between these two.
uniform float far_fade_end = 3000.0;
uniform float tree_variety = 1.0; // How much trees differ in colour; see tree_tint().
uniform float tree_patches = 0.0; // Broad patches of colour across the woods; see tree_patch().
uniform float tree_patch_size = 250.0; // Metres.
uniform vec2 tree_patch_origin = vec2(0.0); // Where the scene's middle is in the world (floating origin).
uniform float grow_rate = 0.25; // Distant trees grow a little to make up for being fewer.
uniform vec3 forest_floor_color : source_color = vec3(0.18, 0.23, 0.11); // Ground under trees; fading trees start this colour.

float tree_metric(vec3 world_base) {
	vec2 d = world_base.xz - lod_center.xz;
	return sqrt(dot(d, d) + lod_altitude * lod_altitude);
}

// Share of trees kept at this distance. It follows the cells: inside density_distance all
// trees; each doubling of distance keeps a quarter as many. Evenly, so that there are as many trees
// to a piece of the screen all the way out, without rings where they thin faster. A quarter is
// reached before the coarser cell that holds only that quarter can swap in, so the trees it lacks
// are already gone.
float tree_keep(float m) {
	float near = density_distance / max(m, 1.0);
	return min(near * near, 1.0);
}

// 1 = fully shown, 0 = gone. Each tree fades while the kept share drops from 4x its rank
// to its rank, which spreads each fade over most of one ramp. The kept share is at most 1, so
// the finest level's trees (rank 0.25 to 1) fade from 1 instead: they are solid while all trees
// are kept, not half dissolved at every distance. Their ranks are squeezed into 0.25-0.6 and each
// fades over its own part of the ramp, so the woods thin out tree by tree, without a line where
// they all go at once (all are gone by 0.25, as before).
float tree_thin(float m, float rank) {
	float near_far = 1.0 - smoothstep(far_fade_start, far_fade_end, m);
	bool finest = rank > 0.25;
	float r = finest ? mix(0.25, 0.6, (rank - 0.25) / 0.75) : rank;
	return (1.0 - smoothstep(finest ? 0.6 : 0.25, 1.0, r / tree_keep(m))) * near_far;
}

// Share of the forest still drawn as trees at this distance (1 close in, falling with
// distance, 0 past the far fade). The terrain paints the rest as canopy colour.
float tree_drawn_share(float m) {
	return tree_keep(m) * (1.0 - smoothstep(far_fade_start, far_fade_end, m));
}

// 1 = draw as a model, 0 = draw as a card, in between = dissolving from one to the other.
float tree_model_share(float m) {
	return 1.0 - smoothstep(model_fade_start, model_fade_end, m);
}

// How a tree fades in: it starts a little short and the colour of the forest floor (so it
// sits into the ground tint), then darkens to its own colour as it reaches full height.
// The screen-door dissolve covers the first part, while the tree is still mostly floor colour,
// so it is spread out (gentle at high speed) without looking speckled.
float tree_fade_scale(float thin) {
	return mix(0.7, 1.0, thin);
}

float tree_fade_cover(float thin) {
	return smoothstep(0.0, 0.6, thin);
}

// albedo is in light: see colour.gdshaderinc. So is what comes back.
vec3 tree_fade_colour(vec3 albedo, float thin) {
	return mix(source_light(forest_floor_color), albedo, smoothstep(0.0, 0.85, thin));
}

// Each tree's own shade, to multiply its colour by: the same for its model and its card. roll is
// INSTANCE_CUSTOM.y. At 0 variety trees only differ a little in brightness; at 1 they go from dark to
// light and from yellowish to bluish green.
vec3 tree_tint(float roll) {
	float hue = fract(roll * 61.7); // A second roll from the first.
	float bright = mix(0.75 + 0.5 * roll, mix(0.25, 1.55, roll), tree_variety);
	return bright * mix(vec3(1.0), mix(vec3(1.18, 1.02, 0.82), vec3(0.82, 0.97, 1.15), hue), tree_variety);
}

// Trial: a slow drift of colour across the woods, by where the tree stands, to multiply its colour by. The same for its
// model and its card. One noise goes from dark to light, the other from yellowish to bluish.
vec3 tree_patch(vec3 world_base) {
	if (tree_patches <= 0.0) {
		return vec3(1.0);
	}
	vec2 p = (world_base.xz + tree_patch_origin) / tree_patch_size;
	float bright = tree_noise(vec3(p.x, 0.5, p.y));
	float hue = tree_noise(vec3(p.x * 0.7, 40.5, p.y * 0.7));
	return max((1.0 + 0.7 * tree_patches * bright) * (1.0 + tree_patches * hue * vec3(0.5, 0.1, -0.5)), vec3(0.05));
}

float tree_grow(float m) {
	return 1.0 + grow_rate * log2(max(m / density_distance, 1.0));
}

// A fixed screen-space pattern for dissolving (interleaved gradient noise).
float tree_dither(vec2 pixel) {
	return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

// What is left of the shade or shadow of a cell's trees at this distance, so that it goes when they do.
// all is that of every tree the cell holds, left that of the quarter which the next coarser level holds
// too, and level how many levels coarser than the finest its trees are.
float tree_shade_left(float all, float left, float level, float m) {
	float kept = tree_keep(m) * exp2(2.0 * level); // Of the trees in this cell.
	float near_far = 1.0 - smoothstep(far_fade_start, far_fade_end, m);
	return mix(left * min(kept * 4.0, 1.0), all, clamp((kept - 0.25) / 0.75, 0.0, 1.0)) * near_far;
}

// Shade on the ground round each tree, standing in for real shadows further out. For the ground's
// shader: shade is UV.y from the cell's mesh (see tree_shade_left()), depth is metres in front of the camera (-VERTEX.z in
// fragment()). Returns what to multiply the ground's colour by.
uniform vec3 tree_shade_color : source_color = vec3(0.27, 0.23, 0.16); // At full strength.
uniform float tree_shade_strength = 0.0;
uniform float tree_shade_distance = 1500.0;
uniform vec2 tree_shade_from = vec2(0.0); // Real shadows fade out between these two, so shade fades in.

// Fake shadows past the real ones: long ones that trees cast on the ground, and the shade of a tree's crown on
// itself. Both take away sunlight, as a real shadow does. Set by NoiseTerrain.
uniform vec3 tree_sun = vec3(0.0, 1.0, 0.0); // Towards the sun.
uniform vec2 tree_sun_from = vec2(0.0); // Real shadows fade out between these two, so the fakes fade in.
uniform float tree_cast_strength = 0.0;
uniform float tree_sun_shade_strength = 0.0;

// How much of the fakes shows: 0 where real shadows are. depth is metres in front of the camera.
float tree_fake_share(float depth) {
	return tree_sun_from.y > 0.0 ? smoothstep(tree_sun_from.x, tree_sun_from.y, depth) : 1.0;
}

// Sunlight left on the ground, 0 to 1. cast is UV2.x from the cell's mesh.
float tree_cast_light(float cast, vec3 world, float depth) {
	if (cast <= 0.0 || tree_cast_strength <= 0.0) {
		return 1.0;
	}
	float far = 1.0 - smoothstep(tree_shade_distance * 0.6, tree_shade_distance, tree_metric(world));
	return 1.0 - cast * tree_cast_strength * far * tree_fake_share(depth);
}

// Sunlight left on a part of a tree, 0 to 1. reach is its numbers from TreeSunShade, sun the direction towards
// the sun in the tree's own space.
float tree_sun_light(vec3 reach, vec3 sun, float share) {
	return mix(1.0, clamp(reach.x + reach.y * sun.x + reach.z * sun.z, 0.0, 1.0), share);
}

// Sunlight on a tree: the same as Godot's own (Burley), but only `shade` of it from the sun.
vec3 tree_light(vec3 normal, vec3 light, vec3 view, float rough, vec3 colour) {
	float facing = clamp(dot(normal, light), 0.0, 1.0);
	float seen = max(dot(normal, view), 0.0001);
	float half_way = clamp(dot(light, normalize(view + light)), 0.0, 1.0);
	float edge = 2.0 * half_way * half_way * rough - 0.5;
	return colour * (facing / PI * (1.0 + edge * pow(1.0 - seen, 5.0)) * (1.0 + edge * pow(1.0 - facing, 5.0)));
}

vec3 tree_shade(float shade, vec3 world, float depth) {
	if (shade <= 0.0 || tree_shade_strength <= 0.0) {
		return vec3(1.0);
	}
	float near = tree_shade_from.y > 0.0 ? smoothstep(tree_shade_from.x, tree_shade_from.y, depth) : 1.0;
	float far = 1.0 - smoothstep(tree_shade_distance * 0.6, tree_shade_distance, tree_metric(world));
	return mix(vec3(1.0), source_light(tree_shade_color), shade * tree_shade_strength * near * far);
}
