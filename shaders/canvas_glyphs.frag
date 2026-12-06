#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uRect;
uniform vec4 uRegion;
uniform vec2 uSize;
uniform float uScale;
uniform vec4 uColor;
uniform float uStraight;
uniform float uSample;
uniform vec4 uOriginal;
uniform sampler2D uTexture;
out vec4 fragColor;

float covered(vec2 p, vec2 lo, vec2 hi) {
  return p.x >= lo.x && p.x < hi.x && p.y > lo.y && p.y <= hi.y ? 0.25 : 0.0;
}

vec2 glyphBytes(vec2 texel) {
  vec4 sampleColor = texture(uTexture, (uRegion.xy + texel + 0.5) / uSize);
  vec2 channels = uStraight > 1.5 ? sampleColor.ar : vec2(1.0, sampleColor.a);
  return floor(channels * 255.0 + 0.5);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 pixel = floor(p * uScale) + 0.5;
  vec2 lo = uRect.xy, hi = uRect.zw;
  float coverage = covered(pixel + vec2(-0.125, 0.375), lo, hi)
                 + covered(pixel + vec2( 0.375, 0.125), lo, hi)
                 + covered(pixel + vec2(-0.375,-0.125), lo, hi)
                 + covered(pixel + vec2( 0.125,-0.375), lo, hi);
  if (uSample > 0.0) {
    vec2 xy = mod(floor(p * (2.0 * uScale)), 2.0);
    vec2 offset = xy.y < 1.0
        ? (xy.x < 1.0 ? vec2(-0.125, 0.375) : vec2(0.375, 0.125))
        : (xy.x < 1.0 ? vec2(-0.375,-0.125) : vec2(0.125,-0.375));
    coverage = 4.0 * covered(pixel + offset, lo, hi);
  }
  vec2 cell = (pixel - lo) * uRegion.zw / (hi - lo);
  if (uOriginal.z > 0.0) {
    // Interpolate in the original atlas before addressing the packed mask.
    // Both triangles of a screen-space glyph share its bottom-right anchor.
    vec2 span = hi - lo;
    vec2 gradient = span.yx * (1.0 / (span.x * span.y));
    vec2 first = uOriginal.xy / uOriginal.zw;
    vec2 last = (uOriginal.xy + uRegion.zw) / uOriginal.zw;
    vec2 slope = last * gradient - first * gradient;
    vec2 pos = ((pixel - hi) * slope + last) * uOriginal.zw;
    cell = clamp(pos, vec2(0.5), uOriginal.zw - 0.5) - uOriginal.xy;
  }
  vec2 at = cell - 0.5, base = floor(at), f = fract(at);
  vec2 tl = glyphBytes(base), bl = glyphBytes(base + vec2(0, 1));
  tl += f.x * (glyphBytes(base + vec2(1, 0)) - tl);
  bl += f.x * (glyphBytes(base + vec2(1)) - bl);
  vec2 sampled = (tl + f.y * (bl - tl)) * (1.0 / 255.0);
  float a = sampled.y * uColor.a * coverage;
  vec2 ink = clamp(cell + 0.5, 0.0, 1.0) * clamp(uRegion.zw + 0.5 - cell, 0.0, 1.0);
  float tint = uStraight > 1.5 ? sampled.x : (uStraight > 0.0 ? ink.x * ink.y : 1.0);
  fragColor = vec4(uColor.rgb * (tint * a), a);
}
