// WebClouds: where a ray surely ends at the land, so that nothing is worked out
// behind a mountain. Looked up in the skyline (WebCloudLand). When in doubt the
// answer is "not here": a wrong one would cut a hole in the clouds.

uniform bool bolLand = false;
uniform sampler2D texSkyline : filter_nearest, repeat_enable;

const float fltLandSlopeMost = 4.0;
const float fltLandAwayMost = 20000.0;

// 0..1 in two bytes, as not every phone can draw into more.
vec2 pack_land(float fltValue) {
	float fltSteps = floor(clamp(fltValue, 0.0, 1.0) * 65535.0);
	float fltHigh = floor(fltSteps / 256.0);
	return vec2(fltHigh, fltSteps - fltHigh * 256.0) / 255.0;
}

float unpack_land(vec2 vc2Packed) {
	return dot(floor(vc2Packed * 255.0 + 0.5), vec2(256.0, 1.0)) / 65535.0;
}

// Distance along the ray, or 1e9.
float land_distance(vec3 vc3Rd) {
	if (!bolLand) {
		return 1e9;
	}
	float fltFlat = max(length(vc3Rd.xz), 1e-4);
	float fltSlope = vc3Rd.y / fltFlat;
	float fltColumn = atan(vc3Rd.z, vc3Rd.x) / TAU + 0.5;
	// Hidden only if it is on both sides.
	float fltHalf = 0.5 / float(textureSize(texSkyline, 0).x);
	vec4 vc4A = textureLod(texSkyline, vec2(fltColumn - fltHalf, 0.5), 0.0);
	vec4 vc4B = textureLod(texSkyline, vec2(fltColumn + fltHalf, 0.5), 0.0);
	float fltHidden = (min(unpack_land(vc4A.rg), unpack_land(vc4B.rg)) * 2.0 - 1.0) * fltLandSlopeMost;
	if (fltSlope >= fltHidden) {
		return 1e9;
	}
	return max(unpack_land(vc4A.ba), unpack_land(vc4B.ba)) * fltLandAwayMost / fltFlat;
}
