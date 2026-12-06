#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;
uniform sampler2D uSamples;
out vec4 fragColor;

void main() {
  vec2 stepUV = 0.5 / uSize;
  vec2 uv = (2.0 * floor(FlutterFragCoord().xy) + 0.5) * stepUV;
  vec4 a = floor(texture(uSamples, uv) * 255.0 + 0.5);
  vec4 b = floor(texture(uSamples, uv + vec2(stepUV.x, 0.0)) * 255.0 + 0.5);
  vec4 c = floor(texture(uSamples, uv + vec2(0.0, stepUV.y)) * 255.0 + 0.5);
  vec4 d = floor(texture(uSamples, uv + stepUV) * 255.0 + 0.5);
  fragColor = ceil((ceil((a + b) * 0.5) + ceil((c + d) * 0.5)) * 0.5) / 255.0;
}
