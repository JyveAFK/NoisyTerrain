shader_type canvas_item;
// Impostor lab: colours the overdraw counter (fragments per pixel, in steps of 1/64).

void fragment() {
	float n = texture(TEXTURE, UV).r * 64.0;
	vec3 c = vec3(0.0);
	if (n > 16.5) {
		c = vec3(1.0);
	} else if (n > 8.5) {
		c = vec3(0.9, 0.12, 0.1);
	} else if (n > 4.5) {
		c = vec3(1.0, 0.55, 0.1);
	} else if (n > 2.5) {
		c = vec3(0.95, 0.85, 0.2);
	} else if (n > 1.5) {
		c = vec3(0.15, 0.65, 0.3);
	} else if (n > 0.5) {
		c = vec3(0.12, 0.25, 0.7);
	}
	COLOR = vec4(c, 1.0);
}
