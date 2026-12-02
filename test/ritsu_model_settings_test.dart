import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/ritsu/model.dart';
import 'package:lazer_nextgen/ritsu/settings.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SettingsState extends AppState {
  String? savedKey;

  @override
  Future<void> configureRitsu(RitsuConfig config, String key) async {
    ritsuConfig = config;
    savedKey = key;
  }
}

void main() {
  for (final compact in [false, true]) {
    testWidgets(
      'model settings stay usable on ${compact ? "phone" : "desktop"}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final state = _SettingsState();
        addTearDown(state.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = compact
            ? const Size(360, 700)
            : const Size(1280, 720);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            showSemanticsDebugger: false,
            theme: buildAppleTheme(
              brightness: compact ? Brightness.light : Brightness.dark,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(compact ? 1.4 : 1)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showRitsuSettings(context, state),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        final model = tester.getRect(fields.at(1));
        final window = tester.getRect(fields.at(2));
        if (compact) {
          expect(window.top, greaterThan(model.bottom));
        } else {
          expect(window.top, model.top);
          expect(window.left, greaterThan(model.right));
        }
        await tester.tap(find.text('Anthropic'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(fields.first).decoration!.hintText,
          'https://api.anthropic.com/v1',
        );
        await tester.enterText(fields.first, 'https://example.test/v1');
        await tester.enterText(fields.at(1), 'test-model');
        await tester.enterText(fields.at(2), '100');
        await tester.ensureVisible(fields.last);
        expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
        await tester.enterText(fields.last, 'example-key');
        if (compact) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(find.text('上下文窗口须在 4096 到 2000000 之间。'), findsOneWidget);
        expect(state.savedKey, isNull);
        await tester.ensureVisible(fields.at(2));
        await tester.enterText(fields.at(2), '8192');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(state.ritsuConfig.protocol, RitsuProtocol.anthropic);
        expect(state.ritsuConfig.window, 8192);
        expect(state.savedKey, 'example-key');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
