import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/lyrics/lyric_document.dart';
import 'package:lazer_nextgen/lyrics/timed_line.dart';

typedef _Ink = ({int top, int bottom, int alpha});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'LyricTest',
    )..addFont(rootBundle.load('assets/fonts/MiSans-Regular.ttf'))).load();
  });

  for (final (text, durationMs) in [
    ('春风春风', 640),
    ('Wi\u0301Wi\u0301', 1800),
  ]) {
    testWidgets(
      '$text lifts each grapheme as the highlight crosses a wrapped word',
      (tester) async {
        const style = TextStyle(
          fontFamily: 'LyricTest',
          color: Colors.white,
          fontSize: 64,
          height: 1.6,
        );
        final characters = text.characters.toList();
        final measure = TextPainter(textDirection: TextDirection.ltr)
          ..text = TextSpan(text: characters.take(2).join(), style: style)
          ..layout();
        final width = measure.width.ceilToDouble() + 1;
        measure.text = TextSpan(text: text, style: style);
        measure.layout(maxWidth: width);
        final boxes = <Rect>[];
        var offset = 0;
        for (final character in characters) {
          final end = offset + character.length;
          boxes.add(
            measure
                .getBoxesForSelection(
                  TextSelection(baseOffset: offset, extentOffset: end),
                )
                .single
                .toRect(),
          );
          offset = end;
        }
        measure.dispose();
        expect(boxes[2].top, greaterThan(boxes.first.top));

        const start = Duration(seconds: 1);
        final duration = Duration(milliseconds: durationMs);
        final clock = ValueNotifier(Duration.zero);
        addTearDown(clock.dispose);
        final capture = GlobalKey();
        Future<void> show({int? maxLines}) => tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: capture,
                child: SizedBox(
                  width: width,
                  child: TimedLyricText(
                    line: LyricLine(
                      start,
                      text,
                      words: [LyricWord(start, duration, text)],
                    ),
                    style: style,
                    active: true,
                    maxLines: maxLines,
                    position: () => clock.value,
                    repaint: clock,
                  ),
                ),
              ),
            ),
          ),
        );
        await show();

        Future<List<_Ink>> readInk() async {
          final boundary =
              capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          return (await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            try {
              final pixels = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              return boxes.map((rect) {
                var top = image.height, bottom = -1, alpha = 0;
                // Read the ink of this grapheme on its own row, including its lift.
                final y0 = (rect.top * 2 - 10).floor().clamp(0, image.height);
                final y1 = (rect.bottom * 2 + 10).ceil().clamp(0, image.height);
                for (var y = y0; y < y1; y++) {
                  for (
                    var x = (rect.left * 2).ceil() + 1;
                    x < (rect.right * 2).floor() - 1;
                    x++
                  ) {
                    final a = pixels.getUint8((y * image.width + x) * 4 + 3);
                    if (a < 32) continue;
                    if (y < top) top = y;
                    bottom = y;
                    if (a > alpha) alpha = a;
                  }
                }
                return (top: top, bottom: bottom, alpha: alpha);
              }).toList();
            } finally {
              image.dispose();
            }
          }))!;
        }

        Future<List<_Ink>> frame(double fraction) async {
          clock.value = start + duration * fraction;
          await tester.pump();
          return readInk();
        }

        // A paused playhead has no ticker to correct its first visible frame.
        final waiting = await readInk();
        expect(
          waiting.map((g) => g.alpha),
          everyElement(inInclusiveRange(50, 90)),
        );
        final first = await frame(.17);
        expect(first[0].top, lessThan(waiting[0].top));
        expect(first[0].alpha, greaterThan(waiting[0].alpha));
        expect(first.skip(1), orderedEquals(waiting.skip(1)));

        final wrapped = await frame(.57);
        expect(wrapped[2].top, lessThan(waiting[2].top));
        expect(wrapped[2].alpha, greaterThan(waiting[2].alpha));
        expect(wrapped[3], waiting[3]);
        expect(
          wrapped[0].bottom,
          lessThan(waiting[0].bottom),
          reason: 'the dim ink rises with the highlight',
        );
        final settled = await frame(2);
        expect(settled.map((g) => g.alpha), everyElement(255));
        expect(await frame(.17), first);
        expect(await frame(-.1), waiting);
        if (text.startsWith('春')) {
          await show(maxLines: 1);
          expect(
            (await frame(.17)).first,
            first.first,
            reason:
                'truncating the word in the overlay must preserve its timing',
          );
        }
      },
    );
  }
}
