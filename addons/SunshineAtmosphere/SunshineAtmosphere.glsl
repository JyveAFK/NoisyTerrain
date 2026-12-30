#[versions]

transmittance = "#define TRANSMITTANCE";
direct_irradiance = "#define DIRECT_IRRADIANCE";
single_scattering = "#define SINGLE_SCATTERING";
scattering_density = "#define SCATTERING_DENSITY";
indirect_irradiance = "#define INDIRECT_IRRADIANCE";
multiple_scattering = "#define MULTIPLE_SCATTERING";
panorama = "#define PANORAMA";
composite = "#define COMPOSITE";
composite_msaa = "#define MSAA";

#[compute]
#version 450

VERSION_DEFINES

#ifdef MSAA
#define COMPOSITE
#endif

// All of SunshineAtmosphere.gd's compute passes, one per version above:
// - The first six fill the lookup textures, only when a setting changes.
// - panorama draws the sky Godot uses for reflections and ambient light, when the sun moves.
// - composite draws the sky and the haze over the scene, every frame.
//
// The lookup textures are Eric Bruneton's Precomputed Atmospheric Scattering
// (https://ebruneton.github.io/precomputed_atmospheric_scattering/), modified: cut down to what this addon uses, with
// the atmosphere's parameters read straight from a uniform buffer. His papers and page explain the maths. The rest
// comes from the SunshineSDF clouds. Lengths are in km from the planet's centre, colours are for 680, 550 and 440 nm.
//
// Names, as in his code: r = distance from the planet's centre, mu = cosine of the view direction to the vertical,
// mu_s = the same for the sun, nu = cosine between the view and the sun.
//
// Copyright (c) 2017 Eric Bruneton
// Copyright (c) 2008 INRIA
// All rights reserved.
//
// Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
// following conditions are met:
// 1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following
//    disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the
//    following disclaimer in the documentation and/or other materials provided with the distribution.
// 3. Neither the name of the copyright holders nor the names of its contributors may be used to endorse or promote
//    products derived from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES,
// INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
// SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
// WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

// std140, 112 bytes, written by _encode_atmosphere() in SunshineAtmosphere.gd.
layout(set = 0, binding = 0, std140) uniform Atmosphere {
	vec3 solar_irradiance; // 0
	float sun_angular_radius; // 12, radians, below 0.1
	vec3 rayleigh_scattering; // 16, of the air at the ground, per km
	float bottom_radius; // 28
	vec3 mie_scattering; // 32, of the haze at the ground, per km
	float top_radius; // 44
	vec3 mie_extinction; // 48
	float mie_g; // 60, how far forward the haze scatters light
	vec3 ozone_extinction; // 64, where the ozone is densest
	float mu_s_min; // 76, the lowest sun the textures cover
	vec3 ground_albedo; // 80
	float rayleigh_scale; // 92, height over which the air thins to 1/e
	float mie_scale; // 96, the same for the haze
} atmosphere;

const float PI = 3.14159265358979;
// Must match TRANSMITTANCE_SIZE, SCATTERING_SIZE and IRRADIANCE_SIZE in SunshineAtmosphere.gd.
const vec2 TRANSMITTANCE_SIZE = vec2(256.0, 64.0);
const vec2 IRRADIANCE_SIZE = vec2(64.0, 16.0);
const float SCATTERING_NU = 8.0;
const float SCATTERING_MU_S = 32.0;
const float SCATTERING_MU = 128.0;
const float SCATTERING_R = 32.0;

#ifndef TRANSMITTANCE
layout(set = 0, binding = 1) uniform sampler2D transmittance_texture;
#endif

float clamp_radius(float r) {
	return clamp(r, atmosphere.bottom_radius, atmosphere.top_radius);
}

float safe_sqrt(float x) {
	return sqrt(max(x, 0.0));
}

// Distance along a horizontal ray at the ground to the top of the atmosphere.
float horizon_length() {
	return sqrt(atmosphere.top_radius * atmosphere.top_radius - atmosphere.bottom_radius * atmosphere.bottom_radius);
}

float distance_to_top(float r, float mu) {
	return max(-r * mu + safe_sqrt(r * r * (mu * mu - 1.0) + atmosphere.top_radius * atmosphere.top_radius), 0.0);
}

float distance_to_ground(float r, float mu) {
	return max(-r * mu - safe_sqrt(r * r * (mu * mu - 1.0) + atmosphere.bottom_radius * atmosphere.bottom_radius), 0.0);
}

bool hits_ground(float r, float mu) {
	return mu < 0.0 && r * r * (mu * mu - 1.0) + atmosphere.bottom_radius * atmosphere.bottom_radius >= 0.0;
}

// Density of the air, haze and ozone at r, each 1 where it's densest. Ozone rises from 10 to 25 km and falls to 40 km.
vec3 densities(float r) {
	float altitude = r - atmosphere.bottom_radius;
	return clamp(vec3(exp(-altitude / atmosphere.rayleigh_scale), exp(-altitude / atmosphere.mie_scale),
			altitude < 25.0 ? altitude / 15.0 - 2.0 / 3.0 : 8.0 / 3.0 - altitude / 15.0), 0.0, 1.0);
}

// 0..1 <-> texture coordinates, with 0 and 1 at the centres of the first and last texels.
float to_coord(float x, float size) {
	return 0.5 / size + x * (1.0 - 1.0 / size);
}

