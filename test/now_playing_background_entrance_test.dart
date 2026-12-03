import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/player/now_playing_page.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/state/ui_preferences.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/ui/background.dart';
import 'package:lazer_nextgen/ui/shell.dart';

import 'support/player_transition.dart';

const _track = Track(
  id: 'entrance',
  title: 'Entrance',
  artist: 'Artist',
  album: 'Album',
  duration: Duration(minutes: 3),
  coverSeed: 220,
);

class _PlayerState extends AppState {
  @override
  Track get current => _track;

  @override
  Future<void> ensureCurrentLyrics({bool force = false}) async {}
}

Widget _canvas(
  Key boundaryKey, {
  Track track = _track,
  AppBackgroundMode mode = AppBackgroundMode.nowPlayingDynamic,
  bool animationsEnabled = true,
  double? frameRate,
  AlbumPaletteLoader paletteLoader = albumPaletteForCover,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: AlbumBlurFlowCanvas(
    boundaryKey: boundaryKey,
    track: track,
    mode: mode,
    pageColor: Colors.black,
    animationsEnabled: animationsEnabled,
    frameRate: frameRate,
    paletteLoader: paletteLoader,
  ),
);

Future<Uint8List> _pixels(WidgetTester tester, Key key) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(key, skipOffstage: false),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: .125);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return Uint8List.sublistView(data!);
    } finally {
      image.dispose();
    }
  }))!;
}

