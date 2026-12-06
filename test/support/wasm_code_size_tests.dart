import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/wasm_plugin_runtime.dart';

import 'wasm_module.dart';

Future<void> checkWasmCodeSizeInstallation(
  PluginManager manager,
  Future<PluginManager> Function() restart,
) async {
  const limit = 2 * 1024 * 1024;
  const browserFileLimit = 2 * 1024 * 1024;
  const browserStorageQuota = 5 * 1024 * 1024;
  const nearLimitCode = 1984 * 1024;
  const id = 'fixture.wasm-size';
  final full = wasmModule(codeBytes: nearLimitCode);
  final view = wasmModule(codeBytes: nearLimitCode, inputPointer: 128);
  expect(full.length, lessThan(browserFileLimit));
  expect(view.length, lessThan(browserFileLimit));
  expect(
    base64Encode(full).length + base64Encode(view).length,
    greaterThan(browserStorageQuota),
  );
  Uint8List package(
    Uint8List main,
    Uint8List page, {
    Uint8List? resource,
    String resourceName = 'notes.txt',
  }) {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'plugin/manifest.json',
          jsonEncode({
            'id': id,
            'name': 'Wasm size fixture',
            'type': 'other',
            'runtime': 'wasm',
            'entry': 'bin/main.wasm',
            'capabilities': ['page_canvas_v1'],
            'version': '1.0.0',
            'apiVersion': 1,
          }),
        ),
      )
      ..addFile(ArchiveFile.bytes('plugin/bin/main.wasm', main))
      ..addFile(ArchiveFile.bytes('plugin/view.wasm', page));
    if (resource != null) {
      archive.addFile(ArchiveFile.bytes('plugin/$resourceName', resource));
    }
    return ZipEncoder().encodeBytes(archive, level: 0);
  }

  final installed = await manager.importZip(package(full, view));
  expect(installed.error, isNull);
  expect(await installed.runtime!.invoke('ping'), {
    'operation': 'ping',
    'args': {},
  });
  manager = await restart();
  final restored = manager.plugins.singleWhere(
    (plugin) => plugin.manifest.id == id,
  );
  expect(restored.error, isNull);
  final page = WasmPluginRuntime(
    moduleBytes: await manager.readPageModule(restored),
  );
  try {
    expect(await page.invoke('page_event'), {
      'operation': 'page_event',
      'args': {},
    });
  } finally {
    await page.shutdown();
  }
  final small = wasmModule();
  final over = wasmModule(codeBytes: limit + 1);
  final codeError = throwsA(
    isA<FormatException>().having(
      (error) => error.message,
      'reason',
      contains('code exceeds 2 MiB'),
    ),
  );
  await expectLater(manager.importZip(package(over, small)), codeError);
  await expectLater(manager.importZip(package(small, over)), codeError);
  final largeFile = await manager.importZip(
    package(
      small,
      small,
      resource: Uint8List(17 * 1024 * 1024),
      resourceName: 'LICENSE',
    ),
  );
  expect(largeFile.error, isNull);
  expect(await largeFile.runtime!.invoke('ping'), {
    'operation': 'ping',
    'args': {},
  });
  await manager.uninstall(id);
}
