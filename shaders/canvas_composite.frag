#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uBaseRect;
uniform vec4 uTopRect;
uniform vec2 uBaseSize;
uniform vec2 uTopSize;
uniform float uBrightness;
uniform float uOpacity;
uniform float uScale;
uniform vec4 uBaseEdges;
uniform vec4 uBaseUV;
uniform vec4 uBaseSource;
uniform vec4 uTopEdges;
uniform vec4 uTopUV;
uniform vec4 uTopSource;
uniform sampler2D uBase;
uniform sampler2D uTop;
out vec4 fragColor;

vec3 texelBase(vec2 p) {
  return texture(uBase, (clamp(p, vec2(0.0), uBaseSize - 1.0) + 0.5) / uBaseSize).rgb;
}

vec4 texelTop(vec2 p) {
  p = clamp(p, vec2(0.0), uTopSize - 1.0);
  vec2 packedSize = vec2(uTopSize.x, uTopSize.y + ceil(uTopSize.y / 3.0));
  vec3 rgb = texture(uTop, (p + 0.5) / packedSize).rgb;
  vec2 ap = vec2(p.x, uTopSize.y + floor(p.y / 3.0));
  vec3 mask = texture(uTop, (ap + 0.5) / packedSize).rgb;
  float lane = mod(p.y, 3.0);
  return vec4(rgb, lane < 0.5 ? mask.r : (lane < 1.5 ? mask.g : mask.b));
}

vec2 projected(vec2 pixel, vec4 edges, vec4 uv, vec4 source) {
  vec2 fromLower = (pixel - edges.zw) * uv.xy + uv.zw;
  float fromLeft = (pixel.x - edges.x) * uv.x;
  bool left = fromLeft * uv.w + fromLower.y * uv.z < uv.z * uv.w;
  return vec2(left ? fromLeft : fromLower.x, fromLower.y) * source.xy - 0.5 - source.zw;
}

// Resolve half-way samples to the nearest even byte of an RGBA8 surface.
vec3 rgba8(vec3 color) {
  vec3 bytes = color * 255.0;
  vec3 lo = floor(bytes);
  vec3 halfUp = floor(bytes + 0.5);
  vec3 rounded = mix(halfUp, lo + mod(lo, 2.0), equal(fract(bytes), vec3(0.5)));
  // Expand an RGBA8 destination to UNORM16 before blending the next layer.
  return floor(rounded * 257.0) * (1.0 / 65535.0);
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec2 pixel = floor(pos * uScale) + 0.5;
  vec2 bp = (pos - uBaseRect.xy) * uBaseSize / uBaseRect.zw - 0.5;
  if (uBaseSource.x > 0.0) bp = projected(pixel, uBaseEdges, uBaseUV, uBaseSource);
  vec2 b = floor(bp), bf = fract(bp);
  vec3 a = texelBase(b), c = texelBase(b + vec2(0, 1));
  vec3 tr = texelBase(b + vec2(1, 0)), br = texelBase(b + 1.0);
  vec3 base;
  if (uBaseSource.x > 0.0) {
    a = floor(a * 255.0 + 0.5);
    c = floor(c * 255.0 + 0.5);
    a += bf.x * (floor(tr * 255.0 + 0.5) - a);
    c += bf.x * (floor(br * 255.0 + 0.5) - c);
    base = rgba8((a + bf.y * (c - a)) * (uBrightness / 255.0));
  } else {
    base = floor(mix(mix(a, tr, bf.x), mix(c, br, bf.x), bf.y) * 255.0 + 0.5)
           * (uBrightness / 255.0);
  }
  vec2 uv = (pos - uTopRect.xy) / uTopRect.zw;
  if (uOpacity <= 0.0 || any(lessThan(uv, vec2(0))) || any(greaterThanEqual(uv, vec2(1)))) {
    fragColor = vec4(base, 1.0);
    return;
  }
  vec2 tp = uv * uTopSize - 0.5;
  if (uTopSource.x > 0.0) {
    vec2 span = uTopEdges.zw - uTopEdges.xy;
    vec2 gradient = span.yx * (1.0 / (span.x * span.y)) * uTopUV.zw;
    tp = projected(pixel, uTopEdges, vec4(gradient, uTopUV.zw), uTopSource);
  }
  vec2 t = floor(tp), tf = fract(tp);
  vec4 tl = texelTop(t), bl = texelTop(t + vec2(0, 1));
  vec4 trTop = texelTop(t + vec2(1, 0)), brTop = texelTop(t + 1.0);
  if (uTopSource.x > 0.0) {
    tl = floor(tl * 255.0 + 0.5);
    bl = floor(bl * 255.0 + 0.5);
    tl += tf.x * (floor(trTop * 255.0 + 0.5) - tl);
    bl += tf.x * (floor(brTop * 255.0 + 0.5) - bl);
    vec4 top = (tl + tf.y * (bl - tl)) * (1.0 / 255.0);
    float alpha = top.a * uOpacity;
    fragColor = vec4(rgba8(top.rgb * alpha + base * (1.0 - alpha)), 1.0);
  } else {
    vec4 top = mix(mix(tl, trTop, tf.x), mix(bl, brTop, tf.x), tf.y);
    fragColor = vec4(mix(base, top.rgb, top.a * uOpacity), 1.0);
  }
}
