@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_manifest.dart';
import 'package:lazer_nextgen/plugins/plugin_package.dart';

import 'support/wasm_code_size_tests.dart';
import 'support/wasm_module.dart';

const _id = 'example.wasm.catalog';
const _example = 'examples/wasm/example.wasm.catalog-1.0.0.zip';

Uint8List _update(PluginPackage package, String version, {Uint8List? module}) {
  final archive = Archive();
  for (final entry in package.files.entries) {
    final bytes = switch (entry.key) {
      'manifest.json' => utf8.encode(
        jsonEncode({
          ...jsonDecode(utf8.decode(entry.value)) as Map<String, dynamic>,
          'version': version,
        }),
      ),
      final key when key == package.manifest.entry && module != null => module,
      _ => entry.value,
    };
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<void> _search(PluginManager manager) async {
  final gateway = manager.gateways.single;
  expect(gateway.provider.id, 'wasmdemo');
  for (final (query, expectedTitle) in [
    ('harbor', 'Harbor Lights'),
    ('orbit', 'Quiet Orbit'),
  ]) {
    final song = (await gateway.search(query)).songs.items.single;
    expect(song.id.value, query);
    expect(song.title, expectedTitle);
  }
  expect((await gateway.search('zzzz')).songs.items, isEmpty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Directory plugins;
  late PluginManager manager;
  late Uint8List zip;
  late PluginPackage package;

  Future<void> restart() async {
    manager.dispose();
    await manager.shutdownSettled;
    manager = PluginManager(rootDirectory: plugins);
    await manager.restore();
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lazer-wasm-test-');
    plugins = Directory('${temp.path}/plugins');
    manager = PluginManager(rootDirectory: plugins);
    zip = await File(_example).readAsBytes();
    package = decodePluginPackage(zip);
  });
  tearDown(() async {
    manager.dispose();
    await manager.shutdownSettled;
    await temp.delete(recursive: true);
  });

  test('ZIP installs and restores 2 MiB of code per Wasm module', () async {
    await checkWasmCodeSizeInstallation(manager, () async {
      await restart();
      return manager;
    });
  });

  test('ZIP import becomes available while another page is still waiting', () async {
    const id = 'test.waiting-page';
    final page = await Directory('${plugins.path}/$id').create(recursive: true);
    await File('${page.path}/manifest.json').writeAsString(jsonEncode({
      'id': id,
      'name': 'Waiting page',
      'version': '1.0.0',
      'apiVersion': 1,
      'type': 'other',
      'permissions': {
        'data': ['library'],
      },
    }));
    await File('${page.path}/main.lua').writeAsString('''
      host.add_page({id="tools", title="Tools", elements={
        {type="button", id="read", title="Read library"}
      }})
      return {call=function(op)
        if op == "page_event" then return host.request_permission("library") end
        return {providers={}}
      end}
    ''');
    await manager.restore();
    final prompted = Completer<void>();
    final answer = Completer<bool>();
    manager.onPermissionRequest = (_, _) {
      prompted.complete();
      return answer.future;
    };
    var reportedBusy = manager.busy;
    manager.addListener(() => reportedBusy = manager.busy);
    final install = manager.importZip(zip);
    expect(reportedBusy, isTrue);
    final event = manager.invokePluginPageEvent(id, 'tools', 'read', null);
    try {
      await prompted.future;
      await install;
      expect(manager.busy, isFalse);
      expect(reportedBusy, isFalse);
    } finally {
      answer.complete(false);
      await event;
    }
  });

  test(
    'a ninth plugin activates and all twelve restore with their own state',
    () async {
      // Seed five Lua and three Wasm plugins, like a mixed installation.
      final ids = List.generate(12, (i) => 'test.capacity-${i + 1}');
      final mainWasm = wasmModule(
        output: utf8.encode('{"ok":true,"value":{"providers":[]}}'),
      );
      Map<String, dynamic> manifest(int i) => {
        'id': ids[i],
        'name': ids[i],
        'version': '1.0.0',
        'apiVersion': 1,
        'type': 'other',
        'runtime': i < 5 ? 'lua' : 'wasm',
        'permissions': {
          'network': ['example.test'],
        },
      };
      for (var i = 0; i < 8; i++) {
        final dir = await Directory(
          '${plugins.path}/${ids[i]}',
        ).create(recursive: true);
        await File(
          '${dir.path}/manifest.json',
        ).writeAsString(jsonEncode(manifest(i)));
        if (i < 5) {
          await File(
            '${dir.path}/main.lua',
          ).writeAsString('return {call=function() return {providers={}} end}');
        } else {
          await File('${dir.path}/main.wasm').writeAsBytes(mainWasm);
        }
      }
      await manager.restore();
      void expectActive(int count) {
        expect(
          manager.plugins.map((p) => p.manifest.id),
          unorderedEquals(ids.take(count)),
        );
        for (final plugin in manager.plugins) {
          expect(plugin.error, isNull, reason: plugin.manifest.id);
          expect(plugin.runtime, isNotNull, reason: plugin.manifest.id);
        }
      }

      expectActive(8);
      for (var i = 8; i < ids.length; i++) {
        final archive = Archive()
          ..addFile(
            ArchiveFile.string('manifest.json', jsonEncode(manifest(i))),
          )
          ..addFile(ArchiveFile('main.wasm', mainWasm.length, mainWasm));
        await manager.importZip(
          Uint8List.fromList(ZipEncoder().encode(archive)),
        );
        expectActive(i + 1);
      }
      await manager.setNetworkPermission(ids[8], true);
      expectActive(12);
      await restart();
      expectActive(12);
      expect(
        manager.plugins
            .singleWhere((p) => p.manifest.id == ids[8])
            .networkGranted,
        isTrue,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the shipped Wasm ZIP searches, restores, disables and re-enables',
    () async {
      final installed = await manager.importZip(
        zip,
        expectedId: _id,
        expectedVersion: '1.0.0',
      );
      expect(installed.error, isNull);
      expect(installed.manifest.runtime, PluginRuntimeKind.wasm);
      final file = File('${plugins.path}/$_id/${installed.manifest.entry}');
      expect(
        await file.readAsBytes(),
        await File('examples/wasm/catalog/main.wasm').readAsBytes(),
      );
      await _search(manager);
      await restart();
      await _search(manager);
      final retired = manager.gateways.single;
      await manager.setEnabled(_id, false);
      expect(manager.gateways, isEmpty);
      expect(manager.plugins.single.runtime, isNull);
      await expectLater(retired.search('harbor'), throwsA(anything));
      await restart();
      expect(manager.plugins.single.enabled, isFalse);
      expect(manager.gateways, isEmpty);
      await manager.setEnabled(_id, true);
      await _search(manager);
    },
  );

  test(
    'a failed activated upgrade rolls the disk and running gateway back',
    () async {
      await manager.importZip(zip);
      await manager.importZip(_update(package, '1.1.0'));
      expect(manager.plugins.single.manifest.version, '1.1.0');
      await _search(manager);
      var attempted = false;
      manager.afterChange = () async {
        if (manager.plugins.single.manifest.version == '2.0.0') {
          attempted = true;
          throw StateError('fixture rejected new gateway binding');
        }
      };
      await expectLater(
        manager.importZip(_update(package, '2.0.0')),
        throwsStateError,
      );
      expect(attempted, isTrue, reason: 'the new version reached activation');
      expect(manager.plugins.single.manifest.version, '1.1.0');
      await _search(manager);
      await restart();
      expect(manager.plugins.single.manifest.version, '1.1.0');
      await _search(manager);
    },
  );

  test(
    'a disabled plugin still preflights upgrades and retains its last module',
    () async {
      await manager.importZip(zip);
      await manager.setEnabled(_id, false);
      final wrongDescribe = wasmModule(output: utf8.encode('[]'));
      await expectLater(
        manager.importZip(_update(package, '2.0.0', module: wrongDescribe)),
        throwsA(anything),
      );
      await restart();
      expect(manager.plugins.single.manifest.version, '1.0.0');
      expect(manager.plugins.single.enabled, isFalse);
      expect(manager.gateways, isEmpty);
      await manager.setEnabled(_id, true);
      await _search(manager);
    },
  );
}
