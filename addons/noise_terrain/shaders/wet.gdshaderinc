// Ground that rain makes wet: darker, smoother, with puddles on the flat. Where it rains is read from a map of the
// weather seen from above, which a cloud system hands to NoiseTerrain.set_rain(). Off, it costs one comparison.

uniform bool rain_on = false;
uniform sampler2D rain_map : filter_linear, repeat_disable; // B = how hard it rains, R and G = sunlight and sky light that get through the clouds.
uniform vec2 rain_centre = vec2(0.0); // The map's middle, in the scene.
uniform float rain_size = 64000.0;
uniform float rain_plane = 0.0; // The height its sunlight is for.
uniform float rain_top = 2000.0; // Where the rain starts to fall, and how far it drifts sideways per metre on the way.
uniform vec2 rain_slant = vec2(0.0);
uniform vec2 rain_travel = vec2(0.0); // Metres a second the weather moves: it leaves wet ground behind.
uniform float rain_wetness : hint_range(0.0, 1.0) = 1.0; // Goes down to 0 as the land dries.
uniform float wet_darkness : hint_range(0.0, 1.0) = 0.5;
uniform float puddle_share : hint_range(0.0, 1.0) = 0.35;

vec4 rain_look_up(vec2 at) {
	vec2 uv = (at - rain_centre) / rain_size;
	float edge = max(abs(uv.x), abs(uv.y));
	return mix(textureLod(rain_map, uv + 0.5, 0.0), vec4(1.0, 1.0, 0.0, 0.0), smoothstep(0.44, 0.5, edge));
}

// How wet the ground is at a place in the scene, 0 to 1.
float ground_wetness(vec3 p) {
	vec2 from = p.xz - rain_slant * max(rain_top - p.y, 0.0);
	float rain = rain_look_up(from).b;
	// The weather was over this place a while ago if it is now further along: drying ground.
	vec2 trail = rain_travel * min(600.0, 6000.0 / max(length(rain_travel), 0.01));
	for (int i = 1; i <= 4; i++) {
		float ago = float(i) * 0.25;
		rain = max(rain, rain_look_up(from + trail * ago).b * (1.0 - 0.8 * ago));
	}
	return smoothstep(0.1, 0.42, rain) * rain_wetness;
}

// Puddles lie where it is flat, in patches. `patches` is noise round 0.5.
float puddles_at(float wet, float flatness, float patches) {
	return smoothstep(0.35, 0.9, wet) * smoothstep(0.985, 0.998, flatness) * smoothstep(0.0, 0.1, patches - mix(0.75, 0.35, puddle_share));
}

// How much of the sky is not hidden by clouds, 0 to 1, squared: the rest is dark cloud.
float rain_open_sky(vec3 p) {
	float open = rain_look_up(p.xz).g;
	return open * open;
}

// Sunlight that gets through the clouds to a place, 0 to 1.
float rain_sunlight(vec3 p, vec3 to_sun) {
	return rain_look_up(p.xz + to_sun.xz * ((rain_plane - p.y) / max(to_sun.y, 0.06))).r;
}
