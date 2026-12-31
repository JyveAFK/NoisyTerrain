#[versions]

noise_windows = "#define WINDOWS";
coverage_windows = "#define WINDOWS\n#define COVERAGE";
occupancy = "#define OCCUPANCY";
distance_x = "#define DISTANCE\n#define AXIS 0";
distance_y = "#define DISTANCE\n#define AXIS 1";
distance_z = "#define DISTANCE\n#define AXIS 2";

#[compute]
#version 450

VERSION_DEFINES

// The empty space map: how far the nearest place that could hold cloud is, in boxes of cells around
// the camera (the levels), so the view raymarch can jump through clear air. It's a lower bound: a
// cell counts as occupied unless the layers' highest noise and coverage anywhere in it can't make
// cloud, and distances are between the cells' nearest faces. So a jump never passes cloud.
// Run by SunshineSDF.gd's _update_empty_space(): the windows once per noise texture, then
// occupancy and the distance along each axis whenever a level is out of date.

#ifdef WINDOWS
// The highest value in windows of 1, 2, 4... cells along each axis, starting at each cell and
// wrapping around, a set per window size stacked along z. A cell is 1 << shift texels wide.
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

#ifdef COVERAGE
layout(set = 0, binding = 0) uniform sampler2D source_texture;
#define DIMENSIONS ivec3(1, 1, 0)
#else
layout(set = 0, binding = 0) uniform sampler3D source_texture;
#define DIMENSIONS ivec3(1, 1, 1)
#endif
layout(r8, set = 0, binding = 1) uniform restrict image3D windows_image;

layout(push_constant, std430) uniform Settings {
	ivec3 cells;
	int window; // its size is 1 << window
	ivec3 texels;
	int shift;
} settings;

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, settings.cells))) {
		return;
	}
	float highest = 0.0;
	if (settings.window == 0) {
		ivec3 first = id << settings.shift;
		ivec3 last = min(first + (1 << settings.shift), settings.texels);
		for (int z = first.z; z < last.z; z++) {
			for (int y = first.y; y < last.y; y++) {
				for (int x = first.x; x < last.x; x++) {
#ifdef COVERAGE
					highest = max(highest, texelFetch(source_texture, ivec2(x, y), 0).r);
#else
					highest = max(highest, texelFetch(source_texture, ivec3(x, y, z), 0).r);
#endif
				}
			}
		}
		// Up to the next step of the 8 bit format, never down.
		highest = ceil(highest * 255.0 - 0.001) / 255.0;
	} else {
		int previous = (settings.window - 1) * settings.cells.z;
		int reach = 1 << (settings.window - 1);
		for (int i = 0; i < 8; i++) {
			ivec3 cell = (id + reach * (ivec3(i, i >> 1, i >> 2) & 1) * DIMENSIONS) % settings.cells;
			highest = max(highest, imageLoad(windows_image, cell + ivec3(0, 0, previous)).r);
		}
	}
	imageStore(windows_image, id + ivec3(0, 0, settings.window * settings.cells.z), vec4(highest));
}
#endif

#ifndef WINDOWS
#include "SunshineSDFCommon.glslinc"

// Must match SunshineSDF.gd's EMPTY_LEVEL_SIZE.
const ivec3 LEVEL_SIZE = ivec3(128, 64, 128);

layout(push_constant, std430) uniform Settings {
	vec3 origin; // The level's lowest corner.
	float pad; // How far the noise may move before the level is made again.
	vec3 cell_size;
	int level;
	ivec4 noise_cells; // Cells per axis (xyz), window sizes (w).
	ivec4 coverage_cells;
	ivec4 shifts; // Noise, coverage; layer count.
} settings;
#endif

#ifdef OCCUPANCY
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

