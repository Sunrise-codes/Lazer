import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:lazer_nextgen/widgets/window_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_worker.dart';
import 'package:lazer_nextgen/ui/plugin_settings.dart';
import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/lyrics/lyric_document.dart';

class _Playback extends AppState {
  _Playback(PluginManager manager) : super(pluginManager: manager) {
    lyrics = [
      const LyricLine(
        Duration.zero,
        'You 我',
        words: [
          LyricWord(
            Duration(milliseconds: 100),
            Duration(milliseconds: 160),
            'You',
          ),
          LyricWord(
            Duration(milliseconds: 400),
            Duration(milliseconds: 100),
            '我',
          ),
        ],
      ),
      for (int i = 0; i < 12; i++)
        LyricLine(
          Duration(milliseconds: 610 + i * 140),
          '星',
          words: [
            LyricWord(
              Duration(milliseconds: 610 + i * 140),
              Duration(milliseconds: i == 5 ? 400 : 90),
              '星',
            ),
          ],
        ),
    ];
  }
  Duration? pinned = const Duration(milliseconds: 806);
  Duration offset = Duration.zero;
  void releaseFrame() {
    offset = pinned!;
    pinned = null;
    clock.reset();
  }

  final clock = Stopwatch();
  @override
  Track get current => const Track(
    id: 'rhythm-integration',
    title: 'Prism',
    artist: 'Stage test',
    album: '',
    duration: Duration(seconds: 4),
    coverSeed: 1,
  );
  @override
  Future<void> ensureCurrentLyrics({bool force = false}) async {}
  @override
  Duration get precisePosition => pinned ?? (offset + clock.elapsed);
  @override
  bool get playing => clock.isRunning;
  @override
  void play() => clock.start();
  @override
  void pause() => clock.stop();
  @override
  Future<void> seekTo(Duration t) async {
    clock.reset();
  }
}

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  final timer = Stopwatch()..start();
  while (target.evaluate().isEmpty && timer.elapsed.inSeconds < 16) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  expect(
    target,
    findsOneWidget,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data)
        .join(' | '),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const path = String.fromEnvironment('RHYTHM_PLUGIN_ZIP');
  testWidgets('installed rhythm stage runs in the device WebView worker', (
    tester,
  ) async {
    final temp = await Directory.systemTemp.createTemp('lazer-stage-test-');
    final manager = PluginManager(
      rootDirectory: Directory('${temp.path}/plugins'),
    );
    PluginCanvasWorker? worker;
    _Playback? playback;
    final inline = ValueNotifier(false);
    final chrome = WindowChromeController(vsync: tester);
    try {
      final plugin = await manager.importZip(await File(path).readAsBytes());
      expect(plugin.error, isNull);
      expect(manager.pluginPages.single.id, 'rhythm-stage');
      final engine = worker = PluginCanvasWorker(manager, plugin);
      await tester.pumpWidget(
        MaterialApp(
          showSemanticsDebugger: false,
          home: Scaffold(body: engine.view),
        ),
      );
      await tester.pump();
      final scene =
          await engine.invoke('stage_open', {'duration': 200000}) as Map;
      expect(scene['scenery'], isNotEmpty);
      await engine.invoke('stage_words', {
        'lines': [
          {
            'text': 'You',
            'words': [
              [100, 40, 'Y'],
              [140, 40, 'o'],
              [180, 40, 'u'],
            ],
          },
        ],
      });
      expect((await engine.invoke('stage_generate', {}) as Map)['count'], 1);
      await engine.invoke('stage_open', {'duration': 200000});
      final beat = await engine.invoke('stage_generate', {
        'samples': [
          for (int i = 0; i < 400; i++) [i * 20, i % 25 == 7 ? 0.7 : 0.01],
        ],
      }) as Map;
      expect(beat['source'], contains('120 BPM'));
      final chart = List.generate(
        96,
        (i) => '#${i.toString().padLeft(3, '0')}12:12121212',
      ).join('\n');
      final imported = await engine.invoke('stage_import_part', {
        'text': chart,
        'first': true,
        'last': true,
      }) as Map;
      expect(imported['count'], 384);
      await engine.invoke('stage_start', {'auto': true});
      final frame = await engine.invoke('stage_frame', {
        'ms': 800,
        'playing': true,
      }) as Map;
      expect(frame['shapes'], isNotEmpty);
      expect(frame['combo'], 2);
      await tester.pumpWidget(const SizedBox.shrink());
      engine.close();
      final state = playback = _Playback(manager);
      await tester.pumpWidget(
        MaterialApp(
          showSemanticsDebugger: false,
          builder: (_, child) => ValueListenableBuilder<bool>(
            valueListenable: inline,
            builder: (_, active, _) => WindowChromeScope(
              controller: chrome,
              inline: active,
              reveal: active ? const AlwaysStoppedAnimation(0) : null,
              child: child!,
            ),
          ),
          home: Scaffold(
            body: ListView(
              children: [
                NowPlayingPluginButton(state: state),
                LuaPluginSettingsSection(state: state),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('折光谱场'));
      await _waitFor(tester, find.textContaining('逐字歌词   ·   14 个音符'));
      if (Platform.isAndroid || Platform.isIOS) {
        final canvas = tester.getSize(
          find.byKey(const ValueKey('plugin-canvas')),
        );
        expect(canvas.width, greaterThan(canvas.height));
      }
      await tester.tap(find.text('Autoplay'));
      await _waitFor(tester, find.text('从头自动演出'));
      await tester.ensureVisible(find.text('从头自动演出'));
      await tester.tap(find.text('从头自动演出'));
      await _waitFor(tester, find.text('PERFECT'));
      const previewPath = String.fromEnvironment('RHYTHM_PREVIEW');
      if (previewPath.isNotEmpty) {
        await tester.pump(const Duration(milliseconds: 150));
        final stage = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('plugin-scene-boundary')),
        );
        final screenshot = await stage.toImage(pixelRatio: 1.28);
        final png = await screenshot.toByteData(format: ui.ImageByteFormat.png);
        await File(previewPath).writeAsBytes(png!.buffer.asUint8List());
        screenshot.dispose();
      }
      await tester.tap(find.byTooltip('暂停'));
      await _waitFor(tester, find.text('继续'));
      await tester.tap(find.text('继续'));
      state.releaseFrame();
      await _waitFor(tester, find.text('ALL PERFECT'));
      expect(find.textContaining('1000000'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('lua-plugin-page-lazer.pjsk-rhythm-stage')),
      );
      await _waitFor(tester, find.textContaining('逐字歌词   ·   14 个音符'));
      inline.value = true;
      await _waitFor(tester, find.text('退出'));
      expect(find.byType(CloseButton), findsNothing);
      await tester.pump(const Duration(milliseconds: 450));
      expect(chrome.actionsExpanded, isTrue);
      inline.value = false;
      await _waitFor(tester, find.byType(CloseButton));
      expect(find.text('退出'), findsNothing);
      inline.value = true;
      await _waitFor(tester, find.text('退出'));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.tap(find.text('退出'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('折光谱场'), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-canvas')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      chrome.dispose();
      inline.dispose();
      worker?.close();
      if (playback == null) {
        manager.dispose();
      } else {
        playback.dispose();
      }
      await manager.shutdownSettled;
      await temp.delete(recursive: true);
    }
  }, skip: path.isEmpty);
}
