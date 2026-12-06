import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/lyrics/lyric_document.dart';
import 'package:lazer_nextgen/player/desktop_now_playing.dart';
import 'package:lazer_nextgen/player/now_playing_page.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/tv/tv_mode.dart';
import 'package:lazer_nextgen/ui/settings_page.dart';

const _track = Track(
  id: 'tv-immersive',
  title: 'TV song',
  artist: 'Artist',
  album: 'Album',
  duration: Duration(minutes: 3),
  coverSeed: 1,
);

class _TvPlayerState extends AppState {
  _TvPlayerState() {
    lyrics = const <LyricLine>[LyricLine(Duration.zero, 'A lyric line')];
  }

  final List<double> seeks = <double>[];

  @override
  Track get current => _track;

  @override
  bool get playing => true;

  @override
  void seek(double fraction) {
    seeks.add(fraction);
    super.seek(fraction);
  }

  @override
  Future<void> ensureCurrentLyrics({bool force = false}) async {}

  @override
  void playerPresentationChanged(bool visible) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('TV immersive preference defaults on and persists', () async {
    final first = AppState();
    addTearDown(first.dispose);
    final prefs = await SharedPreferences.getInstance();
    await first.restoreStartupAppearance(prefs);
    expect(first.tvAutoImmersiveEnabled, isTrue);

    await first.setTvAutoImmersiveEnabled(false);
    expect(prefs.getBool(AppState.tvAutoImmersiveKey), isFalse);

    final restored = AppState();
    addTearDown(restored.dispose);
    await restored.restoreStartupAppearance(prefs);
    expect(restored.tvAutoImmersiveEnabled, isFalse);
  });

  testWidgets('TV settings expose lyric size and line spacing', (tester) async {
    final state = AppState(deviceIsTelevision: true);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        theme: buildAppleTheme(),
        home: Scaffold(body: AppSettingsPage(state: state)),
      ),
    );

    expect(find.byKey(const ValueKey('tv-lyric-font-size')), findsOneWidget);
    expect(find.byKey(const ValueKey('lyric-line-spacing')), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-auto-immersive')), findsOneWidget);
  });

  testWidgets('TV auto immersive hides controls and remote input wakes them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _TvPlayerState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        theme: buildAppleTheme(brightness: Brightness.dark),
        home: TvScope(
          active: true,
          largeScreen: true,
          child: NowPlayingPage(state: state),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widget<DesktopNowPlaying>(find.byType(DesktopNowPlaying))
          .controlsVisible,
      isTrue,
    );
    Focus.of(
      tester.element(find.byKey(const ValueKey('desktop-play-pause'))),
    ).requestFocus();

    await tester.pump(kTvAutoImmersiveTimeout);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester
          .widget<DesktopNowPlaying>(find.byType(DesktopNowPlaying))
          .controlsVisible,
      isFalse,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      tester
          .widget<DesktopNowPlaying>(find.byType(DesktopNowPlaying))
          .controlsVisible,
      isTrue,
    );
  });

  testWidgets('TV player moves focus to the seek bar and scrubs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _TvPlayerState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        theme: buildAppleTheme(brightness: Brightness.dark),
        home: TvScope(
          active: true,
          largeScreen: true,
          child: NowPlayingPage(state: state),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final play = find.byKey(const ValueKey('desktop-play-pause'));
    final seek = find.byKey(const ValueKey('desktop-seek-bar'));
    expect(play, findsOneWidget);
    expect(seek, findsOneWidget);
    Focus.of(tester.element(play)).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(state.seeks, [0.02]);
  });
}
