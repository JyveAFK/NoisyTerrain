shader_type canvas_item;
render_mode unshaded, blend_disabled;
// One smaller copy (mipmap) of a TreeImpostorBaker atlas. The atlas holds sRGB colours, premultiplied in light. Averaging
// them as they are would darken every spot where leaves meet gaps, so this averages light.

uniform sampler2D atlas : filter_nearest, repeat_disable;
uniform vec2 size_here = vec2(1.0); // Of this copy, in pixels.
uniform int reads = 1; // Pixels of the atlas along each side of a pixel here.
uniform bool blended_as_srgb = false; // Compatibility smooths edges on sRGB values instead of light.

vec3 to_light(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 to_srgb(vec3 c) {
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

void fragment() {
	vec2 whole = vec2(textureSize(atlas, 0));
	vec2 from = floor(UV * size_here);
	vec4 total = vec4(0.0);
	for (int y = 0; y < reads; y++) {
		for (int x = 0; x < reads; x++) {
			vec2 spot = (from + (vec2(float(x), float(y)) + 0.5) / float(reads)) / size_here;
			vec4 c = texelFetch(atlas, ivec2(spot * whole), 0);
			if (blended_as_srgb) {
				c.rgb = to_light(min(c.rgb / max(c.a, 0.001), vec3(1.0))) * c.a;
			} else {
				c.rgb = to_light(c.rgb);
			}
			total += c;
		}
	}
	total /= float(reads * reads);
	COLOR = vec4(to_srgb(total.rgb), total.a);
}
