import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/navigation/plugin_page_routes.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_page_navigation.dart';
import 'package:lazer_nextgen/plugins/wasm_plugin_runtime.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_page.dart';
import 'package:lazer_nextgen/ui/plugin_settings.dart';
import 'package:lazer_nextgen/widgets/settings_detail.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The bundled WebView exposes its test override through this library.
// ignore: implementation_imports
import 'package:webview_core/src/platform_bridge.dart';
import 'package:webview_core/webview_core.dart';

import 'support/wasm_module.dart';
import 'support/wasm_browser_base_stub.dart'
    if (dart.library.js_interop) 'support/wasm_browser_base.dart';

const _workerBase = String.fromEnvironment('LAZER_WASM_TEST_BASE');

class _WebViewBridge extends Fake implements WebViewPlatformBridge {
  final controllers = <int, WebViewPlatformCallbacks>{};
  final disposed = <int>[];
  final reloads = <int>[];
  late WebViewCreationParams params;

  @override
  void registerController(
    int controllerId,
    WebViewPlatformCallbacks callbacks,
  ) {
    controllers[controllerId] = callbacks;
  }

  @override
  void unregisterController(int controllerId) =>
      controllers.remove(controllerId);

  @override
  Widget buildView({
    required BuildContext context,
    required WebViewCreationParams params,
    Key? key,
  }) {
    this.params = params;
    controllers[params.controllerId]!.handleViewCreated(params.controllerId);
    return SizedBox.shrink(key: key);
  }

  @override
  Future<void> reload(int controllerId) async => reloads.add(controllerId);

  @override
  Future<void> dispose(int controllerId) async => disposed.add(controllerId);
}

