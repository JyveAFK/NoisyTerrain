#ifndef WEB_AIR
#define WEB_AIR
// The air of WebAtmosphere: the light it adds along a ray, and how much of what is behind it gets through. Shared by the sky and the haze.
//
// The same air as in SunshineAtmosphere.glsl, with its names: mu = cosine of a direction to the vertical, mu_s = the same for the sun,
// nu = cosine between the view and the sun. Lengths are in km, colours are light. Where that looks everything up in big tables that need
// compute shaders, this adds up the air in steps along the ray, with two small tables made by web_atmosphere.gd: after Sebastien
// Hillaire, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique" (2020).

uniform sampler2D sunlight_table : filter_linear, repeat_disable; // Sunlight left at a height (y), for a sun at mu_s (x).
uniform sampler2D bounce_table : filter_linear, repeat_disable; // Light that has bounced more than once, laid out differently: see below.
uniform vec3 air_scattering = vec3(0.0174, 0.0407, 0.0993); // At sea level, per km.
uniform vec3 ozone_extinction = vec3(0.00195, 0.00564, 0.000255); // Where the ozone is densest.
uniform vec2 dust = vec2(0.012, 0.0133); // What the haze scatters, and what it takes out.
uniform float glow_focus = 0.93;
uniform float planet_radius = 6360.0;
uniform float sun_radius = 0.0157; // Radians.
uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_light = vec3(1.0); // Above the air, times the brightness wanted.
uniform vec3 air_tint = vec3(1.0);

// These four are the same in web_atmosphere.gd.
const float AIR_TOP = 60.0;
const vec2 SUNLIGHT_SIZE = vec2(64.0, 24.0);
const vec2 BOUNCE_SIZE = vec2(32.0, 12.0);
const float LOWEST_SUN = -0.238;

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// Compatibility takes colours as they look on a screen, and turns them into light with a curve of its own. This undoes that curve exactly:
// the usual formula is a little off, which would halve the light of dark things and leave dusk black.
vec3 as_colour(vec3 light) {
	light = max(light, vec3(0.0));
	vec3 c = pow(light, vec3(0.4545));
	for (int i = 0; i < 3; i++) {
		c -= (c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878) - light) / (c * (c * 0.915918033 + 1.364342222) + 0.012522878);
	}
	return c;
}
#else
vec3 as_colour(vec3 light) {
	return light;
}
#endif

vec2 table_spot(vec2 at, vec2 size) {
	return (0.5 + clamp(at, 0.0, 1.0) * (size - 1.0)) / size;
}

float cos_horizon(float height) {
	return -sqrt(height * (2.0 * planet_radius + height)) / (planet_radius + height);
}

// Distance to the top of the air.
float to_top(float height, float mu) {
	float r_mu = (planet_radius + height) * mu;
	return max(-r_mu + sqrt(max(r_mu * r_mu + (AIR_TOP - height) * (2.0 * planet_radius + AIR_TOP + height), 0.0)), 0.0);
}

// Sunlight that reaches a height, times how much of the sun's disc is above the horizon there.
vec3 sunlight_at(float height, float mu_s) {
	float level = sqrt(height * (2.0 * planet_radius + height));
	float level_top = sqrt(AIR_TOP * (2.0 * planet_radius + AIR_TOP));
	float shortest = AIR_TOP - height;
	float x = (to_top(height, mu_s) - shortest) / (level + level_top - shortest);
	return texture(sunlight_table, table_spot(vec2(x, level / level_top), SUNLIGHT_SIZE)).rgb
			* smoothstep(-sun_radius, sun_radius, mu_s - cos_horizon(height));
}

vec3 bounced_at(float height, float mu_s) {
	return texture(bounce_table, table_spot(sqrt(max(vec2((mu_s - LOWEST_SUN) / (1.0 - LOWEST_SUN), height / AIR_TOP), vec2(0.0))), BOUNCE_SIZE)).rgb;
}

// Air, haze and ozone at a height, each 1 where it is densest.
vec3 air_at(float height) {
	return vec3(exp(-height / 8.0), exp(-height / 1.2),
			clamp(height < 25.0 ? height / 15.0 - 2.0 / 3.0 : 8.0 / 3.0 - height / 15.0, 0.0, 1.0));
}

float air_phase(float nu) {
	return 0.0596831 * (1.0 + nu * nu);
}

float dust_phase(float nu, float g) {
	return 0.1193662 * (1.0 - g * g) / (2.0 + g * g) * (1.0 + nu * nu) / pow(1.0 + g * g - 2.0 * g * nu, 1.5);
}

// Adds one step of a ray, taking its middle for all of it: its light, and what it lets through.
// glow and phase: dust_phase() and air_phase(), and glow times how much of the step is in the sun.
void add_air(float height, float mu_s, float length_km, float glow, float phase, inout vec3 light, inout vec3 left) {
	vec3 air = air_at(height);
	vec3 from_air = air_scattering * air.x;
	float from_dust = dust.x * air.y;
	vec3 taken = from_air + dust.y * air.y + ozone_extinction * air.z;
	vec3 added = (from_air * phase + from_dust * glow) * sunlight_at(height, mu_s) + (from_air + from_dust) * bounced_at(height, mu_s);
	vec3 through = exp(-taken * length_km);
	light += left * added * (1.0 - through) / max(taken, vec3(1e-7));
	left *= through;
}
#endif
