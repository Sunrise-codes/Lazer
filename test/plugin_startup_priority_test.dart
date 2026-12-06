@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'plugin_startup_priority_cases.dart';

void main() {
  startupPriorityTests((fixtures) async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('lazer-priority-');
    addTearDown(() => temp.delete(recursive: true));
    final root = Directory(path.join(temp.path, 'plugins'));
    for (final fixture in fixtures) {
      final directory = await Directory(
        path.join(root.path, fixture.id),
      ).create(recursive: true);
      await File(
        path.join(directory.path, 'manifest.json'),
      ).writeAsString(jsonEncode(fixture.manifest));
      await File(
        path.join(directory.path, 'main.lua'),
      ).writeAsString(fixture.source);
      if (!fixture.enabled) {
        await File(path.join(directory.path, '.disabled')).create();
      }
    }
    return PluginManager(rootDirectory: root);
  });
}
