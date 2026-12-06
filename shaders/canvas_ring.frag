#include <flutter/runtime_effect.glsl>
precision highp float;
#include "canvas_coverage.glsl"

uniform vec4 uColor;
uniform float uScale;
uniform float uProfile;
uniform vec4 uTriangles[24];
out vec4 fragColor;

float triangle(vec2 pixel, vec4 a, vec4 b, vec4 c, vec4 plane, float bias) {
  float cover = resolveMask(edgeSamples(a.zw, pixel - a.xy) *
                            edgeSamples(b.zw, pixel - b.xy) *
                            edgeSamples(c.zw, pixel - c.xy), uScale);
  vec2 p = pixel - plane.xy;
  float level = p.x * plane.z + (p.y * plane.w + bias);
  if (uProfile > 0.0) level = clamp(min(level, uProfile - level) - 0.5, 0.0, 1.0);
  return cover * clamp(level * uColor.a, 0.0, 1.0);
}

void main() {
  vec2 p = floor(FlutterFragCoord().xy * abs(uScale)) + 0.5;
  float a = triangle(p, uTriangles[0], uTriangles[1], uTriangles[2], uTriangles[3],
                     uProfile > 0.0 ? 0.0 : 1.0) +
            triangle(p, uTriangles[4], uTriangles[5], uTriangles[6], uTriangles[7],
                     uProfile > 0.0 ? uProfile : 1.0);
  if (uProfile == 0.0) {
    a += triangle(p, uTriangles[8], uTriangles[9], uTriangles[10], uTriangles[11], 1.0) +
         triangle(p, uTriangles[12], uTriangles[13], uTriangles[14], uTriangles[15], 0.0) +
         triangle(p, uTriangles[16], uTriangles[17], uTriangles[18], uTriangles[19], 1.0) +
         triangle(p, uTriangles[20], uTriangles[21], uTriangles[22], uTriangles[23], 0.0);
  }
  fragColor = vec4(uColor.rgb * a, a);
}