layout(set = 0, binding = 2) uniform sampler3D noise_texture;
layout(set = 0, binding = 4) uniform sampler2D profile_texture;
layout(set = 0, binding = 13) uniform sampler2D coverage_texture;
layout(set = 0, binding = 5) uniform sampler3D noise_windows;
layout(set = 0, binding = 6) uniform sampler3D coverage_windows;
layout(r16f, set = 0, binding = 7) uniform restrict writeonly image3D result_image;

// The most windows read along one axis.
const int MAX_READS = 4;

// The highest value linear filtering can give anywhere in the box low..high (texture coordinates).
float highest_in(sampler3D windows, vec3 low, vec3 high, ivec3 texels, ivec4 cells, int shift) {
	// The texels filtering touches, then the cells holding them, wrapped so the first is inside.
	// 0.01: the filter's own rounding.
	ivec3 first = ivec3(floor(low * vec3(texels) - 0.51));
	ivec3 last = ivec3(floor(high * vec3(texels) - 0.49)) + 1;
	ivec3 span = last - first;
	first = ((first % texels) + texels) % texels;
	last = first + span;
	ivec3 count;
	for (int i = 0; i < 3; i++) {
		if (span[i] + 1 >= texels[i]) {
			first[i] = 0;
			count[i] = cells[i];
		} else {
			int end = last[i] < texels[i] ? last[i] >> shift : cells[i] + ((last[i] - texels[i]) >> shift);
			first[i] = first[i] >> shift;
			count[i] = end - first[i] + 1;
		}
	}
	int longest = max(count.x, max(count.y, count.z));
	int shortest = min(count.x, min(count.y, count.z));
	int window = max(findMSB(uint(shortest)), findMSB(uint(longest)) - 1);
	window = min(window, cells.w - 1);
	int size = 1 << window;
	ivec3 reads = (count + size - 1) >> window;
	if (max(reads.x, max(reads.y, reads.z)) > MAX_READS) {
		return 1.0; // Far more texture than the windows cover: assume the most.
	}
	float highest = 0.0;
	for (int z = 0; z < reads.z; z++) {
		for (int y = 0; y < reads.y; y++) {
			for (int x = 0; x < reads.x; x++) {
				ivec3 cell = first + max(min(ivec3(x, y, z) * size, count - size), ivec3(0));
				cell = cell % cells.xyz;
				highest = max(highest, texelFetch(windows, cell + ivec3(0, 0, window * cells.z), 0).r);
			}
		}
	}
	return highest;
}

