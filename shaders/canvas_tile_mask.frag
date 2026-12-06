#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uRect;
uniform vec2 uNativeSize;
uniform vec2 uAtlasSize;
uniform float uHeader;
uniform float uIndex;
uniform float uTile;
uniform vec4 uColor;
uniform sampler2D uAtlas;
out vec4 fragColor;

void main() {
  vec2 uv = (FlutterFragCoord().xy - uRect.xy) / uRect.zw;
  vec2 p = clamp(uv * uNativeSize - 0.5, vec2(0), uNativeSize - 1.0);
  vec2 tile = floor(p / uTile);
  float cell = uIndex + tile.y * ceil(uNativeSize.x / uTile) + tile.x;
  vec2 entry = vec2(mod(cell, uAtlasSize.x), floor(cell / uAtlasSize.x));
  vec2 code = floor(texture(uAtlas, (entry + 0.5) / uAtlasSize).rg * 255.0 + 0.5);
  float id = code.x * 256.0 + code.y;
  float slot = floor(id / 3.0), stride = uTile + 2.0;
  float cols = floor(uAtlasSize.x / stride);
  vec2 origin = vec2(mod(slot, cols), floor(slot / cols)) * stride;
  vec2 at = origin + vec2(1.5, uHeader + 1.5) + (p - tile * uTile);
  vec3 mask = texture(uAtlas, at / uAtlasSize).rgb;
  float c = mod(id, 3.0);
  float a = uColor.a * (c < 0.5 ? mask.r : (c < 1.5 ? mask.g : mask.b));
  fragColor = vec4(uColor.rgb * a, a);
}
