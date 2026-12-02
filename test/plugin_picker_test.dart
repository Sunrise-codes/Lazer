import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/ui/plugin_manager_page.dart';

import 'support/windows_zip_picker.dart';

void main() {
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]) {
    testWidgets(
      '${platform.name} ZIP picker is cancellable, guards repeat clicks and recovers from errors',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('plugin-picker-'),
        ))!;
        final manager = PluginManager(rootDirectory: root);
        final state = AppState(pluginManager: manager);
        await tester.runAsync(manager.restore);
        addTearDown(() async {
          state.dispose();
          await tester.runAsync(() => root.delete(recursive: true));
        });
        const channel = MethodChannel('plugins.flutter.io/file_selector');
        var requests = 0;
        var pending = Completer<Null>();
        if (platform == TargetPlatform.windows) {
          const window = MethodChannel('window_manager');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(window, (call) async {
            expect(call.method, 'getId');
            return TestWindowsZipPicker.windowHandle;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(window, null));
          TestWindowsZipPicker(() {
            requests++;
            return pending.future;
          }).install();
        }
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            expect(platform, isNot(TargetPlatform.windows));
            requests++;
            expect(call.method, 'openFile');
            final types =
                ((call.arguments as Map)['acceptedTypeGroups'] as List).single
                    as Map;
            expect(types['extensions'], ['zip']);
            expect(types['mimeTypes'], contains('application/zip'));
            expect(
              types['uniformTypeIdentifiers'],
              contains('public.zip-archive'),
            );
            return pending.future;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            showSemanticsDebugger: false,
            theme: buildAppleTheme().copyWith(platform: platform),
            home: PluginManagerPage(state: state),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-import-action')));
        await tester.pump();
        // 按钮现在只有图标：忙碌时它自己变灰，不再换文案。
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('plugin-import-action')),
              )
              .onPressed,
          isNull,
        );
        expect(requests, 1);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        pending.complete(null);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.byKey(const ValueKey('plugin-import-action')),
          findsOneWidget,
        );
        expect(manager.plugins, isEmpty);
        pending = Completer<Null>();
        await tester.tap(find.byKey(const ValueKey('plugin-import-action')));
        await tester.pump();
        pending.completeError(
          PlatformException(
            code: 'picker_unavailable',
            message: 'Picker failed',
          ),
        );
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(
          find.descendant(
            of: dialog,
            matching: find.textContaining('Picker failed'),
          ),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('关闭')),
        );
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(
          find.byKey(const ValueKey('plugin-import-action')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
