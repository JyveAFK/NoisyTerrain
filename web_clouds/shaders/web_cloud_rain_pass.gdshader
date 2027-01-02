// WebClouds rain pass (canvas_item, WebGL 2 safe): a quarter of the rain part of
// the cloud image, another quarter each frame. In a small viewport of its own, as a
// graphics card saves nothing by leaving out pixels between others.
// web_cloud_rain_resolve puts the whole together.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://web_clouds/shaders/web_cloud_rain.gdshaderinc"
#include "res://web_clouds/shaders/web_cloud_rain_march.gdshaderinc"
#include "res://web_clouds/shaders/web_cloud_land.gdshaderinc"

uniform ivec2 vc2iRainSize = ivec2(8, 8);  // of the whole rain part
uniform ivec2 vc2iRainPixel = ivec2(0);
uniform vec3 vc3CamPos;
uniform mat3 matCamBasis;
uniform mat4 matInvProjection;
uniform int intFrame = 0;
uniform float fltColorEncode = 1.0;

void fragment() {
	ivec2 vc2iQuarter = (vc2iRainSize + 1) / 2;
	vec2 vc2Pixel = floor(UV * vec2(vc2iQuarter)) * 2.0 + vec2(vc2iRainPixel);
	vec2 vc2Uv = (vc2Pixel + 0.5) / vec2(vc2iRainSize);
	vec4 vc4View = matInvProjection * vec4(vc2Uv.x * 2.0 - 1.0, 1.0 - vc2Uv.y * 2.0, 0.5, 1.0);
	vec3 vc3Rd = normalize(matCamBasis * (vc4View.xyz / vc4View.w));
	vec4 vc4Rain = march_rain(vc3CamPos, vc3Rd, ign(vc2Pixel + float(intFrame % 64) * vec2(5.588238, 3.17)), land_distance(vc3Rd));
	COLOR = vec4(vc4Rain.rgb * fltColorEncode, vc4Rain.a);
}
