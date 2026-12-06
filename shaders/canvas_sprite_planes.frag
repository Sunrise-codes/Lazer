#include <flutter/runtime_effect.glsl>
precision highp float;
#include "canvas_coverage.glsl"

uniform vec2 uSize;
uniform float uHeight;
uniform float uWidth;
uniform vec2 uTile;
uniform vec4 uTint;
uniform float uPixelScale;
uniform vec4 uRegion;
uniform vec4 uTrim;
// Each triangle has three coverage edges, a depth plane, two UV planes
// and the four color planes. All coefficients are prepared in device pixels.
uniform vec4 uTriangles[18];
uniform sampler2D uAtlas;
out vec4 fragColor;

float rowAlpha(float x, float y, float firstRow) {
  vec2 sampleAt = vec2(x, firstRow + floor(y / 3.0) + 0.5);
  vec3 mask = texture(uAtlas, sampleAt / uSize).rgb;
  float lane = mod(y, 3.0);
  float r = 1.0 - step(0.5, lane), b = step(1.5, lane);
  return dot(mask, vec3(r, 1.0 - r - b, b));
}

vec4 texelBytes(vec2 cell, vec2 origin, float rows) {
  vec2 p = origin + cell + 0.5;
  return floor(255.0 * vec4(texture(uAtlas, p / uSize).rgb,
                           rowAlpha(p.x, cell.y, origin.y + rows)) + 0.5);
}

// Interpolate relative to the source image before applying the integer atlas
// offset. Small masks may occupy the far side of a several-thousand-pixel atlas.
vec4 filteredSprite(vec2 p, vec4 tint) {
  vec2 integerOrigin = floor(uRegion.xy);
  if (uTrim.z > uTrim.x && uTrim.w > uTrim.y) {
    vec2 inset = min(vec2(0.5), (uTrim.zw - uTrim.xy) * 0.5);
    p = clamp(p, uTrim.xy - integerOrigin + inset, uTrim.zw - integerOrigin - inset);
  }
  p = clamp(p, 0.5 - integerOrigin, vec2(uWidth,uHeight) - 0.5 - integerOrigin) - 0.5;
  vec2 cell = integerOrigin + floor(p), f = fract(p);
  vec2 origin = vec2(0.0), last = vec2(uWidth,uHeight) - 1.0;
  float rows = uHeight;
  if (uTile.x > 0.0) {
    vec2 tile = floor(cell / uTile.x);
    float entry = tile.y * ceil(uWidth / uTile.x) + tile.x;
    vec2 address = vec2(mod(entry, uSize.x), floor(entry / uSize.x));
    vec2 id = floor(texture(uAtlas, (address + 0.5) / uSize).rg * 255.0 + 0.5);
    float block = id.x * 256.0 + id.y;
    rows = uTile.x + 1.0;
    float cols = floor(uSize.x / rows);
    origin = vec2(mod(block,cols) * rows, uTile.y + floor(block/cols) * (rows + ceil(rows/3.0)));
    cell -= tile * uTile.x;
    last = vec2(uTile.x);
  }
  vec2 next = min(cell + 1.0, last);
  vec4 tl = texelBytes(cell, origin, rows), tr = texelBytes(vec2(next.x,cell.y), origin, rows);
  vec4 bl = texelBytes(vec2(cell.x,next.y), origin, rows), br = texelBytes(next, origin, rows);
  tl += f.x * (tr - tl);
  bl += f.x * (br - bl);
  vec4 color = (tl + f.y * (bl - tl)) * (1.0 / 255.0) * tint;
  return vec4(color.rgb * color.a, color.a);
}

vec4 sampleSprite(vec2 uv) {
  vec2 p = clamp(uv, vec2(0.5), vec2(uWidth, uHeight) - 0.5);
  vec2 origin = vec2(0.0);
  float rows = uHeight;
  if (uTile.x > 0.0) {
    vec2 tile = floor((p - 0.5) / uTile.x);
    float entry = tile.y * ceil(uWidth / uTile.x) + tile.x;
    vec2 indexAt = vec2(mod(entry, uSize.x), floor(entry / uSize.x));
    vec2 id = floor(texture(uAtlas, (indexAt + 0.5) / uSize).rg * 255.0 + 0.5);
    float block = id.x * 256.0 + id.y;
    rows = uTile.x + 1.0;
    float columns = floor(uSize.x / rows);
    origin = vec2(mod(block, columns) * rows,
                  uTile.y + floor(block / columns) * (rows + ceil(rows / 3.0)));
    p -= tile * uTile.x;
  }
  vec3 rgb = texture(uAtlas, (origin + p) / uSize).rgb;
  float y = floor(p.y - 0.5);
  float mask = origin.y + rows;
  float a = mix(rowAlpha(origin.x + p.x, y, mask),
                rowAlpha(origin.x + p.x, min(y + 1.0, rows - 1.0), mask), fract(p.y - 0.5));
  a *= uTint.a;
  return vec4(rgb * uTint.rgb * a, a);
}

float coverage(vec2 p, vec4 a, vec4 b, vec4 c, vec4 bias) {
  return bias.w * resolveMask(edgeSamples(a.zw, p - a.xy) * edgeSamples(b.zw, p - b.xy) *
                              edgeSamples(c.zw, p - c.xy), uPixelScale);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  if (uPixelScale == 0.0) {
    fragColor = sampleSprite(p);
    return;
  }
  vec2 pixel = floor(p * abs(uPixelScale)) + 0.5;
  float left = coverage(pixel, uTriangles[0], uTriangles[1], uTriangles[2], uTriangles[5]);
  float right = coverage(pixel, uTriangles[9], uTriangles[10], uTriangles[11], uTriangles[14]);
  fragColor = vec4(0.0);
  if (left + right == 0.0) return;
  // A physical sample belongs to one triangle. In the resolved mode a pixel
  // can span their shared diagonal, requiring a second texture lookup.
  for (int pass = 0; pass < 2; ++pass) {
    float second = float(pass != 0 || left == 0.0);
    vec4 origin = mix(uTriangles[3], uTriangles[12], second);
    vec4 slopes = mix(uTriangles[4], uTriangles[13], second);
    vec4 bias = mix(uTriangles[5], uTriangles[14], second);
    vec4 tintX = mix(uTriangles[6], uTriangles[15], second);
    vec4 tintY = mix(uTriangles[7], uTriangles[16], second);
    vec4 tintOrigin = mix(uTriangles[8], uTriangles[17], second);
    vec2 at = pixel - origin.xy;
    float depth = at.x * origin.z + (at.y * origin.w + bias.z);
    if (depth > 0.0) {
      float factor = 1.0 / depth;
      vec2 uv = (at.x * slopes.xy + (at.y * slopes.zw + bias.xy)) * factor;
      vec4 tint = (at.x * tintX + (at.y * tintY + tintOrigin)) * factor;
      vec2 texel = uTrim.z > uTrim.x && uTrim.w > uTrim.y ? fract(uRegion.xy) + uv * uRegion.zw
                                                            : uv * vec2(uWidth,uHeight) - floor(uRegion.xy);
      fragColor += filteredSprite(texel, tint) * mix(left, right, second);
    }
    if (right == 0.0 || left == 0.0) break;
  }
}
