@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_extensions.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/ui/plugin_page_body_view.dart';
import 'package:lazer_nextgen/ui/plugin_settings.dart';
import 'package:lazer_nextgen/widgets/apple_ui.dart';
import 'package:lazer_nextgen/widgets/settings_detail.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pluginId = 'test.native-page';
const _pageId = 'home';

LuaPluginPage _page(Map<String, Object?> spec) => LuaPluginPage.fromSpec(
  pluginId: _pluginId,
  pluginName: 'Native page',
  spec: {'id': _pageId, 'title': 'Home', ...spec},
);

class _Pages extends PluginManager {
  _Pages(LuaPluginPage page) : pluginPages = [page];

  @override
  final List<LuaPluginPage> pluginPages;
}

class _LiveManager extends PluginManager {
  _LiveManager({super.rootDirectory});

  Future<void>? lastEvent;

  @override
  Future<void> invokePluginPageEvent(
    String pluginId,
    String pageId,
    String elementId,
    Object? value,
  ) => lastEvent = super.invokePluginPageEvent(
    pluginId,
    pageId,
    elementId,
    value,
  );
}

Widget _view(AppState state) => MaterialApp(
  showSemanticsDebugger: false,
  theme: buildAppleTheme(),
  home: LuaPluginPageView(state: state, pluginId: _pluginId, pageId: _pageId),
);

