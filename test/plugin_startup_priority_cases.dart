import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';

class StartupPluginFixture {
  const StartupPluginFixture(
    this.id,
    this.type,
    this.source, {
    this.permissions = const {},
    this.enabled = true,
  });

  final String id;
  final String type;
  final String source;
  final Map<String, Object> permissions;
  final bool enabled;

  Map<String, Object> get manifest => {
    'id': id,
    'name': id,
    'version': '1.0.0',
    'apiVersion': 1,
    'type': type,
    if (type == 'gateway') 'provider': 'startup',
    'permissions': permissions,
  };
}

const _slowId = 'priority.ordinary';
const _gatedSource = '''
return {call = function(operation)
  if operation == "describe" then
    host.request_permission("history")
    host.add_setting({id="ready", title="Ready", type="toggle", default=true})
    return {providers={}}
  end
end}
''';
const _history = {
  'data': ['history'],
};

const _fixtures = [
  StartupPluginFixture(_slowId, 'other', _gatedSource, permissions: _history),
  StartupPluginFixture('priority.gateway', 'gateway', '''
return {call = function(operation, args)
  if operation == "describe" then return {providers={{id="startup", name="Startup"}}} end
  if operation == "search" then return {songs={{id="result", title=args.query}}} end
end}
'''),
  StartupPluginFixture('priority.theme', 'theme', '''
return {call = function(operation)
  if operation == "describe" then
    return {providers={}, theme={elements={cornerScale=0.25}}}
  end
end}
'''),
  StartupPluginFixture(
    'priority.palette',
    'other',
    '''
return {call = function(operation)
  if operation == "describe" then
    host.set_colors({accent="#3366CC"})
    return {providers={}}
  end
end}
''',
    permissions: {'appearance': true},
  ),
  StartupPluginFixture(
    'priority.disabled-gateway',
    'gateway',
    _gatedSource,
    permissions: _history,
    enabled: false,
  ),
  StartupPluginFixture(
    'priority.disabled-other',
    'other',
    _gatedSource,
    permissions: _history,
    enabled: false,
  ),
];

void startupPriorityTests(
  Future<PluginManager> Function(List<StartupPluginFixture>) seed,
) {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final fullFirst in [false, true]) {
    final firstCall = fullFirst ? 'restore' : 'restoreStartupPlugins';
    test(
      '$firstCall first exposes priority plugins before full restore',
      () async {
        final manager = await seed(_fixtures);
        final slowEntered = Completer<void>();
        final releaseSlow = Completer<bool>();
        final prompts = <(String, String)>[];
        final accents = <Object?>[];
        manager.onPermissionRequest = (plugin, permission) async {
          prompts.add((plugin.manifest.id, permission));
          if (plugin.manifest.id != _slowId) return false;
          if (!slowEntered.isCompleted) slowEntered.complete();
          return releaseSlow.future;
        };
        manager.onColors = (request) async {
          accents.add(request['accent']);
          return {'ok': true};
        };
        addTearDown(() async {
          if (!releaseSlow.isCompleted) releaseSlow.complete(false);
          try {
            await manager.restore();
          } finally {
            manager.dispose();
            await manager.shutdownSettled;
          }
        });

        Future<List<String>> settingsAtFullRestore() async {
          await manager.restore();
          return [
            for (final setting in manager.pluginSettings) setting.pluginId,
          ];
        }

        var full = fullFirst ? settingsAtFullRestore() : null;
        await manager.restoreStartupPlugins();
        final gateway = manager.gateways.single;
        expect(gateway.connectionId, 'priority.gateway');
        expect(manager.activeTheme?.cornerScale, 0.25);
        expect(accents, [0xFF3366CC]);
        expect(manager.pluginSettings, isEmpty);

        full ??= settingsAtFullRestore();
        expect(
          await Future.any([
            slowEntered.future.then((_) => true),
            full.then((_) => false),
          ]),
          isTrue,
          reason:
              'restore() completed before the ordinary plugin requested permission',
        );
        final search = await gateway.search('priority search');
        expect(search.songs.items.single.title, 'priority search');
        releaseSlow.complete(false);

        expect(await full, [_slowId]);
        expect(prompts, [(_slowId, 'data.history')]);
        for (final fixture in _fixtures) {
          final plugin = manager.plugins.singleWhere(
            (installed) => installed.manifest.id == fixture.id,
          );
          expect(plugin.enabled, fixture.enabled, reason: fixture.id);
          expect(
            plugin.runtime,
            fixture.enabled ? isNotNull : isNull,
            reason: fixture.id,
          );
          expect(plugin.error, isNull, reason: fixture.id);
        }
      },
    );
  }
}
