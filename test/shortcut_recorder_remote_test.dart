import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/state/media_shortcuts.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/tv/tv_mode.dart';
import 'package:lazer_nextgen/ui/shortcut_settings_page.dart';
import 'package:lazer_nextgen/widgets/media_shortcut_listener.dart';
import 'package:lazer_nextgen/widgets/ui_scaling.dart';

const _action = MediaShortcutAction.previousTrack;
final _entry = find.byKey(ValueKey('media-shortcut-${_action.name}'));
final _save = find.byKey(const ValueKey('shortcut-save'));
final _retry = find.byKey(const ValueKey('shortcut-record-again'));

bool _hasFocus(WidgetTester tester, Finder button) {
  final label = find.descendant(of: button, matching: find.byType(Text));
  return Focus.of(tester.element(label)).hasPrimaryFocus;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _openRecorder(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(
    MaterialApp(
      showSemanticsDebugger: false,
      theme: buildAppleTheme(),
      builder: (context, child) => UiScaling(state: state, child: child!),
      home: MediaShortcutListener(
        state: state,
        child: TvTraversalScope(
          child: TvFocusRegion(child: ShortcutSettingsPage(state: state)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  for (var step = 0; step < 3 && !_hasFocus(tester, _entry); step++) {
    await _press(tester, LogicalKeyboardKey.arrowDown);
  }
  expect(_hasFocus(tester, _entry), isTrue);
  await _press(tester, LogicalKeyboardKey.select);
  expect(find.byType(AlertDialog), findsOneWidget);
  expect(_retry, findsNothing);
}

void main() {
  late AppState state;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    state = AppState(deviceIsTelevision: true);
  });
  tearDown(() => state.dispose());

  testWidgets('D-pad records, confirms, and resumes on the edited shortcut', (
    tester,
  ) async {
    await _openRecorder(tester, state);
    const binding = MediaShortcutBinding(LogicalKeyboardKey.arrowLeft);
    await _press(tester, binding.key);
    expect(_hasFocus(tester, _save), isTrue);

    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsNothing);
    expect(state.mediaShortcutFor(_action), binding);
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('lazer_media_shortcuts');
    expect(MediaShortcutSettings.decode(stored)[_action], binding);
    expect(_hasFocus(tester, _entry), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      _hasFocus(tester, find.byKey(const ValueKey('media-shortcut-nextTrack'))),
      isTrue,
    );
  });

  testWidgets('conflict retries and a held Select needs a fresh confirm', (
    tester,
  ) async {
    const conflict = MediaShortcutBinding(LogicalKeyboardKey.arrowRight);
    const other = MediaShortcutAction.nextTrack;
    await state.setMediaShortcut(other, conflict);
    await _openRecorder(tester, state);
    await _press(tester, conflict.key);
    final save = tester.widget<FilledButton>(
      find.descendant(of: _save, matching: find.byType(FilledButton)),
    );
    expect(save.onPressed, isNull);
    expect(_hasFocus(tester, _retry), isTrue);

    await _press(tester, LogicalKeyboardKey.select);
    expect(_retry, findsNothing);
    const select = LogicalKeyboardKey.select;
    await tester.sendKeyDownEvent(select);
    await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(select);
    await tester.sendKeyUpEvent(select);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_hasFocus(tester, _save), isTrue);
    expect(state.mediaShortcutFor(_action), kDefaultMediaShortcuts[_action]);

    await _press(tester, select);
    expect(state.mediaShortcutFor(_action), const MediaShortcutBinding(select));
    expect(state.mediaShortcutFor(other), conflict);
    expect(_hasFocus(tester, _entry), isTrue);
  });

  testWidgets('D-pad cancel and system back both return to the same shortcut', (
    tester,
  ) async {
    await _openRecorder(tester, state);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsNothing);
    expect(state.mediaShortcutFor(_action), kDefaultMediaShortcuts[_action]);
    expect(_hasFocus(tester, _entry), isTrue);

    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsOneWidget);
    for (final event in const <KeyEvent>[
      KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.browserBack,
        logicalKey: LogicalKeyboardKey.goBack,
        timeStamp: Duration.zero,
      ),
      KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.browserBack,
        logicalKey: LogicalKeyboardKey.goBack,
        timeStamp: Duration(milliseconds: 1),
      ),
    ]) {
      expect(HardwareKeyboard.instance.handleKeyEvent(event), isFalse);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(_hasFocus(tester, _entry), isTrue);
    expect(MediaShortcutRecorder.active, isFalse);
  });
}