Finder _node(bool Function(LuaPluginPageNode) matches) =>
    find.byWidgetPredicate(
      (widget) => widget is PluginPageBodyView && matches(widget.node),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('body references survive edits, renames and read-back', () {
    final pages = [
      _page({
        'fullPage': true,
        'elements': [
          {'id': 'first', 'type': 'text', 'text': 'First'},
          {'id': 'second', 'type': 'text', 'text': 'Second'},
        ],
        'body': {
          'type': 'row',
          'children': [
            {'ref': 'first', 'flex': 2},
            {
              'type': 'container',
              'child': {'ref': 'second'},
            },
            {'ref': 'first'},
          ],
        },
      }),
    ];
    Map edit(String operation, Map<String, Object?> fields) =>
        LuaPluginPageEditor.apply(
              pages: pages,
              pluginId: _pluginId,
              pluginName: 'Native page',
              spec: {'operation': operation, 'page': _pageId, ...fields},
            )
            as Map;

    final original = pages.single.body;
    edit('move_element', {'element': 'second', 'to': 1});
    expect(pages.single.body, same(original));
    edit('update_element', {
      'id': 'first',
      'newId': 'renamed',
      'text': 'Edited',
    });
    expect(pages.single.body!.toSpec()['children'], [
      {'ref': 'renamed', 'flex': 2},
      {
        'type': 'container',
        'child': {'ref': 'second'},
      },
      {'ref': 'renamed'},
    ]);
    edit('remove_element', {'id': 'second'});
    expect(pages.single.body!.toSpec()['children'], [
      {'ref': 'renamed', 'flex': 2},
      {'type': 'container'},
      {'ref': 'renamed'},
    ]);
    final live = edit('update', {
      'elements': [
        {'id': 'new', 'type': 'button', 'title': 'New'},
      ],
      'body': {'type': 'element', 'id': 'new'},
    });
    expect(live['body'], {'ref': 'new'});
    expect(_page(Map<String, Object?>.from(live)).toSpec(), live);
    expect(live['fullPage'], true);
    edit('set_elements', {'elements': <String, Object?>{}});
    expect(pages.single.body!.toSpec(), {'type': 'column', 'children': []});
    expect(edit('update', {'body': false}).containsKey('body'), isFalse);
  });

  test(
    'invalid edits leave the registered page intact at both tree limits',
    () {
      final page = _page({
        'elements': [
          {'id': 'label', 'type': 'text', 'text': 'Label'},
        ],
        'body': {'type': 'wrap', 'children': <String, Object?>{}},
      });
      final pages = [page];
      Map<String, Object?> nested(int depth) {
        var node = <String, Object?>{'ref': 'label'};
        for (var level = 1; level < depth; level++) {
          node = {'type': 'container', 'child': node};
        }
        return node;
      }

      expect(
        page.patch({'body': nested(LuaPluginPageNode.maxDepth)}).body,
        isNotNull,
      );
      final leaf = {'ref': 'label'};
      for (final body in [
        nested(LuaPluginPageNode.maxDepth + 1),
        {
          'type': 'row',
          'children': List.filled(LuaPluginPageNode.maxNodes, leaf),
        },
        {
          'type': 'column',
          'children': List.generate(
            16,
            (_) => {'type': 'row', 'children': List.filled(16, leaf)},
          ),
        },
        {'ref': 'absent'},
        {'type': 'container', 'height': double.infinity},
        {'type': 'wrap', 'children': 'label'},
        {'type': 'unknown'},
      ]) {
        expect(
          () => LuaPluginPageEditor.apply(
            pages: pages,
            pluginId: _pluginId,
            pluginName: 'Native page',
            spec: {
              'operation': 'update',
              'page': _pageId,
              'title': 'Invalid edit',
              'body': body,
            },
          ),
          throwsFormatException,
        );
        expect(pages.single, same(page));
      }
    },
  );

  testWidgets(
    'native containers, flex, stack and wrap lay out inside the viewport',
    (tester) async {
      tester.view.physicalSize = const Size(360, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final page = _page({
        'fullPage': true,
        'elements': [
          {'id': 'left', 'type': 'text', 'text': 'Left'},
          {'id': 'overlay', 'type': 'text', 'text': 'Overlay'},
        ],
        'body': {
          'type': 'container',
          'background': '#123456',
          'borderColor': '#ff8844',
          'borderWidth': 2,
          'radius': 12,
          'margin': {'horizontal': 4, 'top': 6},
          'padding': 8,
          'child': {
            'type': 'column',
            'crossAxis': 'stretch',
            'gap': 10,
            'children': [
              {
                'type': 'row',
                'flex': 1,
                'crossAxis': 'stretch',
                'gap': 12,
                'children': [
                  {
                    'type': 'container',
                    'flex': 1,
                    'alignment': 'bottomLeft',
                    'child': {'ref': 'left'},
                  },
                  {
                    'type': 'stack',
                    'flex': 2,
                    'alignment': 'bottomRight',
                    'children': [
                      {
                        'type': 'container',
                        'width': 100,
                        'height': 60,
                        'background': '#555555',
                      },
                      {'ref': 'overlay'},
                    ],
                  },
                ],
              },
              {
                'type': 'wrap',
                'gap': 8,
                'runGap': 6,
                'children': [
                  for (var index = 0; index < 3; index++)
                    {'type': 'container', 'width': 140, 'height': 48},
                ],
              },
            ],
          },
        },
      });
      expect(_page(page.toSpec()).toSpec(), page.toSpec());
      final state = AppState(pluginManager: _Pages(page));
      addTearDown(state.dispose);
      await tester.pumpWidget(_view(state));
      final frame = tester.widget<Container>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).color ==
                  const Color(0xff123456),
        ),
      );
      expect(frame.margin, const EdgeInsets.fromLTRB(4, 6, 4, 0));
      expect(frame.padding, const EdgeInsets.all(8));
      final decoration = frame.decoration! as BoxDecoration;
      expect(decoration.borderRadius, BorderRadius.circular(12));
      expect(
        decoration.border,
        Border.all(color: const Color(0xffff8844), width: 2),
      );

      final left = tester.getRect(
        _node((node) => node is LuaPluginPageBox && node.flex == 1),
      );
      final stack = tester.getRect(
        _node(
          (node) =>
              node is LuaPluginPageGroup &&
              node.kind == LuaPluginPageGroupType.stack,
        ),
      );
      expect(left.topLeft, const Offset(14, 16));
      expect(stack.width, closeTo(left.width * 2, .001));
      expect(stack.left - left.right, closeTo(12, .001));
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('left'))),
        offsetMoreOrLessEquals(left.bottomLeft),
      );
      expect(
        tester.getBottomRight(find.byKey(const ValueKey('overlay'))),
        offsetMoreOrLessEquals(stack.bottomRight),
      );
      final tiles = _node(
        (node) => node is LuaPluginPageBox && node.width == 140,
      );
      final first = tester.getRect(tiles.at(0));
      final second = tester.getRect(tiles.at(1));
      final third = tester.getRect(tiles.at(2));
      expect(first.top - left.bottom, closeTo(10, .001));
      expect(second.left - first.right, closeTo(8, .001));
      expect(third.top - first.bottom, closeTo(6, .001));
      expect(third.left, first.left);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a settings card sizes a natural label before its flexible control',
    (tester) async {
      final page = _page({
        'subtitle': 'Settings',
        'elements': [
          {'type': 'text', 'id': 'label', 'text': 'Left'},
          {'type': 'toggle', 'id': 'toggle', 'title': 'Toggle'},
        ],
        'body': {
          'type': 'column',
          'crossAxis': 'stretch',
          'children': [
            {
              'type': 'row',
              'flex': 1,
              'crossAxis': 'stretch',
              'gap': 8,
              'children': [
                {'ref': 'label'},
                {'ref': 'toggle', 'flex': 1},
              ],
            },
          ],
        },
      });
      final state = AppState(pluginManager: _Pages(page));
      addTearDown(state.dispose);
      await tester.pumpWidget(_view(state));
      expect(find.byType(AppleGroupedCard), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      final row = tester.getRect(
        _node(
          (node) =>
              node is LuaPluginPageGroup &&
              node.kind == LuaPluginPageGroupType.row,
        ),
      );
      final label = tester.getRect(find.byKey(const ValueKey('label')));
      final toggle = tester.getRect(find.byKey(const ValueKey('toggle')));
      expect(label.width, lessThan(row.width / 2));
      expect(toggle.left - label.right, closeTo(8, .001));
      expect(toggle.right, closeTo(row.right, .001));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a scrollable flex child keeps its footer fixed', (tester) async {
    final page = _page({
      'fullPage': true,
      'elements': [
        for (final id in ['repeat', 'last', 'footer'])
          {'id': id, 'type': 'text', 'text': id},
      ],
      'body': {
        'type': 'column',
        'children': [
          {
            'type': 'scroll',
            'flex': 1,
            'child': {
              'type': 'column',
              'crossAxis': 'stretch',
              'children': [
                for (var index = 0; index < 20; index++)
                  {'ref': 'repeat', 'flex': 1},
                {'ref': 'last'},
              ],
            },
          },
          {'ref': 'footer'},
        ],
      },
    });
    final state = AppState(pluginManager: _Pages(page));
    addTearDown(state.dispose);
    await tester.pumpWidget(_view(state));
    final footer = tester.getRect(find.text('footer'));
    expect(find.text('last').hitTestable(), findsNothing);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -950),
    );
    await tester.pumpAndSettle();
    expect(find.text('last').hitTestable(), findsOneWidget);
    expect(tester.getRect(find.text('footer')), footer);
    expect(tester.takeException(), isNull);
  });

  group('installed Lua page', () {
    late Directory temp;
    late _LiveManager manager;
    late AppState state;

    setUp(() async {
      final build = await Directory('build').create(recursive: true);
      temp = await build.createTemp('plugin-page-body-');
      final plugins = Directory('${temp.path}/plugins');
      final plugin = await Directory(
        '${plugins.path}/$_pluginId',
      ).create(recursive: true);
      await File('${plugin.path}/manifest.json').writeAsString(
        jsonEncode({
          'id': _pluginId,
          'name': 'Native page',
          'version': '1.0.0',
          'apiVersion': 1,
          'type': 'other',
        }),
      );
      await File('${plugin.path}/main.lua').writeAsString('''
        host.add_page({
          id="home", title="Home", subtitle="Original form", fullPage=true,
          elements={
            {id="status", type="text", text="Waiting"},
            {id="power", type="toggle", title="Power", value=false},
            {id="restore", type="button", title="Show form"},
            {type="text", text="Only in the form"}
          },
          body={type="row", gap=12, children={{ref="status", flex=1}, {ref="power", flex=2}}}
        })
        return {call=function(operation, args)
          if operation == "page_event" and args.page == "home" then
            if args.id == "power" and args.value then
              host.update_page_element({page=args.page, id="status", text="Power is on"})
              host.update_page({page=args.page, body={type="column", children={
                {ref="restore"}, {ref="status"}, {ref="power"}
              }}})
            elseif args.id == "restore" then
              host.update_page({page=args.page, fullPage=false, body=false})
            end
          end
          return {providers={}}
        end}
      ''');
      manager = _LiveManager(rootDirectory: plugins);
      state = AppState(pluginManager: manager);
      await manager.restore();
      expect(manager.plugins.single.error, isNull);
    });

    tearDown(() async {
      state.dispose();
      await manager.shutdownSettled;
      await temp.delete(recursive: true);
    });

    testWidgets(
      'control events replace the mounted tree and restore the legacy form',
      (tester) async {
        await tester.pumpWidget(_view(state));
        final originalView = tester.element(find.byType(LuaPluginPageView));
        expect(find.byType(SettingsDetailScaffold), findsNothing);
        expect(find.byType(AppleGroupedCard), findsNothing);
        expect(find.text('Original form'), findsNothing);
        expect(find.text('Only in the form'), findsNothing);
        final status = tester.getRect(find.byKey(const ValueKey('status')));
        final power = tester.getRect(find.byKey(const ValueKey('power')));
        expect(status.topLeft, Offset.zero);
        expect(power.left - status.right, 12);
        expect(power.width, closeTo(2 * status.width, .001));

        Future<void> tapControl(Finder control) async {
          await tester.runAsync(() async {
            manager.lastEvent = null;
            await tester.tap(control);
            expect(manager.lastEvent, isNotNull);
            await manager.lastEvent!;
          });
          await tester.pumpAndSettle();
        }

        await tapControl(find.byType(Switch));
        expect(
          tester.element(find.byType(LuaPluginPageView)),
          same(originalView),
        );
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        expect(find.text('Waiting'), findsNothing);
        expect(find.text('Power is on'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Power is on')).dy,
          greaterThan(tester.getBottomLeft(find.text('Show form')).dy),
        );
        await tapControl(find.text('Show form'));
        expect(
          tester.element(find.byType(LuaPluginPageView)),
          same(originalView),
        );
        expect(find.byType(SettingsDetailScaffold), findsOneWidget);
        expect(find.byType(AppleGroupedCard), findsOneWidget);
        expect(find.text('Original form'), findsOneWidget);
        expect(find.text('Only in the form'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Power is on')).dy,
          lessThan(tester.getTopLeft(find.text('Show form')).dy),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