float from_coord(float u, float size) {
	return (u - 0.5 / size) / (1.0 - 1.0 / size);
}

float rayleigh_phase(float nu) {
	return 3.0 / (16.0 * PI) * (1.0 + nu * nu);
}

float mie_phase(float nu) {
	float g = atmosphere.mie_g;
	return 3.0 / (8.0 * PI) * (1.0 - g * g) / (2.0 + g * g) * (1.0 + nu * nu) / pow(1.0 + g * g - 2.0 * g * nu, 1.5);
}

#ifndef TRANSMITTANCE
// How much light gets from r to the top of the atmosphere along mu, for rays that miss the ground.
vec3 transmittance_to_top(float r, float mu) {
	float h = horizon_length();
	float rho = safe_sqrt(r * r - atmosphere.bottom_radius * atmosphere.bottom_radius);
	float d_min = atmosphere.top_radius - r;
	float x_mu = (distance_to_top(r, mu) - d_min) / (rho + h - d_min);
	return texture(transmittance_texture, vec2(to_coord(x_mu, TRANSMITTANCE_SIZE.x), to_coord(rho / h, TRANSMITTANCE_SIZE.y))).rgb;
}

// How much light gets through the first d km of a ray.
vec3 transmittance_along(float r, float mu, float d, bool ground) {
	float r_d = clamp_radius(sqrt(d * d + 2.0 * r * mu * d + r * r));
	float mu_d = clamp((r * mu + d) / r_d, -1.0, 1.0);
	return min(ground ? transmittance_to_top(r_d, -mu_d) / transmittance_to_top(r, -mu)
			: transmittance_to_top(r, mu) / transmittance_to_top(r_d, mu_d), vec3(1.0));
}

// The same to the sun, times how much of its disc is above the horizon.
vec3 transmittance_to_sun(float r, float mu_s) {
	float sin_horizon = atmosphere.bottom_radius / r;
	float cos_horizon = -safe_sqrt(1.0 - sin_horizon * sin_horizon);
	float radius = sin_horizon * atmosphere.sun_angular_radius;
	return transmittance_to_top(r, mu_s) * smoothstep(-radius, radius, mu_s - cos_horizon);
}
#endif

// The scattering textures hold four dimensions in three: x is nu and mu_s, y is mu, z is r.
vec4 scattering_coords(float r, float mu, float mu_s, float nu, bool ground) {
	float h = horizon_length();
	float rho = safe_sqrt(r * r - atmosphere.bottom_radius * atmosphere.bottom_radius);
	float r_mu = r * mu;
	float discriminant = r_mu * r_mu - r * r + atmosphere.bottom_radius * atmosphere.bottom_radius;
	float u_mu;
	if (ground) {
		float d_min = r - atmosphere.bottom_radius;
		float d = -r_mu - safe_sqrt(discriminant);
		u_mu = 0.5 - 0.5 * to_coord(rho == d_min ? 0.0 : (d - d_min) / (rho - d_min), SCATTERING_MU * 0.5);
	} else {
		float d_min = atmosphere.top_radius - r;
		float d = -r_mu + safe_sqrt(discriminant + h * h);
		u_mu = 0.5 + 0.5 * to_coord((d - d_min) / (rho + h - d_min), SCATTERING_MU * 0.5);
	}
	float d_min = atmosphere.top_radius - atmosphere.bottom_radius;
	float a = (distance_to_top(atmosphere.bottom_radius, mu_s) - d_min) / (h - d_min);
	float a_max = (distance_to_top(atmosphere.bottom_radius, atmosphere.mu_s_min) - d_min) / (h - d_min);
	float u_mu_s = to_coord(max(1.0 - a / a_max, 0.0) / (1.0 + a), SCATTERING_MU_S);
	return vec4((nu + 1.0) * 0.5, u_mu_s, u_mu, to_coord(rho / h, SCATTERING_R));
}

vec4 sample_scattering(sampler3D scattering, float r, float mu, float mu_s, float nu, bool ground) {
	vec4 coords = scattering_coords(r, mu, mu_s, nu, ground);
	float x = coords.x * (SCATTERING_NU - 1.0);
	float x_floor = floor(x);
	return mix(texture(scattering, vec3((x_floor + coords.y) / SCATTERING_NU, coords.zw)),
			texture(scattering, vec3((x_floor + 1.0 + coords.y) / SCATTERING_NU, coords.zw)), x - x_floor);
}

// Sky light on level ground at r.
vec3 sample_irradiance(sampler2D irradiance, float r, float mu_s) {
	float x_r = (r - atmosphere.bottom_radius) / (atmosphere.top_radius - atmosphere.bottom_radius);
	return texture(irradiance, vec2(to_coord(mu_s * 0.5 + 0.5, IRRADIANCE_SIZE.x), to_coord(x_r, IRRADIANCE_SIZE.y))).rgb;
}

