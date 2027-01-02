// WebClouds: the rain part of the cloud image, put together from the quarter of its
// pixels that web_cloud_rain_pass drew this frame and the last image, moved to
// where it is now. Used by whichever shader draws the whole cloud image. Needs
// texHistory, matPrevViewProj, matInvProjection, matCamBasis, vc3CamPos and
// bolHistoryValid. Colours stay as they are stored.

uniform bool bolRainPicture = false;
uniform sampler2D texRainNew : filter_linear, repeat_disable;
uniform ivec2 vc2iRainPixel = ivec2(0);  // which of each 2x2 was drawn

// How much of the last image stays: where a new pixel was drawn, and elsewhere.
const float fltRainKeepDrawn = 0.7;
const float fltRainKeepOthers = 0.97;
// Rain is soft and far, so one distance does to line it up with the last image.
const float fltRainSeen = 3000.0;

// Rain part of last frame's image, or a negative alpha where it was off screen.
vec4 rain_history(vec3 vc3World, vec2 vc2Corner, vec2 vc2Size) {
	vec4 vc4Clip = matPrevViewProj * vec4(vc3World, 1.0);
	vec2 vc2Uv = vec2(vc4Clip.x, -vc4Clip.y) / max(vc4Clip.w, 1e-4) * 0.5 + 0.5;
	if (vc4Clip.w <= 0.0 || any(lessThan(vc2Uv, vec2(0.0))) || any(greaterThan(vc2Uv, vec2(1.0)))) {
		return vec4(0.0, 0.0, 0.0, -1.0);
	}
	vec2 vc2At = vc2Corner + clamp(vc2Uv * vc2Size, vec2(0.5), vc2Size - 0.5);
	return textureLod(texHistory, vc2At / vec2(textureSize(texHistory, 0)), 0.0);
}

vec4 rain_resolve(ivec2 vc2iTexel, ivec2 vc2iSize, ivec2 vc2iCorner) {
	if (!bolRainPicture) {
		return vec4(0.0);
	}
	vec2 vc2Quarter = vec2(textureSize(texRainNew, 0));
	vec2 vc2At = clamp((vec2(vc2iTexel - vc2iRainPixel) + 1.0) * 0.5, vec2(0.5), vc2Quarter - 0.5);
	vec4 vc4Rain = textureLod(texRainNew, vc2At / vc2Quarter, 0.0);
	if (!bolHistoryValid) {
		return vc4Rain;
	}
	vec2 vc2Uv = (vec2(vc2iTexel) + 0.5) / vec2(vc2iSize);
	vec4 vc4View = matInvProjection * vec4(vc2Uv.x * 2.0 - 1.0, 1.0 - vc2Uv.y * 2.0, 0.5, 1.0);
	vec3 vc3World = vc3CamPos + normalize(matCamBasis * (vc4View.xyz / vc4View.w)) * fltRainSeen;
	vec4 vc4Last = rain_history(vc3World, vec2(vc2iCorner), vec2(vc2iSize));
	if (vc4Last.a < 0.0) {
		return vc4Rain;
	}
	// Old rain may not differ from all the new rain round it: that is a trail left by
	// a turn or a jump, or dots between the new pixels.
	ivec2 vc2iMiddle = ivec2(vc2At);
	ivec2 vc2iMost = ivec2(vc2Quarter) - 1;
	vec4 vc4Low = vc4Rain;
	vec4 vc4High = vc4Rain;
	for (int intI = 0; intI < 9; intI++) {
		vec4 vc4Near = texelFetch(texRainNew, clamp(vc2iMiddle + ivec2(intI % 3, intI / 3) - 1, ivec2(0), vc2iMost), 0);
		vc4Low = min(vc4Low, vc4Near);
		vc4High = max(vc4High, vc4Near);
	}
	vc4Last = clamp(vc4Last, vc4Low, vc4High);
	bool bolDrawn = vc2iTexel - vc2iTexel / 2 * 2 == vc2iRainPixel;
	return mix(vc4Rain, vc4Last, bolDrawn ? fltRainKeepDrawn : fltRainKeepOthers);
}
