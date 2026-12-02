// SPDX-License-Identifier: AGPL-3.0-or-later
// Adapted lyric animation; reference: README.md. License: licenses/lyric_animation/AGPL-3.0.txt.
import 'dart:math' as math;

double _bezier(double x, double x1, double y1, double x2, double y2) {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  final cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx;
  final cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by;
  double sampleX(double t) => ((ax * t + bx) * t + cx) * t;
  double sampleY(double t) => ((ay * t + by) * t + cy) * t;
  var lo = 0.0, hi = 1.0;
  var t = x;
  // Safeguarded Newton steps preserve the curve, including its flat ends,
  // without paying for forty bisections per glyph on every frame.
  for (var i = 0; i < 8; i++) {
    final error = sampleX(t) - x;
    if (error.abs() < 1e-13) return sampleY(t);
    if (error < 0) {
      lo = t;
    } else {
      hi = t;
    }
    final slope = (3 * ax * t + 2 * bx) * t + cx;
    final next = slope.abs() > 1e-12 ? t - error / slope : double.nan;
    t = next > lo && next < hi ? next : (lo + hi) / 2;
  }
  for (var i = 0; i < 40; i++) {
    final error = sampleX(t) - x;
    if (error.abs() < 1e-13) break;
    if (error < 0) {
      lo = t;
    } else {
      hi = t;
    }
    t = (lo + hi) / 2;
  }
  return sampleY(t);
}

double _emp(double x) => x < .5
    ? _bezier(x * 2, .2, .4, .58, 1)
    : 1 - _bezier((x - .5) * 2, .3, 0, .58, 1);
final List<double> _emphasisSamples = List<double>.unmodifiable([
  for (var i = 0; i <= 32; i++) _emp(i / 32),
]);
final List<double> _floatSamples = List<double>.unmodifiable([
  for (var i = 0; i <= 32; i++) math.sin(i / 32 * math.pi),
]);

double _sample32(double x, List<double> samples) {
  final frame = x.clamp(0.0, 1.0) * 32;
  final lower = frame.floor().clamp(0, 32), upper = (lower + 1).clamp(0, 32);
  return samples[lower] + (samples[upper] - samples[lower]) * (frame - lower);
}

class LyricWordMotion {
  const LyricWordMotion({
    this.scale = 1,
    this.xEm = 0,
    this.yEm = 0,
    this.glow = 0,
    this.glowRadiusEm = 0,
  });
  final double scale, xEm, yEm, glow, glowRadiusEm;
  static const liftedYEm = -.05;

  static double maskBoundary(
    double elapsedMs,
    double durationMs,
    double textWidth,
  ) => elapsedMs / (durationMs > 0 ? durationMs : 1) * textWidth;

  // A held syllable reaches its floating position early in the sweep.
  static double _riseProgress(double elapsedMs, double sweepMs) =>
      (elapsedMs / sweepMs.clamp(.001, 180.0)).clamp(0.0, 1.0);

  static LyricWordMotion ordinary(double elapsedMs, double durationMs) =>
      LyricWordMotion(
        yEm:
            liftedYEm *
            _bezier(_riseProgress(elapsedMs, durationMs), 0, 0, .58, 1),
      );

  static double releaseMs(double wordMs, {required bool last}) =>
      math.max(1000.0, wordMs) * (last ? .6 : .5);

  static LyricWordMotion emphasized(
    double elapsedMs,
    double durationMs,
    int index,
    int count, {
    bool last = false,
    bool holdFloat = false,
  }) {
    final span = math.max(1.0, durationMs) / math.max(1, count);
    return emphasizedGlyph(
      elapsedMs - index * span,
      span,
      durationMs,
      last: last,
      holdFloat: holdFloat,
      horizontalBias: count / 2 - index,
    );
  }

  static LyricWordMotion emphasizedGlyph(
    double elapsedMs,
    double sweepMs,
    double wordMs, {
    required bool last,
    bool holdFloat = false,
    double horizontalBias = 0,
  }) {
    final du = math.max(1000.0, wordMs);
    var amount = du / 2000, blur = du / 3000;
    amount = (amount > 1 ? math.sqrt(amount) : amount * amount * amount) * .6;
    blur = (blur > 1 ? math.sqrt(blur) : blur * blur * blur) * .5;
    if (last) {
      amount *= 1.6;
      blur *= 1.5;
    }
    amount = math.min(1.2, amount);
    blur = math.min(.8, blur);
    // Keep the emphasis swell across the sung interval, then release the glyph.
    final releasePhase =
        .5 + .5 * (elapsedMs - sweepMs) / releaseMs(wordMs, last: last);
    final singing = elapsedMs < sweepMs;
    final emp = _sample32(
      singing ? .5 * elapsedMs / sweepMs : releasePhase,
      _emphasisSamples,
    );
    final float = _sample32(
      singing ? .5 * _riseProgress(elapsedMs, sweepMs) : releasePhase,
      _floatSamples,
    );
    return LyricWordMotion(
      scale: 1 + emp * .1 * amount,
      xEm: -emp * .03 * amount * horizontalBias,
      yEm: holdFloat
          ? ordinary(elapsedMs, sweepMs).yEm
          : -emp * .025 * amount + float * liftedYEm,
      glow: emp * blur,
      glowRadiusEm: math.min(.3, blur * .3),
    );
  }
}
