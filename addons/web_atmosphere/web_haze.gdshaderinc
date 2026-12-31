// The haze of WebAtmosphere over what is drawn: shared by web_haze.gdshader (land, trees, anything solid) and web_haze_water.gdshader.
#include "web_air.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform float sea_level = 0.0; // World Y, metres.
uniform float water_height = 0.0;
uniform bool water = false;
uniform int haze_steps = 8;
uniform bool glow_shadows = true;

// Compatibility draws with the tonemapper already applied, so it has to be undone to add light, and is then applied again.
// x: 0 = none, 1 = Reinhard, 2 = Filmic. y: exposure. z: white.
uniform vec3 screen_tone = vec3(0.0, 1.0, 1.0);

const int SHADOW_READS = 10; // Between the pixel and the sun. Fewer let glow leak into shadows.
const float SHADOW_THICKNESS = 2.0; // How deep things are taken to be, as a share of their distance.

float filmic_curve(float x) {
	return (x * (0.88 * x + 0.06) + 0.002) / (x * (0.88 * x + 0.6) + 0.06) - 0.0333333;
}

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
vec3 screen_to_light(vec3 c) {
	vec3 y = pow((c + 0.055) / 1.055, vec3(2.4)); // (The curve that Compatibility writes with, undone.)
	if (screen_tone.x > 1.5) {
		y = y * filmic_curve(screen_tone.z) + 0.0333333;
		vec3 a = 0.88 * (1.0 - y);
		vec3 b = 0.6 * (0.1 - y);
		vec3 k = 0.2 * (0.01 - y * 0.3);
		y = (-b + sqrt(max(b * b - 4.0 * a * k, vec3(0.0)))) / (2.0 * a);
	} else if (screen_tone.x > 0.5) {
		float w = screen_tone.z * screen_tone.z;
		vec3 b = 1.0 - y;
		y = 0.5 * w * (-b + sqrt(b * b + 4.0 * y / w));
	}
	return max(y, vec3(0.0)) / screen_tone.y;
}

vec3 light_to_screen(vec3 light) {
	light *= screen_tone.y;
	if (screen_tone.x > 1.5) {
		light = ((light * (0.88 * light + 0.06) + 0.002) / (light * (0.88 * light + 0.6) + 0.06) - 0.0333333) / filmic_curve(screen_tone.z);
	} else if (screen_tone.x > 0.5) {
		light = light * (1.0 + light / (screen_tone.z * screen_tone.z)) / (1.0 + light);
	}
	return clamp(1.055 * pow(max(light, vec3(0.0)), vec3(0.416666667)) - 0.055, 0.0, 1.0);
}
#else
vec3 screen_to_light(vec3 c) {
	return c;
}

vec3 light_to_screen(vec3 light) {
	return light;
}
#endif

// Depth runs from 1 near the camera to 0 far away, in Compatibility too.
bool is_sky(float depth) {
	return depth <= 0.0;
}

vec3 view_point(vec2 uv, float depth, mat4 inv_projection) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, depth);
#endif
	vec4 p = inv_projection * vec4(ndc, 1.0);
	return p.xyz / p.w;
}

// Distance to the water along a view (world space, length 1), or a very long way.
float to_water(vec3 view, float eye_y) {
	return water && eye_y > water_height && view.y < -1e-6 ? (eye_y - water_height) / -view.y : 1e9;
}

// The stretches of a view ray (from x to y, as shares of its length) where the land is between it and the sun. The haze glows mostly
// round the sun, so without this a hill in front of the sun would have a halo on it. As in SunshineAtmosphere.glsl: sunlight
// on its way to the ray crosses the screen on the line from the pixel to the sun, so the depth there tells what stops it.
int shaded_stretches(vec3 ray, vec3 sun, float surface, mat4 projection, mat4 inv_projection, vec2 pixel, out vec2 stretches[SHADOW_READS]) {
	int found = 0;
	float cos_angle = dot(ray, sun);
	float strength = smoothstep(0.0, 0.5, cos_angle);
	if (!glow_shadows || strength <= 0.0) {
		return 0;
	}
	float angle = max(acos(min(cos_angle, 1.0)), 1e-4);
	float smallest = min(abs(inv_projection[1][1]) * pixel.y, angle * 0.5);
	float sin_angle = sin(angle);
	float scale = 1.0 / (sin_angle * surface * strength);
	// Closer together towards the sun.
	float ratio = pow(smallest / angle, 1.0 / float(SHADOW_READS));
	float beta = angle * sqrt(ratio);
	for (int i = 0; i < SHADOW_READS; i++) {
		vec4 clip = projection * vec4((sin(beta) * ray + sin(angle - beta) * sun) / sin_angle, 1.0);
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		if (clip.w <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
			break;
		}
		float depth = textureLod(depth_texture, uv, 0.0).r;
		if (!is_sky(depth)) {
			float start = length(view_point(uv, depth, inv_projection)) * sin(beta) * scale;
			if (start < 1.0) {
				stretches[found] = vec2(i == SHADOW_READS - 1 ? 0.0 : start, start * SHADOW_THICKNESS);
				found++;
			}
		}
		beta *= ratio;
	}
	return found;
}

// The haze between the camera and something `surface` metres away: the light it adds, and what is left of the light behind it.
vec3 haze(vec3 eye, vec3 view, vec3 ray, float surface, mat4 view_matrix, mat4 projection, mat4 inv_projection, vec2 pixel, out vec3 left) {
	vec2 stretches[SHADOW_READS];
	int shaded = shaded_stretches(ray, normalize((view_matrix * vec4(to_sun, 0.0)).xyz), surface, projection, inv_projection, pixel, stretches);
	float nu = dot(view, to_sun);
	float phase = air_phase(nu);
	float glow = dust_phase(nu, glow_focus) * smoothstep(0.0, 0.01, to_sun.y);
	float far = surface * 0.001;
	float start = max((eye.y - sea_level) * 0.001, 0.0);
	vec3 light = vec3(0.0);
	left = vec3(1.0);
	float from = 0.0;
	for (int i = 1; i <= haze_steps; i++) {
		float to = float(i) / float(haze_steps);
		to *= mix(to, 1.0, 0.4);
		// How much of this step is lit. (Stretches that overlap count once: the longest shaded part wins.)
		float dark = 0.0;
		for (int s = 0; s < shaded; s++) {
			dark = max(dark, min(stretches[s].y, to) - max(stretches[s].x, from));
		}
		float t = (from + to) * 0.5 * far;
		float height = clamp(start + t * view.y, 0.0, AIR_TOP);
		float mu_s = to_sun.y + t * nu / planet_radius;
		add_air(height, mu_s, (to - from) * far, glow * (1.0 - dark / (to - from)), phase, light, left);
		from = to;
	}
	return light * air_tint * sun_light;
}
