// A patchwork of farm fields for a ground shader. field_look() gives the colour of the field at a
// world position and of the border running through it. Every value is set by NoiseTerrainFields,
// whose hedges and walls stand on the same borders: keep the maths here in step with that script.

// The colours it gives back are in light: put scene_colour() round what goes into ALBEDO.
#include "res://addons/noise_terrain/shaders/colour.gdshaderinc"

uniform bool fields_on = false;
uniform vec2 field_size = vec2(170.0, 115.0); // Metres.
uniform vec2 field_turn = vec2(1.0, 0.0); // Cosine and sine of how far the rows are turned.
uniform float field_wander = 12.0;
uniform vec3 field_color_a : source_color = vec3(0.25, 0.42, 0.11);
uniform vec3 field_color_b : source_color = vec3(0.40, 0.50, 0.19);
uniform vec3 field_crop_color : source_color = vec3(0.62, 0.54, 0.27);
uniform float field_crop_share = 0.2;
uniform float field_color_blend = 3.0;
uniform float field_border_width = 1.5;
uniform float field_border_strength = 0.35;
uniform vec3 field_border_color : source_color = vec3(0.10, 0.18, 0.06);
uniform float field_hedge_chance = 0.0;
uniform float field_hedge_width = 1.8;
uniform vec3 field_hedge_color : source_color = vec3(0.20, 0.34, 0.11);
uniform float field_wall_chance = 0.0;
uniform float field_wall_width = 0.6;
uniform vec3 field_wall_color : source_color = vec3(0.52, 0.49, 0.43);

struct FieldLook {
	vec3 ground; // The field's own colour.
	vec3 border; // The colour of the nearest border...
	float border_share; // ...and how much of it shows here.
};

float field_hash(vec2 cell) {
	uvec2 u = uvec2(ivec2(cell));
	uint h = u.x * 1597334677u ^ u.y * 3812015801u;
	h = (h ^ (h >> 15u)) * 2654435769u;
	return float((h ^ (h >> 13u)) & 0xFFFFu) / 65535.0;
}

float field_shift(float row) {
	return field_hash(vec2(row, 77.0)) * field_size.x; // Rows are staggered, like brickwork.
}

vec3 field_colour(vec2 cell) {
	vec3 colour = mix(source_light(field_color_a), source_light(field_color_b), field_hash(cell + 500.0));
	return mix(colour, source_light(field_crop_color), step(1.0 - field_crop_share, field_hash(cell)) * 0.85);
}

// How far the field across a border shows through at this distance from it: half and half on the
// border itself, so both sides agree there.
float field_mix(float away, float blend) {
	return 0.5 * (1.0 - smoothstep(0.0, blend, away));
}

// The colour along one row, running from each field into the next.
vec3 field_row_colour(float x, float row, float blend) {
	x += field_shift(row);
	float column = floor(x / field_size.x);
	float in_field = x - column * field_size.x;
	float away = min(in_field, field_size.x - in_field);
	vec3 colour = field_colour(vec2(column, row));
	if (away < blend) {
		float next = in_field < field_size.x * 0.5 ? -1.0 : 1.0;
		colour = mix(colour, field_colour(vec2(column + next, row)), field_mix(away, blend));
	}
	return colour;
}

// Colour (rgb) and how much it covers (a) of a border at this distance. pick says what stands on it.
vec4 field_border(float pick, float away, float pixel) {
	vec4 line = vec4(source_light(field_border_color), field_border_strength);
	float width = field_border_width;
	float soft = width * 0.3;
	if (pick < field_hedge_chance) {
		line = vec4(source_light(field_hedge_color) * 0.55, 1.0); // In its own shade.
		width = field_hedge_width;
		soft = 0.2;
	} else if (pick < field_hedge_chance + field_wall_chance) {
		line = vec4(source_light(field_wall_color) * 0.8, 1.0);
		width = field_wall_width;
		soft = 0.1;
	}
	if (width <= 0.0) {
		return vec4(line.rgb, 0.0);
	}
	// Far away a border is thinner than a pixel, so it gets fainter instead.
	float edge = max(width * 0.5 - soft, 0.0);
	line.a *= (1.0 - smoothstep(edge, width * 0.5 + soft + pixel, away)) * min(1.0, width / pixel);
	return line;
}

FieldLook field_look(vec2 world) {
	vec2 at = vec2(world.x * field_turn.x + world.y * field_turn.y, world.y * field_turn.x - world.x * field_turn.y);
	at += field_wander * vec2(
			0.75 * sin(world.x * 0.0080 + world.y * 0.0170) + 0.25 * sin(world.x * 0.0490 - world.y * 0.0290),
			0.75 * sin(world.x * 0.0165 - world.y * 0.0090 + 2.0) + 0.25 * sin(world.x * 0.0270 + world.y * 0.0500 + 4.0));
	// Measured before the rows are staggered. The stagger jumps from one row to the next, and a pixel
	// size taken across that jump is huge, which wiped out the border in a thin line along its middle.
	float pixel = max(max(fwidth(at.x), fwidth(at.y)), 0.01);
	float blend = clamp(max(field_color_blend, pixel), 0.01, min(field_size.x, field_size.y) * 0.5);

	float row = floor(at.y / field_size.y);
	float in_row = at.y - row * field_size.y;
	bool low_half = in_row < field_size.y * 0.5;
	float away_row = min(in_row, field_size.y - in_row);
	FieldLook look;
	look.ground = field_row_colour(at.x, row, blend);
	if (away_row < blend) {
		look.ground = mix(look.ground, field_row_colour(at.x, row + (low_half ? -1.0 : 1.0), blend), field_mix(away_row, blend));
	}

	// The nearest border beside this spot, and the nearest one between rows.
	float x = at.x + field_shift(row);
	float line = round(x / field_size.x);
	vec4 side = field_border(field_hash(vec2(line + 3000.0, row + 7000.0)), abs(x - line * field_size.x), pixel);
	float upper = low_half ? row : row + 1.0; // The row whose low side it is.
	float column = floor((at.x + field_shift(upper)) / field_size.x);
	vec4 end = field_border(field_hash(vec2(column - 7000.0, upper + 3000.0)), away_row, pixel);
	look.border = side.a > end.a ? side.rgb : end.rgb;
	look.border_share = max(side.a, end.a);
	return look;
}
