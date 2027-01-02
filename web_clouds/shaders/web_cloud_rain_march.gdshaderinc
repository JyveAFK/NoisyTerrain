// WebClouds: the light and the march of the rain, shared by its own pass
// (web_cloud_rain_pass) and the cloud march, which draws rain in front of cloud.
// Needs web_cloud_rain.gdshaderinc before it.

uniform sampler3D texDetailLow : filter_linear, repeat_enable;    // billows, and streaks in the rain

// Light
uniform vec3 vc3SunDir = vec3(0.4, 0.5, 0.3);
uniform vec3 vc3SunColor = vec3(6.0, 5.6, 5.0);
uniform vec3 vc3AmbientTop = vec3(0.55, 0.7, 1.0);
uniform vec3 vc3AmbientBottom = vec3(0.35, 0.38, 0.45);
uniform vec3 vc3HorizonColor = vec3(0.7, 0.8, 0.95);

// Look of the rain (where it falls is in web_cloud_rain)
uniform int intRainSteps = 40;
uniform float fltAirDark = 0.8;            // how much darker the rain is under cloud
uniform float fltRainGlow = 1.0;           // glow with the sun behind the rain
uniform float fltRainStreaks = 0.6;
uniform vec3 vc3StreakOffset = vec3(0.0);  // origin shift and falling, in noise repeats

// How far anything is drawn, and where distance haze takes over
uniform float fltMaxDistance = 45000.0;
uniform float fltFogDistance = 30000.0;

float ign(vec2 vc2Pixel) {
	// Interleaved gradient noise, a cheap blue-ish noise for ray jitter.
	return fract(52.9829189 * fract(dot(vc2Pixel, vec2(0.06711056, 0.00583715))));
}

float henyey_greenstein(float fltCos, float fltG) {
	float fltG2 = fltG * fltG;
	return (1.0 - fltG2) / (12.5663706 * pow(max(1.0 + fltG2 - 2.0 * fltG * fltCos, 1e-4), 1.5));
}

const vec3 vc3StreakScale = vec3(1.0 / 2600.0, 1.0 / 26000.0, 1.0 / 2600.0);