// Whether sample_layer_density() (SunshineSDFRaymarch.glsl) could be above 0 anywhere in the box, with
// the highest of everything in it. Effectors aren't in here: the raymarch keeps clear of those.
bool could_hold_cloud(vec3 low, vec3 high, int index) {
	CloudLayer layer = cloud_layers.layers[index];
	if (layer.density <= 0.0 || high.y < layer.cloud_floor || low.y > layer.cloud_ceiling) {
		return false;
	}
	vec2 fraction = clamp((vec2(low.y, high.y) - layer.cloud_floor) / (layer.cloud_ceiling - layer.cloud_floor), 0.0, 1.0);
	if (layer.inverted != 0.0) {
		fraction = 1.0 - fraction.yx;
	}
	int width = textureSize(profile_texture, 0).x;
	int first = int(floor(fraction.x * float(width - 1) - 0.01));
	int last = int(ceil(fraction.y * float(width - 1) + 0.01));
	vec3 profile = vec3(0.0);
	for (int x = max(first, 0); x <= min(last, width - 1); x++) {
		profile = max(profile, texelFetch(profile_texture, ivec2(x, index), 0).rgb);
	}
	float coverage = layer.cloud_coverage;
	if (layer.coverage_noise_strength != 1.0) {
		vec2 coverage_low = (low.xz - settings.pad - layer.coverage_noise_offset) / layer.coverage_noise_scale;
		vec2 coverage_high = (high.xz + settings.pad - layer.coverage_noise_offset) / layer.coverage_noise_scale;
		// The z of a 2D texture: one texel, always inside.
		float noise = highest_in(coverage_windows, vec3(coverage_low, 0.5), vec3(coverage_high, 0.5),
				ivec3(textureSize(coverage_texture, 0), 1), settings.coverage_cells, settings.shifts.y);
		coverage = mix(clamp(noise + 2.0 * layer.cloud_coverage - 1.0, 0.0, 1.0), layer.cloud_coverage, layer.coverage_noise_strength);
	}
	float dimensional_profile = profile.r * clamp(coverage, 0.0, 1.0);
	if (dimensional_profile <= 0.0) {
		return false;
	}
	// The curl noise moves each noise lookup by at most this.
	vec3 reach = settings.pad + vec3(1.0, 0.2, 1.0) * abs(layer.curl_strength * profile.b) * float(params.curl_iterations);
	ivec3 texels = textureSize(noise_texture, 0);
	float detail = abs(layer.detail_strength * profile.g) / params.noise_deviation * dimensional_profile;
	float noise = highest_in(noise_windows, (low - reach - layer.noise_offset) / layer.noise_scale, (high + reach - layer.noise_offset) / layer.noise_scale,
			texels, settings.noise_cells, settings.shifts.x);
	// 0.002: half a step of an 8 bit noise, for rounding.
	float needed = 1.0 - dimensional_profile - 0.002;
	if (noise + detail * (1.0 - params.noise_mean) <= needed) {
		return false;
	}
	if (noise > needed) {
		return true;
	}
	float detail_noise = highest_in(noise_windows, (low - reach - layer.detail_noise_offset) / layer.detail_noise_scale,
			(high + reach - layer.detail_noise_offset) / layer.detail_noise_scale, texels, settings.noise_cells, settings.shifts.x);
	return noise + detail * max(detail_noise - params.noise_mean, 0.0) > needed;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	vec3 low = settings.origin + vec3(id) * settings.cell_size;
	bool occupied = false;
	for (int i = 0; i < settings.shifts.z && !occupied; i++) {
		occupied = could_hold_cloud(low, low + settings.cell_size, i);
	}
	imageStore(result_image, id, vec4(occupied ? 0.0 : 65000.0));
}
#endif

#ifdef DISTANCE
// One line of cells per thread: the distance (m) along x, then with y, then with z.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 5) uniform sampler3D source_texture;
layout(r16f, set = 0, binding = 7) uniform restrict writeonly image3D result_image;

#if AXIS == 0
const int LENGTH = LEVEL_SIZE.x;
#define CELL(i) ivec3(i, gl_GlobalInvocationID.xy)
#elif AXIS == 1
const int LENGTH = LEVEL_SIZE.y;
#define CELL(i) ivec3(gl_GlobalInvocationID.x, i, gl_GlobalInvocationID.y)
#else
const int LENGTH = LEVEL_SIZE.z;
#define CELL(i) ivec3(gl_GlobalInvocationID.xy, i)
#endif

void main() {
	float line[LENGTH];
	for (int i = 0; i < LENGTH; i++) {
		float value = texelFetch(source_texture, CELL(i), 0).r;
		line[i] = value >= 65000.0 ? 1e10 : value * value;
	}
	for (int i = 0; i < LENGTH; i++) {
		float nearest = line[i];
		// Outwards, until the gap alone is further than the nearest found.
		for (int j = 1; j < LENGTH; j++) {
			float gap = float(j - 1) * settings.cell_size[AXIS];
			if (gap * gap >= nearest || (i - j < 0 && i + j >= LENGTH)) {
				break;
			}
			float other = min(i - j >= 0 ? line[i - j] : 1e10, i + j < LENGTH ? line[i + j] : 1e10);
			nearest = min(nearest, other + gap * gap);
		}
		ivec3 cell = CELL(i);
#if AXIS == 2
		cell.z += settings.level * LENGTH;
#endif
		// Half floats round to nearest: a little less, so it's never rounded above.
		imageStore(result_image, cell, vec4(min(sqrt(nearest) * 0.999, 65000.0)));
	}
}
#endif
