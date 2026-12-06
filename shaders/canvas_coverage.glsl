float cross2(vec2 a, vec2 b) {
  return a.x * b.y - a.y * b.x;
}

vec4 edgeSamples(vec2 edge, vec2 p) {
  float middle = cross2(edge, p);
  vec4 d = vec4(middle) + edge.x * vec4(0.375, 0.125, -0.125, -0.375)
                        - edge.y * vec4(-0.125, 0.375, -0.375, 0.125);
  float horizontal = 1.0 - abs(sign(edge.y));
  float inclusive = max(-sign(edge.y), -horizontal * sign(edge.x));
  return step(vec4(1.0 - inclusive), sign(d));
}

float resolveMask(vec4 mask, float scale) {
  if (scale >= 0.0) return dot(mask, vec4(0.25));
  vec2 s = mod(floor(FlutterFragCoord().xy * (-2.0 * scale)), 2.0);
  vec2 rows = mix(mask.xz, mask.yw, s.x);
  return mix(rows.x, rows.y, s.y);
}