// Rain along a ray, as far as fltEnd: premultiplied colour and opacity.
//
// Light comes from the weather map. Sunlight is looked up where it came through
// the clouds on its way here, so a low sun shines in under a storm's edge, and
// shines through a thin curtain of rain but not through its thick middle.
vec4 march_rain(vec3 vc3Ro, vec3 vc3Rd, float fltJitter, float fltEnd) {
	vec2 vc2Range = rain_range(vc3Ro, vc3Rd, min(min(fltMaxDistance, fltRainMapSize * 0.5), fltEnd));
	if (vc2Range.x >= vc2Range.y) {
		return vec4(0.0);
	}
	float fltCosSun = dot(vc3Rd, vc3SunDir);
	// Drops send most light straight on: silver against the sun, slate away from it.
	float fltGlow = henyey_greenstein(fltCosSun, 0.82) * 0.5 * fltRainGlow;
	float fltAround = henyey_greenstein(fltCosSun, 0.35);
	// Steps grow with distance from the start of the rain: far shafts are wide.
	const float fltFirst = 400.0;
	float fltSpan = log(1.0 + (vc2Range.y - vc2Range.x) / fltFirst);
	// A short way through the rain needs fewer steps for the same fineness.
	float fltLongest = log(1.0 + min(fltMaxDistance, fltRainMapSize * 0.5) / fltFirst);
	float fltSteps = clamp(ceil(float(intRainSteps) * fltSpan / fltLongest), 6.0, float(intRainSteps));
	float fltTransmit = 1.0;
	vec3 vc3Sum = vec3(0.0);
	float fltFrom = vc2Range.x;
	for (int intI = 0; intI < 96; intI++) {
		if (float(intI) >= fltSteps || fltTransmit < 0.02) {
			break;
		}
		float fltTo = vc2Range.x + (exp(fltSpan * (float(intI) + 1.0) / fltSteps) - 1.0) * fltFirst;
		float fltStep = fltTo - fltFrom;
		float fltT = fltFrom + fltStep * fltJitter;
		fltFrom = fltTo;
		vec3 vc3P = vc3Ro + vc3Rd * fltT;
		vec2 vc2Source = rain_source(vc3P);
		vec4 vc4Map = rain_map(vc2Source);
		if (vc4Map.z < 0.11) {
			continue;
		}
		float fltStorm = vc4Map.z;
		float fltRagged = 0.0;
		if (fltRainStreaks > 0.0) {
			float fltNoise = textureLod(texDetailLow, vec3(vc2Source.x, vc3P.y, vc2Source.y) * vc3StreakScale + vc3StreakOffset, 0.0).r;
			float fltFine = textureLod(texDetailLow, vec3(vc2Source.x, vc3P.y * 0.5, vc2Source.y) * vc3StreakScale * 3.0 + vc3StreakOffset * 3.0, 0.0).r;
			fltStorm *= 1.0 + ((fltNoise - 0.5) * 2.0 + (fltFine - 0.5) * 0.9) * fltRainStreaks;
			// Each shaft starts at its own height.
			fltRagged = (fltNoise - 0.5) * 900.0 * fltRainStreaks;
		}
		float fltSigma = rain_extinction(min(fltStorm, 1.15)) * rain_below(vc3P.y - fltRagged, vc4Map.w);
		if (fltSigma <= 0.0) {
			continue;
		}
		// A cloud far off casts a soft-edged shadow on the rain, not a line: four
		// reads round where the sunlight came in, moved a little by the jitter.
		vec2 vc2Entry = rain_sun_entry(vc3P);
		vec2 vc2Soft = normalize(vc3SunDir.xz + vec2(1e-5, 0.0)) * min(500.0 + 0.25 * length(vc2Entry - vc3P.xz), 1600.0);
		vec2 vc2Across = vec2(-vc2Soft.y, vc2Soft.x) * 0.7;
		float fltNudge = (fltJitter - 0.5) * 0.5;
		vec4 vc4Entry = 0.25 * (rain_map(vc2Entry + vc2Soft * (fltNudge - 0.75) + vc2Across * 0.25) + rain_map(vc2Entry + vc2Soft * (fltNudge - 0.25) - vc2Across * 0.75)
			+ rain_map(vc2Entry + vc2Soft * (fltNudge + 0.25) + vc2Across * 0.75) + rain_map(vc2Entry + vc2Soft * (fltNudge + 0.75) - vc2Across * 0.25));
		// Rain between here and the sun: as thick as here, and as where it came in.
		float fltToSun = min(max(fltRainTop - vc3P.y, 0.0) / max(vc3SunDir.y, 0.06), 3500.0);
		float fltOptical = (rain_extinction(fltStorm) + rain_extinction(vc4Entry.z)) * 0.5 * fltToSun;
		vec3 vc3Sun = vc3SunColor * mix(1.0, vc4Entry.x, fltAirDark) * (fltGlow * exp(-fltOptical * 0.35) + 0.22 * fltAround * exp(-fltOptical * 0.08));
		// Light seeps in from where the cloud ends: the way out of a storm is
		// brighter than the way in, and up is brighter than down.
		float fltSkyLight = mix(vc4Map.y, rain_map(vc3P.xz + vc3Rd.xz * 2200.0).y, 0.5) * (1.0 + 0.35 * vc3Rd.y);
		// Light that has soaked through a storm is grey, not blue.
		vec3 vc3SkyColor = mix(vc3AmbientBottom, vc3AmbientTop, 0.35);
		vc3SkyColor = mix(vec3(dot(vc3SkyColor, vec3(0.3, 0.6, 0.1))) * vec3(0.94, 1.0, 1.05), vc3SkyColor, min(fltSkyLight, 1.0) * 0.7);
		vec3 vc3Sky = vc3SkyColor * 1.1 * mix(1.0, fltSkyLight, fltAirDark);
		float fltStepTransmit = exp(-fltSigma * fltStep);
		float fltShare = fltTransmit * (1.0 - fltStepTransmit);
		// Distance turns it to the colour of the horizon, as it does the clouds.
		float fltFog = 1.0 - exp(-fltT / fltFogDistance);
		vc3Sum += mix(vc3Sun + vc3Sky, vc3HorizonColor, fltFog) * fltShare;
		fltTransmit *= fltStepTransmit;
	}
	// The march gives up at 2%: call that nothing, or bright cloud shows through.
	vc3Sum /= 0.98;
	float fltAlpha = min((1.0 - fltTransmit) / 0.98, 1.0);
	return vec4(vc3Sum, fltAlpha);
}
