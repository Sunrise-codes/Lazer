@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'plugin_startup_priority_cases.dart';

void main() {
  startupPriorityTests((fixtures) async {
    SharedPreferences.setMockInitialValues({
      for (final fixture in fixtures)
        'lazer.web.plugin.${fixture.id}': jsonEncode({
          'manifest': fixture.manifest,
          'sources': {'main.lua': fixture.source},
          'enabled': fixture.enabled,
        }),
    });
    return PluginManager();
  });
}
