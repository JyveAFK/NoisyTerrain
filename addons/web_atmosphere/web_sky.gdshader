shader_type sky;
render_mode disable_fog;
// The sky and sun of WebAtmosphere, for the screen and for reflections and ambient light.
// It uses neither TIME nor POSITION: either would have Godot make the reflections again all the time.

#include "web_air.gdshaderinc"

uniform float eye_height = 0.4; // km above sea level.
uniform vec3 ground_colour = vec3(0.03, 0.026, 0.015); // As light. Only in reflections: on screen the land is the ground.
uniform int sky_steps = 24;

// A view below the horizon, lifted to just above it. It keeps its angle to the sun, so that the glow of a low sun stays round.
vec3 lifted_view(vec3 view, float mu_lifted) {
	float sun_length = length(to_sun.xz);
	vec2 toward = sun_length > 1e-4 ? to_sun.xz / sun_length : normalize(view.xz + vec2(1e-6, 0.0));
	vec2 across = vec2(-toward.y, toward.x);
	float lifted_length = sqrt(1.0 - mu_lifted * mu_lifted);
	float cos_turn = sun_length > 1e-4 ? clamp((dot(view, to_sun) - mu_lifted * to_sun.y) / (lifted_length * sun_length), -1.0, 1.0) : 1.0;
	float sin_turn = sqrt(max(1.0 - cos_turn * cos_turn, 0.0)) * (dot(view.xz, across) < 0.0 ? -1.0 : 1.0);
	vec2 flat_view = (toward * cos_turn + across * sin_turn) * lifted_length;
	return vec3(flat_view.x, mu_lifted, flat_view.y);
}

vec3 air_along(vec3 view, float far, float focus, out vec3 left) {
	vec3 light = vec3(0.0);
	left = vec3(1.0);
	float r = planet_radius + eye_height;
	float nu = dot(view, to_sun);
	float phase = air_phase(nu);
	float glow = dust_phase(nu, focus);
	float from = 0.0;
	for (int i = 1; i <= sky_steps; i++) {
		// Steps grow with distance, as the air thins and hides what is behind.
		float share = float(i) / float(sky_steps);
		float to = far * share * share * mix(share, 1.0, 0.2);
		float t = (from + to) * 0.5;
		// The planet curves away under the ray.
		float height = max(eye_height + t * view.y + t * t * (1.0 - view.y * view.y) / (2.0 * r), 0.0);
		add_air(height, (r * to_sun.y + t * nu) / (planet_radius + height), to - from, glow, phase, light, left);
		from = to;
	}
	return light * air_tint;
}

void sky() {
	float mu_horizon = cos_horizon(eye_height);
	vec3 left;
	vec3 light;
	float focus = glow_focus;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	if (AT_CUBEMAP_PASS) {
		// Its reflections can't hold anything brighter than white, so the sun's glow would be lost from them, and dusk be too dark.
		// Spread wider, the same light fits in.
		focus = min(focus, 0.6);
	}
#endif
	if (AT_CUBEMAP_PASS && EYEDIR.y < mu_horizon) {
		// The planet's ground, lit by sun and sky, with the air in front of it.
		float r = planet_radius + eye_height;
		float r_mu = r * EYEDIR.y;
		float far = max(-r_mu - sqrt(max(r_mu * r_mu - eye_height * (2.0 * planet_radius + eye_height), 0.0)), 0.0);
		light = air_along(EYEDIR, far, focus, left);
		vec3 shine = sunlight_at(0.0, to_sun.y) * max(to_sun.y, 0.0) + PI * bounced_at(0.0, to_sun.y);
		light += ground_colour / PI * shine * left;
	} else {
		float mu_lowest = mu_horizon + 0.001;
		vec3 view = EYEDIR.y < mu_lowest ? lifted_view(EYEDIR, mu_lowest) : EYEDIR;
		light = air_along(view, to_top(eye_height, view.y), focus, left);
		if (!AT_CUBEMAP_PASS && EYEDIR.y >= mu_lowest) { // (The light itself gives the scene its highlights.)
			float edge = acos(clamp(dot(EYEDIR, to_sun), -1.0, 1.0)) / sun_radius;
			light += left * (1.0 - smoothstep(0.97, 1.03, edge)) / (PI * sun_radius * sun_radius);
		}
	}
	COLOR = as_colour(min(light * sun_light, vec3(1000.0)));
}
