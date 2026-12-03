import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/plugins/plugin_extensions.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_page_navigation.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/ui/plugin_manager_page.dart';
import 'package:lazer_nextgen/ui/plugin_startup_home.dart';

const _selected = PluginPageAddress('demo.frontend', 'home');

class _Manager extends PluginManager {
  final ready = Completer<void>();

  @override
  List<LuaPluginPage> pluginPages = [];

  @override
  Future<void> restore() => ready.future;

  void publish(List<String> owners) {
    pluginPages = [
      for (final owner in owners)
        LuaPluginPage.fromSpec(
          pluginId: owner,
          pluginName: owner,
          spec: {
            'id': 'home',
            'title': 'Home',
            'elements': [
              {'type': 'text', 'text': '$owner content'},
            ],
          },
        ),
    ];
    notifyListeners();
  }
}

Future<void> _mountHome(WidgetTester tester, AppState state) =>
    tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        home: PluginStartupHome(
          state: state,
          page: _selected,
          onOpenNowPlaying: () {},
          fallback: const Text('Built-in test home'),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('plugin management persists and clears the chosen launch page', (
    tester,
  ) async {
    final manager = _Manager()..ready.complete();
    final state = AppState(pluginManager: manager);
    addTearDown(state.dispose);
    manager.publish([_selected.pluginId]);
    await tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        home: PluginManagerPage(state: state),
      ),
    );
    final choice = find.byKey(const ValueKey('plugin-startup-page'));
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('demo.frontend · Home').last);
    await tester.pumpAndSettle();
    expect(state.startupPluginPage, _selected);

    final restored = AppState();
    addTearDown(restored.dispose);
    await tester.runAsync(() async {
      await restored.restoreStartupAppearance(
        await SharedPreferences.getInstance(),
      );
    });
    expect(restored.startupPluginPage, _selected);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('内置首页').last);
    await tester.pumpAndSettle();
    expect(state.startupPluginPage, isNull);
    expect(
      (await SharedPreferences.getInstance()).containsKey(
        'lazer_plugin_startup_page',
      ),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('restored plugin owns the root until the user goes back', (
    tester,
  ) async {
    final manager = _Manager();
    final state = AppState(pluginManager: manager);
    addTearDown(state.dispose);
    await _mountHome(tester, state);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    manager.publish(['other.frontend', _selected.pluginId]);
    manager.ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('demo.frontend content'), findsOneWidget);
    expect(find.text('other.frontend content'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Built-in test home'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Escape leaves a plugin home with only static text', (
    tester,
  ) async {
    final manager = _Manager()..ready.complete();
    final state = AppState(pluginManager: manager);
    addTearDown(state.dispose);
    manager.publish([_selected.pluginId]);
    await _mountHome(tester, state);
    await tester.pumpAndSettle();
    final home = tester.state<PluginStartupHomeState>(
      find.byType(PluginStartupHome),
    );
    expect(home.visiblePage, _selected);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(home.visiblePage, isNull);
    expect(find.text('Built-in test home'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'missing and disabled startup pages return to the built-in home',
    (tester) async {
      final manager = _Manager()..ready.complete();
      final state = AppState(pluginManager: manager);
      addTearDown(state.dispose);
      manager.publish(['other.frontend']);
      await _mountHome(tester, state);
      await tester.pumpAndSettle();
      expect(find.text('Built-in test home'), findsOneWidget);
      manager.publish([_selected.pluginId]);
      await tester.pumpAndSettle();
      expect(find.text('demo.frontend content'), findsOneWidget);
      manager.publish([]);
      await tester.pumpAndSettle();
      expect(find.text('Built-in test home'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
