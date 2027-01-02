// WebClouds: the skyline (see WebCloudLand). Each column is a way to look, all round.
// It holds the steepest slope at which the land surely still hides what is behind,
// and the distance to there. Worked out for a few hundred pixels once a frame, so
// that no ray of the clouds has to search for mountains.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://web_clouds/shaders/web_cloud_land.gdshaderinc"

uniform sampler2D texLand : filter_linear, repeat_enable;  // heights in the scene; far down = not known yet
uniform vec3 vc3LandEye = vec3(0.0);     // the camera: its place on the map, and its height
uniform float fltLandSize = 32000.0;
uniform float fltLandCell = 125.0;

const int intSteps = 64;

float land_height(vec2 vc2Flat) {
	return textureLod(texLand, vc2Flat / fltLandSize, 0.0).r;
}

void fragment() {
	float fltAngle = (UV.x - 0.5) * TAU;
	vec2 vc2Way = vec2(cos(fltAngle), sin(fltAngle));
	float fltBest = -fltLandSlopeMost;
	float fltBestAway = 0.0;
	// The map reaches half its size each way, less what the camera may have moved.
	float fltReach = fltLandSize * 0.45;
	float fltGrow = pow(fltReach / 300.0, 1.0 / float(intSteps - 1));
	float fltAway = 300.0;
	for (int intI = 0; intI < intSteps; intI++) {
		vec2 vc2At = vc3LandEye.xz + vc2Way * fltAway;
		// The lowest all round, or a gap between two points of the map would be missed.
		vec2 vc2Side = vec2(fltLandCell, 0.0);
		float fltLand = land_height(vc2At);
		fltLand = min(fltLand, min(land_height(vc2At + vc2Side.xy), land_height(vc2At - vc2Side.xy)));
		fltLand = min(fltLand, min(land_height(vc2At + vc2Side.yx), land_height(vc2At - vc2Side.yx)));
		// Well below that: last frame's picture, the softness of a small image and the
		// coarse map all shift the outline a little.
		float fltSlope = (fltLand - 20.0 - vc3LandEye.y) / fltAway - 0.014;
		if (fltSlope > fltBest) {
			fltBest = fltSlope;
			fltBestAway = fltAway;
		}
		fltAway *= fltGrow;
	}
	COLOR = vec4(pack_land((min(fltBest, fltLandSlopeMost) / fltLandSlopeMost) * 0.5 + 0.5), pack_land(fltBestAway / fltLandAwayMost));
}
