import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lazer_nextgen/data/lyrics.dart';
import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/lyrics/image_export.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';

const _track = Track(
  id: 'layout-test',
  title: 'Fixture',
  artist: 'Artist',
  album: 'Album',
  duration: Duration(minutes: 3),
  coverSeed: 1,
);

const _lines = [LyricLine(Duration.zero, 'Line 1')];

Future<void> _pumpDialog(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      showSemanticsDebugger: false,
      theme: buildAppleTheme(),
      home: const LyricImageDialog(track: _track, lines: _lines),
    ),
  );
  await tester.pump();
}

Rect _textRect(WidgetTester tester, String text) =>
    tester.getRect(find.text(text));

void main() {
  testWidgets('compact footer keeps primary actions side by side', (
    tester,
  ) async {
    await _pumpDialog(tester, const Size(390, 844));

    final save = _textRect(tester, '保存图片');
    final copy = _textRect(tester, '复制图片');
    final back = _textRect(tester, '返回选择');

    expect(save.center.dy, closeTo(copy.center.dy, 1));
    expect(back.top, greaterThan(save.bottom));
    expect(back.top, greaterThan(copy.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide footer keeps all actions on one row', (tester) async {
    await _pumpDialog(tester, const Size(900, 900));

    final save = _textRect(tester, '保存图片');
    final copy = _textRect(tester, '复制图片');
    final back = _textRect(tester, '返回选择');

    expect(save.center.dy, closeTo(copy.center.dy, 1));
    expect(save.center.dy, closeTo(back.center.dy, 1));
    expect(tester.takeException(), isNull);
  });
}
