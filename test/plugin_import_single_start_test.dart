@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/diagnostics/app_log.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:path/path.dart' as p;

Uint8List _luaPluginZip(String id) {
  final manifest = utf8.encode(
    jsonEncode(<String, Object?>{
      'id': id,
      'name': 'Single start fixture',
      'version': '1.0.0',
      'provider': 'single_start',
      'apiVersion': 1,
      'entry': 'main.lua',
    }),
  );
  final source = utf8.encode('''
host.add_setting({id="boot", type="toggle", title="Boot", default=true})
return {call=function(operation)
  if operation == "describe" then return {} end
  return {}
end}
''');
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
    ..addFile(ArchiveFile('main.lua', source.length, source));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('IO importZip starts a Lua plugin exactly once', () async {
    const id = 'test.import-single-start';
    final temporary = await Directory.systemTemp.createTemp(
      'lazer-plugin-import-start-',
    );
    final manager = PluginManager(
      rootDirectory: Directory(p.join(temporary.path, 'plugins')),
    );
    addTearDown(() async {
      manager.dispose();
      await manager.shutdownSettled;
      await temporary.delete(recursive: true);
    });

    AppLog.shared.clear();
    final installed = await manager.importZip(_luaPluginZip(id));

    expect(installed.error, isNull);
    expect(installed.runtime, isNotNull);
    final starts = AppLog.shared
        .snapshot()
        .split('\n')
        .where(
          (line) =>
              line.contains('[lua.vm] start') &&
              line.contains('"plugin":"$id"'),
        )
        .toList();
    expect(starts, hasLength(1), reason: starts.join('\n'));
  });
}
