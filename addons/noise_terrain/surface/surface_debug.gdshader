shader_type canvas_item;
// The three debug pictures of surface_debug.gd.
#include "surface_lookup.gdshaderinc"

uniform int picture = 0; // 0: tiles from above, 1: the colour atlas, 2: the lookup, level by level.
uniform vec2 forward = vec2(0.0, -1.0); // Where the camera looks.
uniform float half_view = 0.8; // Half the angle it sees (radians).

void fragment() {
	vec3 colour = vec3(0.0);
	if (picture == 0) {
		vec2 from_middle = UV * 2.0 - 1.0;
		float r = length(from_middle);
		// The middle is enlarged, or the finest tiles would be too small to see.
		vec2 place = surface_centre + from_middle * r * r * surface_reach;
		for (int level = 0; level < SURFACE_LEVELS; level++) {
			vec2 spot;
			ivec3 found = surface_find(place, level, spot);
			if (found.z >= 0) {
				vec4 c;
				vec4 relief;
				surface_read(found.xy, spot, c, relief);
				colour = surface_level_colour(found.z) * (0.35 + 1.5 * sqrt(dot(c.rgb, vec3(0.3333))));
				vec2 edge = min(spot, 1.0 - spot);
				float metres = exp2(float(found.z));
				float pixel = 3.0 * r * r * surface_reach * 2.0 * length(vec2(dFdx(UV.x), dFdy(UV.y))) * 0.7071;
				colour *= smoothstep(0.0, 1.0, min(edge.x, edge.y) * metres / max(pixel, 0.0001) + 0.3);
				break;
			}
		}
		colour *= r > 1.0 ? 0.0 : 1.0;
		// The two sides of the view.
		float turn = acos(clamp(dot(from_middle / max(r, 0.001), forward), -1.0, 1.0));
		if (abs(turn - half_view) * r < 0.008 && r < 1.0) {
			colour = vec3(1.0);
		}
	} else if (picture == 1) {
		vec4 c = textureLod(surface_colour_atlas, UV, 0.0);
		colour = c.rgb;
	} else {
		vec2 at = UV * vec2(5.0, 2.0);
		ivec2 box = ivec2(floor(at));
		vec2 inside = fract(at) * 1.08 - 0.04;
		if (min(inside.x, inside.y) >= 0.0 && max(inside.x, inside.y) < 1.0 && box.y * 5 + box.x < SURFACE_LEVELS) {
			int level = box.y * 5 + box.x;
			vec2 cell = inside * float(SURFACE_WINDOW);
			// North up and the camera in the middle, as in the first picture. The texture itself is wrapped round.
			ivec2 page = ivec2(cell) + ivec2(surface_windows[level].zw);
			vec4 entry = texelFetch(surface_lookup, ivec3(page & ivec2(SURFACE_WINDOW - 1), level), 0);
			vec2 edge = min(fract(cell), 1.0 - fract(cell));
			colour = entry.a < 0.5 ? vec3(0.02) : surface_level_colour(int(round(entry.b * 255.0)));
			// The tiles of its own level are bright, stand-ins dark.
			colour *= int(round(entry.b * 255.0)) == level ? 1.0 : 0.3;
			colour *= min(edge.x, edge.y) < 0.08 ? 0.6 : 1.0;
		}
	}
	COLOR = vec4(colour, 0.9);
}