Uint8List _package(String id, {bool wasm = false}) {
  final manifest = {
    'id': id,
    'name': id,
    'version': '1.0.0',
    'apiVersion': 1,
    'type': 'other',
    'permissions': {
      'navigation': true,
      if (id == 'test.webview')
        'network': ['music.example.com', 'cdn.example.com'],
    },
    if (wasm) ...{
      'runtime': 'wasm',
      'capabilities': ['page_canvas_v1'],
    },
  };
  final files = {
    'manifest.json': utf8.encode(jsonEncode(manifest)),
    if (wasm) ...{
      'main.wasm': wasmModule(
        hostCall: (operation: 'page_push', args: {'id': 'canvas'}),
      ),
      'view.wasm': wasmModule(
        output: utf8.encode('{"request":{"op":"page_pop"}}'),
      ),
    } else
      'main.lua': utf8.encode('''
local last
host.add_page({id="index", title="Index", fullPage=true, nowPlaying=true, elements={
  {type="button", id="next", title="Open details"}
}})
return {call=function(op, args)
  if op == "describe" then return {providers={}, pages={
    {id="detail", title="Detail", elements={
      {type="text", text="$id detail"},
      {type="button", id="back", title="Close detail"}
    }},
    {id="settings", title="Settings", elements={{type="text", text="$id settings"}}},
    {id="$id", title="Exclusive", elements={}}
  }} end
  if op == "page_event" then
    last = args.page .. "/" .. args.id
    if args.id == "next" then return host.pages.page_push("detail") end
    if args.id == "back" then return host.pages.page_pop() end
  end
  if op == "last_event" then return last end
  if op == "open" then return host.pages.page_push(args.id) end
  if op == "close" then return host.pages.page_pop() end
  if op == "webview" then return host.webview_open(args) end
end}
'''),
  };
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  Directory? directory;
  late PluginManager manager;
  late AppState state;
  late PluginPageRoutes routes;
  late GlobalKey<NavigatorState> navigator;
  PluginPageAddress? visibleRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    if (!kIsWeb) {
      directory = await Directory.systemTemp.createTemp('lazer-page-routes-');
    }
    manager = PluginManager(
      rootDirectory: directory == null
          ? null
          : Directory('${directory!.path}/plugins'),
    );
    state = AppState(pluginManager: manager);
    visibleRoot = null;
    routes = PluginPageRoutes(
      state,
      showingWelcomeAtRoot: () => false,
      pluginPageAtRoot: () => visibleRoot,
    );
    manager.pageNavigation = routes;
    navigator = GlobalKey<NavigatorState>();
  });
  tearDown(() async {
    state.dispose();
    await manager.shutdownSettled;
    await directory?.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    PluginPageAddress? home,
    Widget? hub,
  }) async {
    visibleRoot = home;
    await tester.pumpWidget(
      MaterialApp(
        showSemanticsDebugger: false,
        navigatorKey: navigator,
        navigatorObservers: [routes],
        theme: buildAppleTheme(),
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/'),
          builder: (_) => home == null
              ? hub ?? const Scaffold(body: Text('Player'))
              : LuaPluginPageView(
                  state: state,
                  pluginId: home.pluginId,
                  pageId: home.pageId,
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<InstalledPlugin> install(
    WidgetTester tester,
    String id, {
    bool wasm = false,
  }) async {
    final plugin = (await tester.runAsync(
      () => manager.importZip(_package(id, wasm: wasm)),
    ))!;
    expect(plugin.error, isNull);
    return plugin;
  }

  testWidgets(
    'Lua form buttons, system back and desktop keys return to the same root',
    (tester) async {
      final plugin = await install(tester, 'test.forms');
      final runtime = plugin.runtime!;
      const home = PluginPageAddress('test.forms', 'index');
      await mount(tester, home: home);
      expect(
        await tester.runAsync(() => runtime.invoke('open', {'id': 'index'})),
        true,
      );
      expect(await tester.runAsync(() => runtime.invoke('close')), false);
      expect(navigator.currentState!.canPop(), false);

      Future<void> tap(String label, String event) async {
        await tester.runAsync(() async {
          await tester.tap(find.text(label));
          expect(await runtime.invoke('last_event'), event);
        });
        await tester.pumpAndSettle();
      }

      final root = tester.element(find.byType(LuaPluginPageView));
      await tap('Open details', 'index/next');
      expect(find.text('test.forms detail'), findsOneWidget);
      final detail = ModalRoute.of(
        tester.element(find.byType(LuaPluginPageView)),
      )!;
      expect(detail.settings.name, '/plugins/test.forms/pages/detail');
      expect(
        await tester.runAsync(() => runtime.invoke('open', {'id': 'detail'})),
        true,
      );
      await tap('Close detail', 'detail/back');
      expect(tester.element(find.byType(LuaPluginPageView)), same(root));

      await tap('Open details', 'index/next');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(LuaPluginPageView)), same(root));
      if (Theme.of(root).platform == TargetPlatform.windows) {
        await tap('Open details', 'index/next');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.element(find.byType(LuaPluginPageView)), same(root));
      }
      expect(navigator.currentState!.canPop(), false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'settings and now-playing enter the same full page and allow the owner to pop',
    (tester) async {
      final plugin = await install(tester, 'test.manual');
      await mount(
        tester,
        hub: SettingsDetailHost(
          compact: false,
          child: Scaffold(
            body: ListView(
              children: [
                NowPlayingPluginButton(state: state),
                LuaPluginSettingsSection(state: state),
              ],
            ),
          ),
        ),
      );
      for (final entry in [
        find.byKey(const ValueKey('lua-plugin-page-test.manual-index')),
        find.byTooltip('Index'),
      ]) {
        await tester.tap(entry);
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(LuaPluginPageView));
        expect(SettingsDetailHost.isEmbedded(context), false);
        const address = PluginPageAddress('test.manual', 'index');
        final route = ModalRoute.of(context)!;
        expect(route.settings.arguments, address);
        expect(route.settings.name, address.routeName);
        expect(
          await tester.runAsync(
            () => plugin.runtime!.invoke('open', {'id': 'index'}),
          ),
          true,
        );
        expect(
          await tester.runAsync(() => plugin.runtime!.invoke('close')),
          true,
        );
        await tester.pumpAndSettle();
        expect(navigator.currentState!.canPop(), false);
        expect(entry, findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'same local IDs, public routes, dialogs and uninstall preserve ownership',
    (tester) async {
      final first = await install(tester, 'test.first');
      final second = await install(tester, 'test.second');
      await mount(tester);
      Future<Object?> open(InstalledPlugin plugin, String id) =>
          tester.runAsync<Object?>(
            () => plugin.runtime!.invoke('open', {
              'id': id,
              'pluginId': first.manifest.id,
            }),
          );
      Future<Object?> close(InstalledPlugin plugin) =>
          tester.runAsync<Object?>(() => plugin.runtime!.invoke('close'));

      expect(await open(first, 'self:settings'), true);
      await tester.pumpAndSettle();
      expect(find.text('test.first settings'), findsOneWidget);
      expect(await open(first, 'settings'), true);
      expect(await close(first), true);
      expect(await open(first, 'detail'), true);
      await tester.pumpAndSettle();
      expect(find.text('test.first detail'), findsOneWidget);
      expect(await open(second, first.manifest.id), false);
      expect(await close(second), false);
      expect(await open(second, 'detail'), true);
      await tester.pumpAndSettle();
      expect(find.text('test.second detail'), findsOneWidget);
      expect(await close(first), false);
      final dialog = showDialog<void>(
        context: tester.element(find.text('test.second detail')),
        builder: (_) => const AlertDialog(title: Text('Modal')),
      );
      await tester.pumpAndSettle();
      expect(await close(second), false);
      expect(await open(first, 'index'), false);
      await tester.runAsync(() => manager.uninstall(first.manifest.id));
      await tester.pumpAndSettle();
      expect(find.text('Modal'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await dialog;
      expect(find.text('test.second detail'), findsOneWidget);
      expect(await close(second), true);
      await tester.pumpAndSettle();
      expect(find.text('Player'), findsOneWidget);
      expect(await open(second, 'index'), true);
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => manager.setEnabled(second.manifest.id, false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Player'), findsOneWidget);
      expect(
        routes.pushOwned(PluginPageAddress(second.manifest.id, 'index')),
        false,
      );
      expect(navigator.currentState!.canPop(), false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'WebView is isolated before navigation and closes on failure, pop or disable',
    (tester) async {
      final bridge = _WebViewBridge();
      WebViewPlatformBridge.debugOverrideInstance = bridge;
      addTearDown(() => WebViewPlatformBridge.debugOverrideInstance = null);
      final owner = await install(tester, 'test.webview');
      final other = await install(tester, 'test.other');
      await tester.runAsync(
        () => manager.setNetworkPermission(owner.manifest.id, true),
      );
      await mount(tester);
      const url = 'https://music.example.com/player?tab=1';
      const cookies = {'theme': 'dark'};
      Future<void> open() async {
        expect(
          await tester.runAsync(
            () => owner.runtime!.invoke('webview', {
              'url': url,
              'javaScript': false,
              'title': 'Library',
              if (!kIsWeb) ...{'cookies': cookies, 'userAgent': 'Player/2'},
            }),
          ),
          true,
        );
        await tester.pumpAndSettle();
        expect(find.text('Library'), findsOneWidget);
      }

      await open();
      final route = ModalRoute.of(tester.element(find.byType(WebViewWidget)))!;
      expect(route.settings.name, '/plugins/test.webview/webview');
      expect(route.settings.arguments, isNull);
      final params = bridge.params;
      expect(params.initialUrl, url);
      expect(params.javaScriptEnabled, false);
      expect(params.hasNavigationDecision, true);
      expect(params.channelNames, isEmpty);
      expect(params.userAgent, kIsWeb ? isNull : 'Player/2');
      expect(params.toMap()['isolatedCookies'], kIsWeb ? {} : cookies);
      expect(params.toMap()['cookieHost'], 'music.example.com');
      final id = params.controllerId;
      final callbacks = bridge.controllers[id]!;
      Future<bool> navigate(String url) async =>
          callbacks.handleNavigationRequest(
            id,
            NavigationRequest(url: url, isMainFrame: true),
          );
      expect(await navigate('https://music.example.com/next'), true);
      expect(await navigate('https://cdn.example.com/'), false);
      expect(await navigate('https://music.example.com:444/'), false);
      expect(await navigate('file:///local'), false);
      expect(
        await tester.runAsync(() => other.runtime!.invoke('close')),
        false,
      );
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect(bridge.reloads, [id]);
      callbacks.handleWebResourceError(
        id,
        const WebResourceError(
          errorCode: -1,
          description: 'subresource',
          isForMainFrame: false,
        ),
      );
      await tester.pump();
      expect(bridge.disposed, isEmpty);
      callbacks.handleWebResourceError(
        id,
        const WebResourceError(
          errorCode: -1,
          description: 'load',
          isForMainFrame: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(bridge.disposed, [id]);
      expect(bridge.controllers, isEmpty);
      await tester.tap(find.byType(TextButton));
      await tester.pumpAndSettle();
      final retry = bridge.params.controllerId;
      expect(retry, isNot(id));
      expect(bridge.params.isolatedCookies, params.isolatedCookies);
      expect(await tester.runAsync(() => owner.runtime!.invoke('close')), true);
      await tester.pumpAndSettle();
      expect(bridge.disposed, [id, retry]);

      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(bridge.controllers, isEmpty);
      await open();
      await tester.runAsync(
        () => manager.setNetworkPermission(owner.manifest.id, false),
      );
      await tester.pumpAndSettle();
      expect(bridge.controllers, isEmpty);
      expect(find.text('Player'), findsOneWidget);

      await tester.runAsync(
        () => manager.setNetworkPermission(owner.manifest.id, true),
      );
      await open();
      await tester.runAsync(() => manager.setEnabled(owner.manifest.id, false));
      await tester.pumpAndSettle();
      expect(find.text('Player'), findsOneWidget);
      expect(bridge.controllers, isEmpty);
      expect(bridge.disposed, hasLength(5));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'an installed Wasm guest pushes a canvas through lazer.host_call',
    (tester) async {
      if (kIsWeb) addTearDown(installWorkerBase(_workerBase));
      await mount(tester);
      final plugin = await install(tester, 'test.canvas', wasm: true);
      final wasm = plugin.runtime! as WasmPluginRuntime;
      final bridge = wasm.hostBridge!;
      final registered = await tester.runAsync(
        () => bridge.call(
          'add_page',
          utf8.encode(
            '{"id":"canvas","title":"Canvas","surface":"canvas","elements":[]}',
          ),
        ),
      );
      expect(jsonDecode(utf8.decode(registered!)), {'ok': true, 'value': true});
      expect(await tester.runAsync(() => wasm.invoke('open')), {
        'ok': true,
        'value': true,
      });
      await tester.pumpAndSettle();
      final canvas = find.byType(PluginCanvasPage);
      expect(tester.widget<PluginCanvasPage>(canvas).plugin, same(plugin));
      final route = ModalRoute.of(tester.element(canvas))! as PageRoute;
      expect(
        route.settings.arguments,
        const PluginPageAddress('test.canvas', 'canvas'),
      );
      expect(route.fullscreenDialog, true);
      if (kIsWeb) {
        final deadline = Stopwatch()..start();
        while (route.isActive &&
            deadline.elapsed < const Duration(seconds: 8)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(
          route.isActive,
          false,
          reason: 'view.wasm requested page_pop on open',
        );
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(find.text('Player'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    skip: kIsWeb && _workerBase.isEmpty,
  );
}
