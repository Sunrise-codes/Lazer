@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_web/shared_preferences_web.dart';

import 'support/wasm_browser_base_stub.dart'
    if (dart.library.js_interop) 'support/wasm_browser_base.dart';
import 'support/wasm_code_size_tests.dart';
import 'support/wasm_execution_tests.dart';

// flutter test serves test/, not web/. Stage the shipped lazer_wasm_worker.js
// and example ZIP in test/support/wasm_web_worker/ (no test double), then run
// with --platform chrome --dart-define=LAZER_WASM_TEST_BASE=/support/wasm_web_worker/.
const _base = String.fromEnvironment('LAZER_WASM_TEST_BASE');
const _zip = 'example.wasm.catalog-1.0.0.zip';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group(
    'production browser Worker',
    () {
      late void Function() restoreBase;
      setUpAll(() => restoreBase = installWorkerBase(_base));
      tearDownAll(() => restoreBase());
      group('executor', wasmExecutionTests);
      test('ZIP installs and restores 2 MiB of code per Wasm module', () async {
        SharedPreferencesPlugin.registerWith(null);
        SharedPreferences.resetStatic();
        var manager = PluginManager();
        Future<void> dispose() async {
          manager.dispose();
          await manager.shutdownSettled;
        }

        addTearDown(dispose);
        await checkWasmCodeSizeInstallation(manager, () async {
          await dispose();
          SharedPreferences.resetStatic();
          manager = PluginManager();
          await manager.restore();
          return manager;
        });
      }, timeout: const Timeout(Duration(minutes: 2)));
      test(
        'Web manager restores binary bytes and starts a fresh Worker on enable',
        () async {
          SharedPreferences.setMockInitialValues({});
          final response = await http.get(
            Uri.base.resolve(_base).resolve(_zip),
          );
          expect(
            response.statusCode,
            200,
            reason: 'the real example ZIP must be staged',
          );
          var manager = PluginManager();
          Future<void> dispose() async {
            manager.dispose();
            await manager.shutdownSettled;
          }

          addTearDown(dispose);
          final plugin = await manager.importZip(response.bodyBytes);
          expect(plugin.error, isNull);
          expect(
            (await manager.gateways.single.search(
              'harbor',
            )).songs.items.single.id.value,
            'harbor',
          );
          await dispose();
          manager = PluginManager();
          await manager.restore();
          expect(
            (await manager.gateways.single.search(
              'orbit',
            )).songs.items.single.id.value,
            'orbit',
          );
          await manager.setEnabled(plugin.manifest.id, false);
          expect(manager.gateways, isEmpty);
          await manager.setEnabled(plugin.manifest.id, true);
          expect(
            (await manager.gateways.single.search(
              'harbor',
            )).songs.items.single.title,
            'Harbor Lights',
          );
        },
      );
    },
    skip: _base.isEmpty
        ? 'Requires the production Worker and example ZIP served on this origin (LAZER_WASM_TEST_BASE).'
        : false,
  );
}
