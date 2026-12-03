import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/player/now_playing_page.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/state/media_shortcuts.dart';
import 'package:lazer_nextgen/state/ui_preferences.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/tv/tv_mode.dart';
import 'package:lazer_nextgen/ui/shell.dart';
import 'package:lazer_nextgen/ui/shortcut_settings_page.dart';

class _TvState extends AppState {
  _TvState() : super(deviceIsTelevision: true) {
    backgroundMode = AppBackgroundMode.off;
    playerBackground = AppBackgroundMode.off;
  }

  @override
  Track get current => const Track(
    id: 'tv-track',
    title: 'Current TV track',
    artist: 'Artist',
    album: 'Album',
    duration: Duration(minutes: 3),
    coverSeed: 1,
  );

  @override
  Future<void> ensureCurrentLyrics({bool force = false}) async {}
}

Future<_TvState> _mountTv(WidgetTester tester) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(1280, 720);
  addTearDown(tester.view.reset);
  final state = _TvState();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      showSemanticsDebugger: false,
      theme: buildAppleTheme(),
      builder: (context, child) => TvScope(
        active: true,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
      ),
      home: AppShell(state: state),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('upgrading shortcuts preserves the previous owner of Info', () {
    const key = MediaShortcutBinding(LogicalKeyboardKey.info);
    const openPlayer = MediaShortcutAction.openNowPlaying;
    expect(MediaShortcutSettings.decode('{}')[openPlayer], key);

    final upgraded = MediaShortcutSettings.decode(
      jsonEncode({MediaShortcutAction.mute.name: key.encode()}),
    );
    expect(upgraded[openPlayer], isNull);
    expect(mediaShortcutActionFor(upgraded, key), MediaShortcutAction.mute);
    expect(
      MediaShortcutSettings.decode(MediaShortcutSettings.encode(upgraded)),
      upgraded,
    );
  });

  testWidgets('Info opens the TV player once and Back returns to browsing', (
    tester,
  ) async {
    final state = await _mountTv(tester);
    final player = find.byType(NowPlayingPage);
    expect(player, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.info);
    await tester.sendKeyEvent(LogicalKeyboardKey.info);
    await tester.pumpAndSettle();
    expect(player, findsOneWidget);
    expect(
      find.descendant(of: player, matching: find.text(state.current.title)),
      findsWidgets,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.info);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(player, findsNothing);
    expect(
      find.byKey(const ValueKey('large-screen-now-playing')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a remapped key opens over settings and Back restores the page', (
    tester,
  ) async {
    final state = await _mountTv(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ShortcutSettingsPage(state: state),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shortcut = find.byKey(
      const ValueKey('media-shortcut-openNowPlaying'),
    );
    final button = Focus.of(
      tester.element(
        find.descendant(of: shortcut, matching: find.byType(Text)),
      ),
    );
    for (
      var step = 0;
      step < MediaShortcutAction.values.length + 3 && !button.hasPrimaryFocus;
      step++
    ) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(button.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaRecord);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
      state.mediaShortcutFor(MediaShortcutAction.openNowPlaying),
      const MediaShortcutBinding(LogicalKeyboardKey.mediaRecord),
    );
    expect(button.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.info);
    await tester.pump();
    expect(find.byType(NowPlayingPage), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaRecord);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingPage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaRecord);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingPage), findsNothing);
    expect(find.byType(ShortcutSettingsPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
