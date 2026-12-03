// Exercises the bundled Lua examples as ZIPs imported by the plugin manager.
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/navigation/plugin_page_routes.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_page_navigation.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/ui/plugin_startup_home.dart';

/// Packs a folder the way examples/build.bat and build.sh do: every file keeps
/// its relative path and `manifest.json` ends up at the archive root.
Future<Uint8List> _package(String directory) async {
  final root = Directory(directory);
  final archive = Archive();
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    if (entry is! File) continue;
    final bytes = await entry.readAsBytes();
    final name = entry.path
        .substring(root.path.length + 1)
        .replaceAll(r'\', '/');
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class _PageEventManager extends PluginManager {
  _PageEventManager({required super.rootDirectory});

  Future<void>? lastEvent;

  @override
  Future<void> invokePluginPageEvent(
    String pluginId,
    String pageId,
    String elementId,
    Object? value,
  ) => lastEvent = super.invokePluginPageEvent(
    pluginId,
    pageId,
    elementId,
    value,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory pluginDirectory;

  setUp(() {
    final root = Directory.systemTemp.createTempSync('lazer-example-');
    pluginDirectory = Directory('${root.path}/plugins');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  test('the bundled gateway and theme import without an error', () async {
    final plugins = PluginManager(rootDirectory: pluginDirectory);
    addTearDown(() async {
      plugins.dispose();
      await plugins.shutdownSettled;
    });

    final gateway = await plugins.importZip(
      await _package('examples/gateway-mock'),
    );
    expect(gateway.error, isNull);
    expect(gateway.manifest.id, 'example.gateway-mock');
    expect(
      plugins.gateways.map((item) => item.provider.id),
      contains('mockwave'),
    );

    final theme = await plugins.importZip(
      await _package('examples/theme-plugin'),
    );
    expect(theme.error, isNull);
    expect(theme.manifest.id, 'example.theme-atelier');
    expect(theme.theme, isNotNull);
  });

  group('bundled frontend', () {
    const home = PluginPageAddress('example.frontend', 'home');
    late _PageEventManager plugins;
    late AppState state;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      plugins = _PageEventManager(rootDirectory: pluginDirectory);
      state = AppState(pluginManager: plugins);
      addTearDown(() async {
        state.dispose();
        await plugins.shutdownSettled;
      });
      final frontend = await plugins.importZip(
        await _package('examples/frontend'),
      );
      expect(frontend.error, isNull);
      expect(frontend.manifest.id, home.pluginId);
      await state.setStartupPluginPage(home);
    });

    testWidgets('plugin and system back return to the updated startup home', (
      tester,
    ) async {
      final routes = PluginPageRoutes(state, showingWelcomeAtRoot: () => false);
      plugins.pageNavigation = routes;
      await tester.pumpWidget(
        MaterialApp(
          showSemanticsDebugger: false,
          theme: buildAppleTheme(),
          navigatorObservers: [routes],
          home: PluginStartupHome(
            state: state,
            page: state.startupPluginPage!,
            onOpenNowPlaying: () => routes.push(PluginBuiltinPage.nowPlaying),
            fallback: const Text('Built-in home'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tapControl(Finder control) async {
        await tester.runAsync(() async {
          plugins.lastEvent = null;
          await tester.tap(control);
          expect(
            plugins.lastEvent,
            isNotNull,
            reason: '$control must send a page_event',
          );
          await plugins.lastEvent!;
        });
        await tester.pumpAndSettle();
      }

      final preferences = find.text('Preferences');
      final focus = find.byType(Switch);
      final focusOff = find.text('Focus mode is off');
      final focusOn = find.text('Focus mode is on');
      expect(focusOff, findsOneWidget);
      expect(focus, findsNothing);

      await tapControl(preferences);
      expect(
        ModalRoute.of(tester.element(focus))!.settings.arguments,
        const PluginPageAddress('example.frontend', 'preferences'),
      );
      expect(tester.widget<Switch>(focus).value, isFalse);
      expect(focusOff, findsNothing);
      await tapControl(focus);
      expect(tester.widget<Switch>(focus).value, isTrue);
      expect(focusOn, findsNothing);

      await tapControl(find.text('Back to desk'));
      expect(focusOn, findsOneWidget);
      expect(focusOff, findsNothing);
      expect(focus, findsNothing);

      await tapControl(preferences);
      expect(tester.widget<Switch>(focus).value, isTrue);
      await tapControl(focus);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(focusOff, findsOneWidget);
      expect(focusOn, findsNothing);
      expect(focus, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Built-in home'), findsOneWidget);
      expect(focusOff, findsNothing);
    });
  });
}
