@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_package.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_fonts.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_scene.dart';

import 'support/wasm_module.dart';

const fontPath = 'fonts/body.ttf';
Uint8List _package({
  String id = 'test.canvas-font',
  Object? fonts,
  Map<String, Uint8List> assets = const {},
}) {
  final module = wasmModule(output: utf8.encode('{"providers":[]}'));
  final manifest = {
    'id': id,
    'name': id,
    'version': '1.0.0',
    'apiVersion': 1,
    'runtime': 'wasm',
    'type': 'other',
    'capabilities': ['page_canvas_v1'],
    'fonts': ?fonts,
  };
  final archive = Archive()
    ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)));
  for (final entry in {
    'main.wasm': module,
    'view.wasm': module,
    ...assets,
  }.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only declared, present OpenType files can be installed', () {
    final bytes = Uint8List(32);
    final assets = {fontPath: bytes};
    for (final decl in [
      ['invalid'],
      {'bad alias': fontPath},
      {'body': '../font.ttf'},
      {'body': 'fonts/font.js'},
      {'body': 'fonts/missing.otf'},
      {'body': fontPath},
      null,
    ]) {
      expect(
        () => decodePluginPackage(_package(fonts: decl, assets: assets)),
        throwsFormatException,
      );
    }
    expect(decodePluginPackage(_package()).manifest.fonts, isEmpty);
  });

  test(
    'fonts persist and replacements get fresh plugin-scoped families',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'plugin-font-test-',
      );
      var manager = PluginManager(rootDirectory: directory);
      addTearDown(() async {
        manager.dispose();
        await manager.shutdownSettled;
        await directory.delete(recursive: true);
      });
      final first = await File(
        'assets/fonts/RobotoMono-Regular.ttf',
      ).readAsBytes();
      final second = await File('assets/fonts/Saira.ttf').readAsBytes();
      Uint8List bundle(Uint8List face, {String id = 'test.canvas-font'}) =>
          _package(id: id, fonts: {'body': fontPath}, assets: {fontPath: face});
      final installed = await manager.importZip(bundle(first));
      final original = (await PluginCanvasFonts.load(
        manager,
        installed,
      ))['body']!;
      manager.dispose();
      await manager.shutdownSettled;
      manager = PluginManager(rootDirectory: directory);
      await manager.restore();
      final restored = manager.plugins.single;
      expect((await manager.readPageFonts(restored))['body'], first);
      expect(
        (await PluginCanvasFonts.load(manager, restored))['body'],
        original,
      );

      final other = await manager.importZip(
        bundle(first, id: 'test.other-font'),
      );
      expect(
        (await PluginCanvasFonts.load(manager, other))['body'],
        isNot(original),
      );
      final replaced = await manager.importZip(bundle(second));
      expect(
        (await PluginCanvasFonts.load(manager, replaced))['body'],
        isNot(original),
      );
      await expectLater(manager.readPageFonts(restored), throwsStateError);
      await expectLater(
        manager.importZip(bundle(Uint8List(16))),
        throwsFormatException,
      );
      expect((await manager.readPageFonts(replaced))['body'], second);
      final legacy = await manager.importZip(_package());
      expect(await manager.readPageFonts(legacy), isEmpty);
    },
  );

  testWidgets(
    'text and buttons resolve ordered local aliases or use their defaults',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          showSemanticsDebugger: false,
          home: PluginCanvasScene(
            assets: const {},
            fontFamilies: const {'body': 'PluginBody', 'cjk': 'PluginCjk'},
            mesh: const SizedBox.shrink(),
            coverUrl: null,
            onAction: (_) {},
            layers: const [
              [
                'text',
                0,
                0,
                240,
                30,
                'custom',
                18,
                -1,
                800,
                'left',
                false,
                null,
                0,
                ['unknown', 'body', 'cjk'],
              ],
              [
                'button',
                0,
                40,
                120,
                30,
                'go',
                'start',
                0,
                -1,
                18,
                8,
                null,
                true,
                'body',
                600,
              ],
              ['text', 0, 80, 160, 30, 'legacy'],
              ['button', 0, 120, 160, 30, 'back', 'legacy button'],
            ],
          ),
        ),
      );
      TextStyle style(String value) =>
          tester.widget<Text>(find.text(value)).style!;
      expect(style('custom').fontFamily, 'PluginBody');
      expect(style('custom').fontFamilyFallback, ['PluginCjk']);
      expect(style('start').fontFamily, 'PluginBody');
      expect(style('start').fontWeight, FontWeight.w600);
      expect(style('legacy').fontFamily, 'Roboto');
      expect(style('legacy button').fontFamily, isNull);
      expect(style('legacy button').fontWeight, FontWeight.w800);
    },
  );
}
