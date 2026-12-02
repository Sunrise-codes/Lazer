// SPDX-License-Identifier: AGPL-3.0-or-later
// Adapted lyric animation; reference: README.md. License: licenses/lyric_animation/AGPL-3.0.txt.
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'word_motion.dart';
import '../data/lyrics.dart';

final _cjk = RegExp(r'[぀-ヿ㐀-鿿가-힯]');

bool _emphasizesWord(LyricWord word) {
  if (word.duration < const Duration(seconds: 1)) return false;
  if (_cjk.hasMatch(word.text)) return true;
  final length = word.text.trim().characters.length;
  return length > 1 && length <= 7;
}

double _sungMs(LyricWord word) =>
    math.max(1.0, word.duration.inMicroseconds / 1000);

/// The last highlighted glyph of each word finishes its sweep at the word end.
/// Both lyric hosts keep repainting through the release of an emphasized glyph.
Duration lyricWordMotionEnd(LyricLine line) {
  var end = Duration.zero;
  for (var i = 0; i < line.words.length; i++) {
    final word = line.words[i];
    final sungMs = _sungMs(word);
    final release = _emphasizesWord(word)
        ? LyricWordMotion.releaseMs(sungMs, last: i == line.words.length - 1)
        : 0.0;
    final until =
        word.start + Duration(microseconds: ((sungMs + release) * 1000).ceil());
    if (until > end) end = until;
  }
  return end;
}

class TimedLyricText extends StatefulWidget {
  const TimedLyricText({
    super.key,
    required this.line,
    required this.style,
    required this.active,
    required this.position,
    required this.repaint,
    this.emphasis,
    this.maxLines,
    this.textAlign = TextAlign.start,
  });
  final int? maxLines;
  final LyricLine line;
  final TextStyle style;
  final bool active;
  final Duration Function() position;
  final Listenable repaint;
  final double Function()? emphasis;
  final TextAlign textAlign;
  @override
  State<TimedLyricText> createState() => _TimedLyricTextState();
}

class _TimedLyricTextState extends State<TimedLyricText> {
  _WordLayout? _layout;
  Object? _layoutKey;