#if defined(SINGLE_SCATTERING) || defined(SCATTERING_DENSITY) || defined(MULTIPLE_SCATTERING)
// What the scattering texel being written stands for.
void scattering_texel(out float r, out float mu, out float mu_s, out float nu, out bool ground) {
	vec3 texel = vec3(gl_GlobalInvocationID) + 0.5;
	float h = horizon_length();
	float rho = h * from_coord(texel.z / SCATTERING_R, SCATTERING_R);
	r = sqrt(rho * rho + atmosphere.bottom_radius * atmosphere.bottom_radius);
	float u_mu = texel.y / SCATTERING_MU;
	ground = u_mu < 0.5;
	if (ground) {
		float d_min = r - atmosphere.bottom_radius;
		float d = d_min + (rho - d_min) * from_coord(1.0 - 2.0 * u_mu, SCATTERING_MU * 0.5);
		mu = d == 0.0 ? -1.0 : clamp(-(rho * rho + d * d) / (2.0 * r * d), -1.0, 1.0);
	} else {
		float d_min = atmosphere.top_radius - r;
		float d = d_min + (rho + h - d_min) * from_coord(2.0 * u_mu - 1.0, SCATTERING_MU * 0.5);
		mu = d == 0.0 ? 1.0 : clamp((h * h - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);
	}
	float x_mu_s = from_coord(mod(texel.x, SCATTERING_MU_S) / SCATTERING_MU_S, SCATTERING_MU_S);
	float d_min = atmosphere.top_radius - atmosphere.bottom_radius;
	float a_max = (distance_to_top(atmosphere.bottom_radius, atmosphere.mu_s_min) - d_min) / (h - d_min);
	float a = (a_max - x_mu_s * a_max) / (1.0 + x_mu_s * a_max);
	float d = d_min + min(a, a_max) * (h - d_min);
	mu_s = d == 0.0 ? 1.0 : clamp((h * h - d * d) / (2.0 * atmosphere.bottom_radius * d), -1.0, 1.0);
	nu = clamp(floor(texel.x / SCATTERING_MU_S) / (SCATTERING_NU - 1.0) * 2.0 - 1.0, -1.0, 1.0);
	// Only some nu are possible for a given mu and mu_s.
	float range = sqrt((1.0 - mu * mu) * (1.0 - mu_s * mu_s));
	nu = clamp(nu, mu * mu_s - range, mu * mu_s + range);
}
#endif

#if defined(SCATTERING_DENSITY) || defined(INDIRECT_IRRADIANCE)
layout(set = 0, binding = 2) uniform sampler3D rayleigh_texture;
layout(set = 0, binding = 3) uniform sampler3D mie_texture;
layout(set = 0, binding = 4) uniform sampler3D multiple_texture;

layout(push_constant, std430) uniform PushConstants {
	ivec4 order; // x
} push;

// Light that has bounced exactly order times.
vec3 scattering_of_order(float r, float mu, float mu_s, float nu, bool ground, int order) {
	if (order == 1) {
		return sample_scattering(rayleigh_texture, r, mu, mu_s, nu, ground).rgb * rayleigh_phase(nu)
				+ sample_scattering(mie_texture, r, mu, mu_s, nu, ground).rgb * mie_phase(nu);
	}
	return sample_scattering(multiple_texture, r, mu, mu_s, nu, ground).rgb;
}
#endif

#ifdef TRANSMITTANCE
layout(rgba32f, set = 0, binding = 1) uniform restrict writeonly image2D transmittance_image;

void main() {
	vec2 uv = (vec2(gl_GlobalInvocationID.xy) + 0.5) / TRANSMITTANCE_SIZE;
	float h = horizon_length();
	float rho = h * from_coord(uv.y, TRANSMITTANCE_SIZE.y);
	float r = sqrt(rho * rho + atmosphere.bottom_radius * atmosphere.bottom_radius);
	float d_min = atmosphere.top_radius - r;
	float d = d_min + from_coord(uv.x, TRANSMITTANCE_SIZE.x) * (rho + h - d_min);
	float mu = d == 0.0 ? 1.0 : clamp((h * h - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);
	const int STEPS = 500;
	float step_size = distance_to_top(r, mu) / float(STEPS);
	vec3 optical_length = vec3(0.0);
	for (int i = 0; i <= STEPS; i++) {
		float t = float(i) * step_size;
		optical_length += densities(sqrt(t * t + 2.0 * r * mu * t + r * r)) * (i == 0 || i == STEPS ? 0.5 : 1.0) * step_size;
	}
	vec3 transmittance = exp(-(atmosphere.rayleigh_scattering * optical_length.x + atmosphere.mie_extinction * optical_length.y
			+ atmosphere.ozone_extinction * optical_length.z));
	imageStore(transmittance_image, ivec2(gl_GlobalInvocationID.xy), vec4(transmittance, 1.0));
}
#endif

#if defined(DIRECT_IRRADIANCE) || defined(INDIRECT_IRRADIANCE)
layout(rgba32f, set = 0, binding = 5) uniform restrict writeonly image2D delta_irradiance_image;
layout(rgba32f, set = 0, binding = 6) uniform restrict image2D irradiance_image;

void main() {
	ivec2 texel = ivec2(gl_GlobalInvocationID.xy);
	vec2 uv = (vec2(texel) + 0.5) / IRRADIANCE_SIZE;
	float r = atmosphere.bottom_radius + from_coord(uv.y, IRRADIANCE_SIZE.y) * (atmosphere.top_radius - atmosphere.bottom_radius);
	float mu_s = clamp(2.0 * from_coord(uv.x, IRRADIANCE_SIZE.x) - 1.0, -1.0, 1.0);
#ifdef DIRECT_IRRADIANCE
	float alpha = atmosphere.sun_angular_radius;
	float cosine = mu_s < -alpha ? 0.0 : (mu_s > alpha ? mu_s : (mu_s + alpha) * (mu_s + alpha) / (4.0 * alpha));
	imageStore(delta_irradiance_image, texel, vec4(atmosphere.solar_irradiance * transmittance_to_top(r, mu_s) * cosine, 1.0));
	// The final texture only holds the sky's light, not the sun's.
	imageStore(irradiance_image, texel, vec4(0.0));
#else
	const int STEPS = 32;
	const float ANGLE = PI / float(STEPS);
	vec3 sun = vec3(sqrt(1.0 - mu_s * mu_s), 0.0, mu_s);
	vec3 irradiance = vec3(0.0);
	for (int j = 0; j < STEPS / 2; j++) {
		float theta = (float(j) + 0.5) * ANGLE;
		for (int i = 0; i < 2 * STEPS; i++) {
			float phi = (float(i) + 0.5) * ANGLE;
			vec3 direction = vec3(cos(phi) * sin(theta), sin(phi) * sin(theta), cos(theta));
			irradiance += scattering_of_order(r, direction.z, mu_s, dot(direction, sun), false, push.order.x)
					* direction.z * ANGLE * ANGLE * sin(theta);
		}
	}
	imageStore(delta_irradiance_image, texel, vec4(irradiance, 1.0));
	imageStore(irradiance_image, texel, imageLoad(irradiance_image, texel) + vec4(irradiance, 0.0));
#endif
}
#endif

#ifdef SINGLE_SCATTERING
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image3D rayleigh_image;
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image3D mie_image;
layout(rgba16f, set = 0, binding = 4) uniform restrict writeonly image3D scattering_image;

void main() {
	float r, mu, mu_s, nu;
	bool ground;
	scattering_texel(r, mu, mu_s, nu, ground);
	const int STEPS = 50;
	float step_size = (ground ? distance_to_ground(r, mu) : distance_to_top(r, mu)) / float(STEPS);
	vec3 rayleigh = vec3(0.0);
	vec3 mie = vec3(0.0);
	for (int i = 0; i <= STEPS; i++) {
		float d = float(i) * step_size;
		float r_d = clamp_radius(sqrt(d * d + 2.0 * r * mu * d + r * r));
		float mu_s_d = clamp((r * mu_s + d * nu) / r_d, -1.0, 1.0);
		vec3 light = transmittance_along(r, mu, d, ground) * transmittance_to_sun(r_d, mu_s_d) * (i == 0 || i == STEPS ? 0.5 : 1.0);
		vec3 density = densities(r_d);
		rayleigh += light * density.x;
		mie += light * density.y;
	}
	rayleigh *= step_size * atmosphere.solar_irradiance * atmosphere.rayleigh_scattering;
	mie *= step_size * atmosphere.solar_irradiance * atmosphere.mie_scattering;
	ivec3 texel = ivec3(gl_GlobalInvocationID);
	imageStore(rayleigh_image, texel, vec4(rayleigh, 0.0));
	imageStore(mie_image, texel, vec4(mie, 0.0));
	imageStore(scattering_image, texel, vec4(rayleigh, mie.r));
}
#endif

#ifdef SCATTERING_DENSITY
layout(set = 0, binding = 5) uniform sampler2D delta_irradiance_texture;
layout(rgba16f, set = 0, binding = 6) uniform restrict writeonly image3D density_image;

// Light reaching each point after order - 1 bounces, scattered once more there.
void main() {
	float r, mu, mu_s, nu;
	bool ground;
	scattering_texel(r, mu, mu_s, nu, ground);
	vec3 view = vec3(sqrt(1.0 - mu * mu), 0.0, mu);
	float sun_x = view.x == 0.0 ? 0.0 : (nu - mu * mu_s) / view.x;
	vec3 sun = vec3(sun_x, safe_sqrt(1.0 - sun_x * sun_x - mu_s * mu_s), mu_s);
	vec3 density = densities(r);
	const int STEPS = 16;
	const float ANGLE = PI / float(STEPS);
	vec3 sum = vec3(0.0);
	for (int j = 0; j < STEPS; j++) {
		float theta = (float(j) + 0.5) * ANGLE;
		float cos_theta = cos(theta);
		float sin_theta = sin(theta);
		bool theta_ground = hits_ground(r, cos_theta);
		float ground_distance = 0.0;
		vec3 ground_reflectance = vec3(0.0);
		if (theta_ground) {
			ground_distance = distance_to_ground(r, cos_theta);
			ground_reflectance = transmittance_along(r, cos_theta, ground_distance, true) * atmosphere.ground_albedo / PI;
		}
		for (int i = 0; i < 2 * STEPS; i++) {
			float phi = (float(i) + 0.5) * ANGLE;
			vec3 direction = vec3(cos(phi) * sin_theta, sin(phi) * sin_theta, cos_theta);
			vec3 incident = scattering_of_order(r, cos_theta, mu_s, dot(sun, direction), theta_ground, push.order.x - 1);
			vec3 ground_normal = normalize(vec3(0.0, 0.0, r) + direction * ground_distance);
			incident += ground_reflectance * sample_irradiance(delta_irradiance_texture, atmosphere.bottom_radius, dot(ground_normal, sun));
			float nu_out = dot(view, direction);
			sum += incident * (atmosphere.rayleigh_scattering * density.x * rayleigh_phase(nu_out)
					+ atmosphere.mie_scattering * density.y * mie_phase(nu_out)) * ANGLE * ANGLE * sin_theta;
		}
	}
	imageStore(density_image, ivec3(gl_GlobalInvocationID), vec4(sum, 0.0));
}
#endif

#ifdef MULTIPLE_SCATTERING
layout(set = 0, binding = 2) uniform sampler3D density_texture;
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image3D multiple_image;
layout(rgba16f, set = 0, binding = 4) uniform restrict image3D scattering_image;

// Scattering density added up along each ray.
void main() {
	float r, mu, mu_s, nu;
	bool ground;
	scattering_texel(r, mu, mu_s, nu, ground);
	const int STEPS = 50;
	float step_size = (ground ? distance_to_ground(r, mu) : distance_to_top(r, mu)) / float(STEPS);
	vec3 sum = vec3(0.0);
	for (int i = 0; i <= STEPS; i++) {
		float d = float(i) * step_size;
		float r_d = clamp_radius(sqrt(d * d + 2.0 * r * mu * d + r * r));
		float mu_d = clamp((r * mu + d) / r_d, -1.0, 1.0);
		float mu_s_d = clamp((r * mu_s + d * nu) / r_d, -1.0, 1.0);
		sum += sample_scattering(density_texture, r_d, mu_d, mu_s_d, nu, ground).rgb * transmittance_along(r, mu, d, ground)
				* step_size * (i == 0 || i == STEPS ? 0.5 : 1.0);
	}
	ivec3 texel = ivec3(gl_GlobalInvocationID);
	imageStore(multiple_image, texel, vec4(sum, 0.0));
	imageStore(scattering_image, texel, imageLoad(scattering_image, texel) + vec4(sum / rayleigh_phase(nu), 0.0));
}
#endif

#if defined(PANORAMA) || defined(COMPOSITE)
// Air and multiple scattering in rgb, the haze's single scattering (red only) in alpha.
layout(set = 0, binding = 2) uniform sampler3D scattering_texture;
layout(set = 0, binding = 3) uniform sampler2D irradiance_texture;

// std140, 304 bytes, written by _encode_view() in SunshineAtmosphere.gd.
layout(set = 0, binding = 4, std140) uniform View {
	mat4 projection; // 0
	mat4 inv_projection; // 64
	mat4 camera_to_world; // 128
	vec3 sun_direction; // 192, towards the sun
	float brightness; // 204
	vec3 sun_light; // 208, its colour * energy (0 = no sun, or too far below the horizon)
	float ground_height; // 220, world Y of the planet's surface (m)
	vec3 tint; // 224
	int glow_shadows; // 236
	vec3 ground_color; // 240, the panorama's ground
	float unused_252; // 252
	vec3 eye_offset; // 256, the eye from the camera in camera space (zero without stereo)
	float unused_268; // 268
	ivec2 screen_size; // 272
} view;

const float MAX_RADIANCE = 60000.0; // Keeps the sun disc inside half float range.
// Within this of the horizon's cosine, the haze blends rays just below and above it, hiding a seam between the
// scattering texture's ground and sky halves. Narrower shows the seam in thick air.
const float HORIZON_BLEND = 0.03;

// World position (m) -> atmosphere position (km), wrapping the flat world onto the planet around the camera. Clamped to
// the ground, as there's no air below it.
vec3 atmosphere_position(vec3 world) {
	float radius = max(atmosphere.bottom_radius + (world.y - view.ground_height) * 0.001, atmosphere.bottom_radius);
	vec2 offset = (world.xz - view.camera_to_world[3].xz) * 0.001;
	float distance = length(offset);
	if (distance < 1e-6) {
		return vec3(0.0, radius, 0.0);
	}
	float angle = distance / atmosphere.bottom_radius;
	vec2 horizontal = offset / distance * sin(angle);
	return radius * vec3(horizontal.x, cos(angle), horizontal.y);
}

// The haze's single scattering in full colour, from its red.
vec3 mie_from_red(vec3 scattering, float mie_red) {
	if (scattering.r <= 0.0) {
		return vec3(0.0);
	}
	return scattering * mie_red / scattering.r * (atmosphere.rayleigh_scattering.r / atmosphere.mie_scattering.r)
			* (atmosphere.mie_scattering / atmosphere.rayleigh_scattering);
}

float horizon_mu(float r) {
	return -safe_sqrt(1.0 - (atmosphere.bottom_radius / r) * (atmosphere.bottom_radius / r));
}

// Moves a camera in space to where its ray enters the atmosphere.
void enter_atmosphere(inout vec3 camera, vec3 direction, inout float r, inout float r_mu) {
	float d = -r_mu - sqrt(r_mu * r_mu - r * r + atmosphere.top_radius * atmosphere.top_radius);
	if (d > 0.0) {
		camera += direction * d;
		r = atmosphere.top_radius;
		r_mu += d;
	}
}

// Fraction of the sun's glow along a ray that comes from its lit air. Bit b of shadow_mask: the air from b / 32 to
// (b + 1) / 32 of the way is in shadow. Nearer air counts for more, as less of its glow is lost on the way.
vec3 glow_lit_fraction(uint shadow_mask, vec3 transmittance) {
	transmittance = max(transmittance, vec3(1e-6));
	uint lit = ~shadow_mask;
	vec3 weighted = vec3(0.0);
	float linear = 0.0;
	// Each run of lit bits.
	while (lit != 0u) {
		int first = findLSB(lit);
		uint unlit = ~(lit >> uint(first));
		int end = unlit == 0u ? 32 : min(first + findLSB(unlit), 32);
		float u0 = float(first) / 32.0;
		float u1 = float(end) / 32.0;
		weighted += pow(transmittance, vec3(u0)) - pow(transmittance, vec3(u1));
		linear += u1 - u0;
		lit = end >= 32 ? 0u : lit & ~((1u << uint(end)) - 1u);
	}
	vec3 total = 1.0 - transmittance;
	return mix(vec3(linear), weighted / max(total, vec3(1e-6)), greaterThan(total, vec3(1e-3)));
}

// Light the air between camera and point adds (Bruneton's GetSkyRadianceToPoint), and how much gets through it.
vec3 air_light(vec3 camera, vec3 point, uint shadow_mask, out vec3 transmittance) {
	vec3 direction = normalize(point - camera);
	float r = length(camera);
	float r_mu = dot(camera, direction);
	enter_atmosphere(camera, direction, r, r_mu);
	float mu = r_mu / r;
	float d = length(point - camera);
	bool ground = hits_ground(r, mu);
	transmittance = transmittance_along(r, mu, d, ground);
	float r_p = clamp_radius(sqrt(d * d + 2.0 * r * mu * d + r * r));
	float mu_s = dot(camera, view.sun_direction) / r;
	float nu = dot(direction, view.sun_direction);
	// To the edge of the atmosphere from the camera, less the same from the point.
	vec4 near = sample_scattering(scattering_texture, r, mu, mu_s, nu, ground);
	vec4 far = sample_scattering(scattering_texture, r_p, (r * mu + d) / r_p, (r * mu_s + d * nu) / r_p, nu, ground);
	vec3 scattering = near.rgb - transmittance * far.rgb;
	float mie_red = mie_from_red(near.rgb, near.a).r - transmittance.r * mie_from_red(far.rgb, far.a).r;
	// The smoothstep hides artifacts with the sun below the horizon.
	vec3 glow = mie_from_red(scattering, mie_red) * smoothstep(0.0, 0.01, mu_s) * mie_phase(nu);
	if (shadow_mask != 0u) {
		glow *= glow_lit_fraction(shadow_mask, transmittance);
	}
	return (scattering * rayleigh_phase(nu) + glow) * view.sun_light;
}

// Haze over a surface distance (m) along a ray: the light it adds, and how much of the surface's light gets through.
vec3 haze(vec3 origin, vec3 direction, float distance, uint shadow_mask, out vec3 transmittance) {
	float distance_km = distance * 0.001;
	// Nearer than this is scaled down from here: points ~6360 km from the planet's centre lack the precision.
	float evaluated_km = max(distance_km, 0.1);
	vec3 camera = atmosphere_position(origin);
	vec3 point = atmosphere_position(origin + direction * (evaluated_km * 1000.0));
	vec3 ray = normalize(point - camera);
	float r = length(camera);
	vec3 up = camera / r;
	float mu = dot(ray, up);
	float mu_horizon = horizon_mu(r);
	vec3 light;
	if (abs(mu - mu_horizon) >= HORIZON_BLEND) {
		light = air_light(camera, point, shadow_mask, transmittance);
	} else {
		float d = length(point - camera);
		vec3 tangent = normalize(ray - up * mu);
		// The lower ray must still reach d above the ground.
		float horizon_distance = safe_sqrt((r - atmosphere.bottom_radius) * (r + atmosphere.bottom_radius));
		float mu_reaching = d < horizon_distance ? -(horizon_distance * horizon_distance + d * d) / (2.0 * r * d) : mu_horizon + 0.001;
		float mu_below = max(mu_horizon - HORIZON_BLEND, mu_reaching);
		float mu_above = mu_horizon + HORIZON_BLEND;
		vec3 transmittance_below;
		vec3 transmittance_above;
		vec3 below = air_light(camera, camera + (up * mu_below + tangent * sqrt(1.0 - mu_below * mu_below)) * d, shadow_mask, transmittance_below);
		vec3 above = air_light(camera, camera + (up * mu_above + tangent * sqrt(1.0 - mu_above * mu_above)) * d, shadow_mask, transmittance_above);
		float blend = clamp((mu - mu_below) / (mu_above - mu_below), 0.0, 1.0);
		transmittance = mix(transmittance_below, transmittance_above, blend);
		light = mix(below, above, blend);
	}
	float fraction = distance_km / evaluated_km;
	transmittance = pow(transmittance, vec3(fraction));
	return light * fraction * view.brightness * view.tint;
}

// Lifts a view below the horizon to cosine mu_lifted, keeping its angle to the sun so a low sun's glow stays round.
vec3 lifted_view(vec3 direction, vec3 up, float mu, float mu_lifted) {
	vec3 sun = view.sun_direction;
	vec3 sun_horizontal = sun - up * dot(sun, up);
	float sun_length = length(sun_horizontal);
	vec3 horizontal = direction - up * mu;
	vec3 toward = sun_length > 1e-4 ? sun_horizontal / sun_length
			: (length(horizontal) > 1e-6 ? normalize(horizontal) : normalize(cross(up, vec3(1.0, 0.0, 0.0))));
	vec3 across = cross(up, toward);
	float lifted_length = sqrt(1.0 - mu_lifted * mu_lifted);
	float cos_azimuth = sun_length > 1e-4
			? clamp((dot(direction, sun) - mu_lifted * dot(sun, up)) / (lifted_length * sun_length), -1.0, 1.0)
			: dot(normalize(horizontal + toward * 1e-6), toward);
	float sin_azimuth = safe_sqrt(1.0 - cos_azimuth * cos_azimuth) * (dot(direction, across) < 0.0 ? -1.0 : 1.0);
	return up * mu_lifted + (toward * cos_azimuth + across * sin_azimuth) * lifted_length;
}

// The sky along a ray, with the sun's disc if wanted. The scene's own terrain is the ground, so rays below the horizon
// see the sky just above it.
vec3 sky(vec3 origin, vec3 direction, bool sun_disc) {
	vec3 camera = atmosphere_position(origin);
	float r = length(camera);
	vec3 up = camera / r;
	float mu_ray = dot(direction, up);
	float mu_lifted = horizon_mu(r) + 0.001; // Lower shows a dark seam at the horizon, higher visibly raises it.
	bool below = mu_ray < mu_lifted;
	vec3 ray = below ? lifted_view(direction, up, mu_ray, mu_lifted) : direction;
	float r_mu = dot(camera, ray);
	enter_atmosphere(camera, ray, r, r_mu);
	vec3 radiance = vec3(0.0);
	vec3 transmittance = vec3(1.0);
	if (r <= atmosphere.top_radius) {
		float mu = r_mu / r;
		bool ground = hits_ground(r, mu);
		transmittance = ground ? vec3(0.0) : transmittance_to_top(r, mu);
		float nu = dot(ray, view.sun_direction);
		vec4 scattering = sample_scattering(scattering_texture, r, mu, dot(camera, view.sun_direction) / r, nu, ground);
		radiance = (scattering.rgb * rayleigh_phase(nu) + mie_from_red(scattering.rgb, scattering.a) * mie_phase(nu)) * view.tint;
	}
	if (sun_disc && !below && dot(direction, view.sun_direction) > cos(atmosphere.sun_angular_radius)) {
		radiance += transmittance * atmosphere.solar_irradiance / (PI * atmosphere.sun_angular_radius * atmosphere.sun_angular_radius);
	}
	return min(radiance * view.sun_light * view.brightness, vec3(MAX_RADIANCE));
}
#endif

#ifdef PANORAMA
layout(rgba16f, set = 0, binding = 6) uniform restrict writeonly image2D panorama_image;

void main() {
	ivec2 texel = ivec2(gl_GlobalInvocationID.xy);
	// Laid out as Godot's SKY_COORDS.
	vec2 angles = (vec2(texel) + 0.5) / vec2(imageSize(panorama_image)) * vec2(2.0 * PI, PI);
	vec3 direction = vec3(sin(angles.x) * sin(angles.y), cos(angles.y), -cos(angles.x) * sin(angles.y));
	vec3 origin = view.camera_to_world[3].xyz;
	vec3 camera = atmosphere_position(origin);
	float r = length(camera);
	vec3 radiance;
	if (direction.y < horizon_mu(r)) {
		// The planet's ground, lit by the sun and sky, through the air in front of it.
		vec3 point = camera + direction * max(distance_to_ground(r, direction.y), 0.1);
		float r_ground = clamp_radius(length(point));
		float mu_s = dot(point, view.sun_direction) / r_ground;
		vec3 irradiance = atmosphere.solar_irradiance * transmittance_to_sun(r_ground, mu_s) * max(mu_s, 0.0)
				+ sample_irradiance(irradiance_texture, r_ground, mu_s) * view.tint;
		vec3 transmittance;
		vec3 light = air_light(camera, point, 0u, transmittance);
		radiance = (view.ground_color / PI * irradiance * view.sun_light * transmittance + light * view.tint) * view.brightness;
	} else {
		// Without the disc: the light itself gives the scene its highlights.
		radiance = sky(origin, direction, false);
	}
	imageStore(panorama_image, texel, vec4(min(radiance, vec3(MAX_RADIANCE)), 1.0));
}
#endif

#ifdef COMPOSITE
#ifdef MSAA
// Compute can't write multisampled colour, so this leaves scene colour * a + b as halves for the draw in
// SunshineAtmosphere.gd to blend in: x = a.rg, y = (a.b, b.r), z = b.gb. One for each pixel's near surface and, where
// it has both, one for its far surface. Near w = the samples on the far surface.
layout(set = 0, binding = 5) uniform sampler2DMS depth_texture;
layout(rgba32ui, set = 0, binding = 6) uniform restrict writeonly uimage2D near_image;
layout(rgba32ui, set = 0, binding = 7) uniform restrict writeonly uimage2D far_image;
#else
layout(set = 0, binding = 5) uniform sampler2D depth_texture;
layout(rgba16f, set = 0, binding = 6) uniform restrict image2D color_image;
#endif

const int GLOW_SHADOW_SAMPLES = 10; // Depth reads between the pixel and the sun. Fewer let glow leak into shadows.
const float GLOW_SHADOW_THICKNESS = 2.0; // How deep the scene is taken to be behind a surface, times its distance.

// Position (m) in camera space at a screen position and depth.
vec3 view_position(vec2 uv, float depth) {
	vec4 position = view.inv_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
	return position.xyz / position.w;
}

// Which air between the camera and a surface (m away) is in the scene's shadow, as glow_lit_fraction() takes it. Haze
// glows mostly around the sun, so without this a hill hiding the sun would have a halo over it.
//
// Sunlight reaching the view ray crosses the screen on the line from the pixel to the sun. Where the scene on that line
// is nearer than the sunlight, it shades a stretch of the view ray. Off screen counts as lit. The shadow fades out
// 60 to 90 degrees from the sun, where the glow is faint.
uint glow_shadow_mask(vec2 uv, float surface) {
	if (view.glow_shadows == 0 || abs(view.projection[3][3]) > 0.5) {
		return 0u; // Off, or an orthographic camera.
	}
	vec3 ray = normalize(view_position(uv, 0.0));
	vec3 sun = normalize(transpose(mat3(view.camera_to_world)) * view.sun_direction);
	float cos_angle = dot(ray, sun);
	float strength = smoothstep(0.0, 0.5, cos_angle);
	if (strength <= 0.0) {
		return 0u;
	}
	float angle = acos(min(cos_angle, 1.0));
	float min_angle = abs(view.inv_projection[1][1]) / float(view.screen_size.y); // Half a pixel.
	if (angle <= min_angle) {
		return ~0u;
	}
	float sin_angle = sin(angle);
	float scale = 32.0 / (sin_angle * surface * strength);
	// Samples get closer together towards the sun.
	float step_ratio = pow(min_angle / angle, 1.0 / float(GLOW_SHADOW_SAMPLES));
	float beta = angle * sqrt(step_ratio);
	uint mask = 0u;
	for (int i = 0; i < GLOW_SHADOW_SAMPLES; i++, beta *= step_ratio) {
		vec4 clip = view.projection * vec4((sin(beta) * ray + sin(angle - beta) * sun) / sin_angle, 1.0);
		vec2 sample_uv = clip.xy / clip.w * 0.5 + 0.5;
		if (clip.w <= 0.0 || any(lessThan(sample_uv, vec2(0.0))) || any(greaterThanEqual(sample_uv, vec2(1.0)))) {
			break;
		}
		float depth = texelFetch(depth_texture, ivec2(sample_uv * vec2(view.screen_size)), 0).r;
		if (depth <= 0.0) {
			continue;
		}
		float first = length(view_position(sample_uv, depth)) * sin(beta) * scale;
		if (first >= 31.5) {
			continue;
		}
		int first_bit = i == GLOW_SHADOW_SAMPLES - 1 ? 0 : int(round(first));
		int bits = int(min(round(first * GLOW_SHADOW_THICKNESS), 32.0)) - first_bit;
		if (bits > 0) {
			mask |= (bits >= 32 ? ~0u : (1u << uint(bits)) - 1u) << uint(first_bit);
		}
	}
	return mask;
}

// A pixel at depth becomes its colour * a + b.
void shade(vec2 uv, float depth, out vec3 a, out vec3 b) {
	mat3 to_world = mat3(view.camera_to_world);
	vec3 origin = view.camera_to_world[3].xyz + to_world * view.eye_offset;
	vec3 direction = normalize(to_world * (normalize(view_position(uv, 0.0) - view.eye_offset)));
	if (depth > 0.0) {
		float surface = length(view_position(uv, depth) - view.eye_offset);
		b = haze(origin, direction, surface, glow_shadow_mask(uv, surface), a);
	} else {
		a = vec3(0.0);
		b = sky(origin, direction, true);
	}
}

#ifdef MSAA
uvec4 shade_packed(vec2 uv, float depth, uint far_samples) {
	vec3 a;
	vec3 b;
	shade(uv, depth, a, b);
	return uvec4(packHalf2x16(a.rg), packHalf2x16(vec2(a.b, b.r)), packHalf2x16(b.gb), far_samples);
}

// Depth goes with 1 / distance, so this is the ratio of two distances.
float depth_ratio(float a, float b) {
	return a == b ? 1.0 : min(a, b) / max(a, b);
}
#endif

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, view.screen_size))) {
		return;
	}
	vec2 uv = (vec2(pixel) + 0.5) / vec2(view.screen_size);
#ifdef MSAA
	int samples = textureSamples(depth_texture);
	float nearest = 0.0;
	float farthest = 1e30;
	for (int i = 0; i < samples; i++) {
		float depth = texelFetch(depth_texture, pixel, i).r;
		nearest = max(nearest, depth);
		farthest = min(farthest, depth);
	}
	uint far_samples = 0u;
	if (depth_ratio(nearest, farthest) < 0.5) {
		for (int i = 0; i < samples; i++) {
			float depth = texelFetch(depth_texture, pixel, i).r;
			if (depth_ratio(depth, farthest) > depth_ratio(depth, nearest)) {
				far_samples |= 1u << uint(i);
			}
		}
		imageStore(far_image, pixel, shade_packed(uv, farthest, 0u));
	}
	imageStore(near_image, pixel, shade_packed(uv, nearest, far_samples));
#else
	vec3 a;
	vec3 b;
	shade(uv, texelFetch(depth_texture, pixel, 0).r, a, b);
	vec4 color = imageLoad(color_image, pixel);
	imageStore(color_image, pixel, vec4(color.rgb * a + b, color.a));
#endif
}
#endif