double _meanRgbDifference(Uint8List first, Uint8List second) {
  expect(second.length, first.length);
  var difference = 0;
  for (var offset = 0; offset < first.length; offset += 4) {
    for (var channel = 0; channel < 3; channel++) {
      difference += (first[offset + channel] - second[offset + channel]).abs();
    }
  }
  return difference / (first.length ~/ 4 * 3);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Now Playing opens on the last shared frame', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    final referenceKey = GlobalKey();
    await tester.pumpWidget(_canvas(referenceKey));
    await tester.pump();
    final initial = await _pixels(tester, referenceKey);
    await tester.pump(const Duration(seconds: 13));
    final reference = await _pixels(tester, referenceKey);
    expect(_meanRgbDifference(initial, reference), greaterThan(1));

    final state = _PlayerState()
      ..autoDpiScale = false
      ..layoutStyle = AppLayoutStyle.phone
      ..backgroundMode = AppBackgroundMode.off
      ..playerBackground = AppBackgroundMode.nowPlayingDynamic;
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        theme: buildAppleTheme(brightness: Brightness.dark),
        home: AppShell(state: state),
      ),
    );
    await tester.pumpAndSettle();
    final heldTime = albumFlowClock.elapsed;
    final heldTicks = albumFlowClock.debugTicks;
    await tapNowPlayingControl(tester);
    await tester.pump();
    final page = tester.widget<NowPlayingPage>(find.byType(NowPlayingPage));
    final settled = page.entranceSettled!;
    final player = tester.widget<AlbumBlurFlow>(find.byType(AlbumBlurFlow));
    final key = player.boundaryKey!;
    expect(settled.value, isFalse);
    final entrance = await _pixels(tester, key);
    final entranceBuilds = albumFlowRenderer.debugFrameBuilds;
    await tester.pump(const Duration(milliseconds: 100));
    expect(settled.value, isFalse);
    expect(_meanRgbDifference(entrance, await _pixels(tester, key)), 0);

    await pumpPlayerTransition(
      tester,
      playerSlideAnimation(tester),
      AnimationStatus.completed,
      onMovingFrame: () {
        expect(albumFlowClock.debugTicks, heldTicks);
        expect(albumFlowRenderer.debugFrameBuilds, entranceBuilds);
      },
    );
    expect(settled.value, isTrue);
    expect(albumFlowClock.debugTicks, greaterThan(heldTicks));
    expect(albumFlowClock.elapsed, heldTime);
    final resumed = await _pixels(tester, key);
    await tester.pump(const Duration(seconds: 1));
    final moving = await _pixels(tester, key);
    await tester.pumpWidget(const SizedBox.shrink());

    expect(_meanRgbDifference(reference, resumed), 0);
    expect(_meanRgbDifference(resumed, moving), greaterThan(0));
    expect(
      _meanRgbDifference(entrance, resumed),
      0,
      reason: 'The opening frame must match the first tick at the same time.',
    );
  });

  testWidgets('a cold cover fades only after entrance', (tester) async {
    final key = GlobalKey();
    final track = _track.copyWith(coverUrl: 'fixture://cold-cover');
    final pending = Completer<AlbumCoverPalette?>();
    final transition = albumFlowConfiguration.paletteTransition;
    Widget canvas({
      required bool enabled,
      AppBackgroundMode mode = AppBackgroundMode.nowPlayingDynamic,
    }) => _canvas(
      key,
      track: track,
      mode: mode,
      animationsEnabled: enabled,
      paletteLoader: (_) => pending.future,
    );

    await tester.pumpWidget(canvas(enabled: false));
    await tester.pump(const Duration(milliseconds: 100));
    final fallback = await _pixels(tester, key);
    final heldTicks = albumFlowClock.debugTicks;
    const red = Color(0xffef2020);
    pending.complete(AlbumCoverPalette(seed: red, mesh: List.filled(5, red)));
    await tester.pump();
    await tester.pump();
    final delivered = await _pixels(tester, key);
    await tester.pump(transition);
    final waiting = await _pixels(tester, key);
    expect(albumFlowClock.debugTicks, heldTicks);

    await tester.pumpWidget(canvas(enabled: true));
    await tester.pump();
    final resumed = await _pixels(tester, key);
    await tester.pump(transition ~/ 2);
    final midway = await _pixels(tester, key);
    await tester.pump(transition ~/ 2);
    final finished = await _pixels(tester, key);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      canvas(enabled: false, mode: AppBackgroundMode.nowPlayingStatic),
    );
    await tester.pump();
    final cover = await _pixels(tester, key);
    await tester.pumpWidget(const SizedBox.shrink());
    final span = _meanRgbDifference(fallback, cover);
    expect(span, greaterThan(20));
    expect(
      _meanRgbDifference(fallback, delivered),
      0,
      reason: 'A decoded cover must not replace the frame during entrance.',
    );
    expect(_meanRgbDifference(fallback, waiting), 0);
    expect(_meanRgbDifference(fallback, resumed), 0);
    expect(
      _meanRgbDifference(fallback, midway) / span,
      inInclusiveRange(.1, .9),
    );
    expect(_meanRgbDifference(midway, cover) / span, inInclusiveRange(.1, .9));
    expect(_meanRgbDifference(finished, cover), 0);
  });

  testWidgets('a frozen canvas resumes at its FPS cap', (tester) async {
    tester.view.display.refreshRate = 120;
    addTearDown(tester.view.display.resetRefreshRate);
    final key = GlobalKey();
    await tester.pumpWidget(
      _canvas(key, animationsEnabled: false, frameRate: 20),
    );
    await tester.pump();
    final heldTicks = albumFlowClock.debugTicks;
    final heldBuilds = albumFlowRenderer.debugFrameBuilds;
    await tester.pump(const Duration(seconds: 1));
    expect(albumFlowClock.debugTicks, heldTicks);
    expect(albumFlowRenderer.debugFrameBuilds, heldBuilds);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(_canvas(key, frameRate: 20));
    await tester.pump();
    final startTicks = albumFlowClock.debugTicks;
    final startBuilds = albumFlowRenderer.debugFrameBuilds;
    for (var frame = 0; frame < 120; frame++) {
      await tester.pump(const Duration(microseconds: 8333));
    }
    expect(albumFlowClock.debugTicks - startTicks, inInclusiveRange(19, 21));
    expect(
      albumFlowRenderer.debugFrameBuilds - startBuilds,
      inInclusiveRange(19, 21),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('static album frames ignore shared time', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      _canvas(key, mode: AppBackgroundMode.nowPlayingStatic),
    );
    final original = await _pixels(tester, key);
    await tester.pumpWidget(_canvas(key));
    await tester.pump();
    await tester.pump(const Duration(seconds: 13));
    expect(
      _meanRgbDifference(original, await _pixels(tester, key)),
      greaterThan(1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      _canvas(key, mode: AppBackgroundMode.nowPlayingStatic),
    );
    final fresh = await _pixels(tester, key);
    final heldTicks = albumFlowClock.debugTicks;
    await tester.pump(const Duration(seconds: 1));
    expect(albumFlowClock.debugTicks, heldTicks);
    expect(_meanRgbDifference(original, fresh), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