  @override
  void dispose() {
    _layout?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final locale = Localizations.maybeLocaleOf(context);
        final key = (
          widget.line,
          widget.style,
          box.maxWidth,
          scaler,
          locale,
          widget.maxLines,
          widget.textAlign,
        );
        if (_layoutKey != key) {
          _layout?.dispose();
          _layout = _WordLayout(
            widget.line,
            widget.style,
            box.maxWidth,
            scaler,
            locale,
            widget.maxLines,
            widget.textAlign,
          );
          _layoutKey = key;
        }
        if (!widget.active) _layout!.releaseEffects();
        return Semantics(
          label: widget.line.text,
          child: ExcludeSemantics(
            child: CustomPaint(
              size: Size(box.maxWidth, _layout!.bright.height),
              painter: _WordPainter(
                layout: _layout!,
                position: widget.position,
                emphasis: widget.emphasis,
                animateWords: widget.active,
                repaint: widget.active ? widget.repaint : null,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Glyph {
  const _Glyph({
    required this.direction,
    required this.clip,
    required this.startMs,
    required this.sweepMs,
    required this.settledMs,
    required this.emphasisMs,
    required this.last,
  });

  final TextDirection direction;
  final Rect clip;
  final double startMs, sweepMs, settledMs;
  final double? emphasisMs;
  final bool last;
}

class _WordLayout {
  final int? maxLines;
  _WordLayout(
    this.line,
    this.style,
    this.width,
    this.scaler,
    this.locale,
    this.maxLines,
    this.textAlign,
  ) {
    bright = _paragraph(style, maxLines);
    fontSize = scaler.scale(style.fontSize ?? 22);
  }

  TextPainter _paragraph(TextStyle textStyle, int? lines) => TextPainter(
    text: TextSpan(text: line.text, style: textStyle),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    locale: locale,
    maxLines: lines,
    textAlign: textAlign,
    ellipsis: lines == null ? null : '…',
  )..layout(maxWidth: width);

  final LyricLine line;
  final TextStyle style;
  final double width;
  final TextScaler scaler;
  final Locale? locale;
  final TextAlign textAlign;
  late final TextPainter bright;
  late final double fontSize;
  _WordEffects? _effects;

  _WordEffects get effects => _effects ??= _WordEffects(this);

  void releaseEffects() {
    _effects?.dim.dispose();
    _effects = null;
  }

  void dispose() {
    releaseEffects();
    bright.dispose();
  }
}

class _WordEffects {
  _WordEffects(_WordLayout layout) {
    dim = layout._paragraph(
      layout.style.copyWith(
        color: (layout.style.color ?? Colors.black).withValues(alpha: .28),
      ),
      layout.maxLines,
    );
    fadeWidth = math.max(1.0, layout.bright.preferredLineHeight * .5);
    // A one-line overlay still follows the timing of the whole sung word.
    final full = layout.bright.didExceedMaxLines
        ? layout._paragraph(layout.style, null)
        : null;
    try {
      _prepareGlyphs(layout, full);
    } finally {
      full?.dispose();
    }
  }

  void _prepareGlyphs(_WordLayout layout, TextPainter? full) {
    final line = layout.line;
    var offset = 0;
    for (var wi = 0; wi < line.words.length; wi++) {
      final word = line.words[wi];
      final wordOffset = offset;
      final double startMs = word.start.inMicroseconds / 1000;
      final durationMs = _sungMs(word);
      final last = wi == line.words.length - 1;
      final emphasized = _emphasizesWord(word);
      final release = emphasized
          ? LyricWordMotion.releaseMs(durationMs, last: last)
          : 0.0;
      final boxes = <ui.TextBox>[];
      for (final grapheme in word.text.characters) {
        final end = offset + grapheme.length;
        final selection = TextSelection(baseOffset: offset, extentOffset: end);
        final parts = layout.bright.getBoxesForSelection(selection);
        if (parts.isNotEmpty) {
          var box = parts.first;
          // Font fallback can split a single grapheme across shaped runs.
          if (parts.length > 1) {
            var rect = box.toRect();
            for (final part in parts.skip(1)) {
              rect = rect.expandToInclude(part.toRect());
            }
            box = ui.TextBox.fromLTRBD(
              rect.left,
              rect.top,
              rect.right,
              rect.bottom,
              box.direction,
            );
          }
          if (box.right > box.left) boxes.add(box);
        }
        offset = end;
      }
      if (boxes.isEmpty) continue;
      // Follow the painted advance in reading order, including wrapped runs.
      // Both the lift and the highlight start when the feather reaches the glyph.
      final wordBoxes =
          full?.getBoxesForSelection(
            TextSelection(baseOffset: wordOffset, extentOffset: offset),
          ) ??
          boxes;
      final totalWidth = wordBoxes.fold(
        0.0,
        (sum, box) => sum + (box.right - box.left),
      );
      final msPerPixel = durationMs / (totalWidth + fadeWidth);
      var advance = 0.0;
      for (final box in boxes) {
        final rect = box.toRect();
        final onset = startMs + advance * msPerPixel;
        final sweep = (rect.width + fadeWidth) * msPerPixel;
        glyphs.add(
          _Glyph(
            direction: box.direction,
            clip: Rect.fromLTRB(
              rect.left,
              rect.top - layout.fontSize * .15,
              rect.right,
              rect.bottom + layout.fontSize * .15,
            ),
            startMs: onset,
            sweepMs: sweep,
            settledMs: onset + sweep + release,
            emphasisMs: emphasized ? durationMs : null,
            last: last,
          ),
        );
        advance += rect.width;
      }
    }
  }

  late final TextPainter dim;
  late final double fadeWidth;
  final List<_Glyph> glyphs = [];
  final Path waiting = Path();
  final Path settledEmphasized = Path();
  final Path settledOrdinary = Path();
  final List<_Glyph> animating = [];
  double _lastPositionMs = double.negativeInfinity;
  double _nextChangeMs = double.negativeInfinity;

  void updatePaintGroups(double now) {
    if (now >= _lastPositionMs && now < _nextChangeMs) {
      _lastPositionMs = now;
      return;
    }
    _lastPositionMs = now;
    _nextChangeMs = double.infinity;
    waiting.reset();
    settledEmphasized.reset();
    settledOrdinary.reset();
    animating.clear();
    for (final glyph in glyphs) {
      if (now < glyph.startMs) {
        waiting.addRect(glyph.clip);
        _nextChangeMs = math.min(_nextChangeMs, glyph.startMs);
      } else if (now < glyph.settledMs) {
        animating.add(glyph);
        _nextChangeMs = math.min(_nextChangeMs, glyph.settledMs);
      } else {
        (glyph.emphasisMs == null ? settledOrdinary : settledEmphasized)
            .addRect(glyph.clip);
      }
    }
  }
}

class _WordPainter extends CustomPainter {
  _WordPainter({
    required this.layout,
    required this.position,
    required this.emphasis,
    required this.animateWords,
    required super.repaint,
  });
  final _WordLayout layout;
  final Duration Function() position;
  final double Function()? emphasis;
  final bool animateWords;
  @override
  void paint(Canvas canvas, Size size) {
    final focus = emphasis?.call().clamp(0.0, 1.0) ?? 1.0;
    if (!animateWords || focus < .2) {
      layout.bright.paint(canvas, Offset.zero);
      return;
    }
    if (focus < 1) {
      canvas.saveLayer(
        null,
        Paint()..color = Colors.white.withValues(alpha: 1 - focus),
      );
      layout.bright.paint(canvas, Offset.zero);
      canvas.restore();
    }
    // Retain the word painter while the row exits; fade its emphasis using
    // the same spring as the row's scale and color instead of swapping to Text.
    // An opaque group has nothing to blend. Keep the layer only during the
    // focus transition, where applying alpha to the group remains necessary.
    if (focus < 1) {
      canvas.saveLayer(
        null,
        Paint()..color = Colors.white.withValues(alpha: focus),
      );
    }
    final now = position().inMicroseconds / 1000;
    final effects = layout.effects;
    effects.updatePaintGroups(now);
    _paintGroup(canvas, effects.waiting, effects.dim);
    _paintGroup(canvas, effects.settledEmphasized, layout.bright);
    _paintGroup(
      canvas,
      effects.settledOrdinary,
      layout.bright,
      dy: LyricWordMotion.liftedYEm * layout.fontSize * focus,
    );
    for (final glyph in effects.animating) {
      _paintGlyph(canvas, effects, glyph, now - glyph.startMs, focus);
    }
    if (focus < 1) canvas.restore();
  }

  void _paintGroup(
    Canvas canvas,
    Path clip,
    TextPainter text, {
    double dy = 0,
  }) {
    if (clip.getBounds().isEmpty) return;
    canvas.save();
    canvas.translate(0, dy);
    canvas.clipPath(clip);
    text.paint(canvas, Offset.zero);
    canvas.restore();
  }

  void _paintGlyph(
    Canvas canvas,
    _WordEffects effects,
    _Glyph glyph,
    double elapsed,
    double focus,
  ) {
    final wordMs = glyph.emphasisMs;
    final motion = wordMs == null
        ? LyricWordMotion.ordinary(elapsed, glyph.sweepMs)
        : LyricWordMotion.emphasizedGlyph(
            elapsed,
            glyph.sweepMs,
            wordMs,
            last: glyph.last,
          );
    canvas.save();
    canvas.translate(0, motion.yEm * layout.fontSize * focus);
    if (motion.scale != 1) {
      final center = glyph.clip.center;
      canvas.translate(center.dx, center.dy);
      canvas.scale(1, 1 + (motion.scale - 1) * focus);
      canvas.translate(-center.dx, -center.dy);
    }
    canvas.clipRect(glyph.clip);
    if (elapsed >= glyph.sweepMs) {
      layout.bright.paint(canvas, Offset.zero);
    } else {
      // Both the unsung ink and its highlight follow the same moving glyph.
      effects.dim.paint(canvas, Offset.zero);
      canvas.saveLayer(glyph.clip, Paint());
      if (motion.glow > .001) {
        final radius = motion.glowRadiusEm * layout.fontSize;
        canvas.saveLayer(
          glyph.clip,
          Paint()
            ..imageFilter = ui.ImageFilter.blur(
              sigmaX: radius,
              sigmaY: radius,
              tileMode: ui.TileMode.decal,
            )
            ..colorFilter = ColorFilter.mode(
              Colors.white.withValues(alpha: motion.glow),
              BlendMode.srcIn,
            ),
        );
        layout.bright.paint(canvas, Offset.zero);
        canvas.restore();
      }
      layout.bright.paint(canvas, Offset.zero);
      final ltr = glyph.direction == TextDirection.ltr;
      final direction = ltr ? 1.0 : -1.0;
      final distance = LyricWordMotion.maskBoundary(
        elapsed,
        glyph.sweepMs,
        glyph.clip.width + effects.fadeWidth,
      );
      final edge =
          (ltr ? glyph.clip.left : glyph.clip.right) + direction * distance;
      canvas.drawRect(
        glyph.clip,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(
            Offset(edge - direction * effects.fadeWidth, 0),
            Offset(edge, 0),
            const [Colors.white, Colors.transparent],
          ),
      );
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WordPainter oldDelegate) =>
      oldDelegate.layout != layout ||
      oldDelegate.position != position ||
      oldDelegate.emphasis != emphasis ||
      oldDelegate.animateWords != animateWords;
}
