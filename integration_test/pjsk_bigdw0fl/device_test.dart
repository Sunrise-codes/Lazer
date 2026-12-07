import 'dart:async';
import 'package:lazer_nextgen/ui/plugin_canvas_page.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lazer_nextgen/widgets/window_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_package.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_worker.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_scene.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_artwork.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_pixels.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_sprites.dart';
import 'package:lazer_nextgen/ui/plugin_settings.dart';
import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/lyrics/lyric_document.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Playback extends AppState {
  _Playback(PluginManager manager, this.cover) : super(pluginManager: manager) {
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
  final String cover;
  @override
  Track get current => Track(
    id: 'rhythm-integration',
    title: 'Prism',
    artist: 'Stage test',
    album: '',
    duration: const Duration(seconds: 4),
    coverSeed: 1,
    coverUrl: cover,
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

Future<void> _waitFor(WidgetTester tester, Finder target, {
  Duration timeout = const Duration(seconds: 16),
}) async {
  final timer = Stopwatch()..start();
  var pumps = 0;
  final dynamic state = timeout.inSeconds < 20 ? null : tester.state(find.byType(PluginCanvasPage));
  final watch = timeout.inSeconds < 20 ? null : Timer.periodic(const Duration(seconds: 2), (_) {

    debugPrint('drive time=${timer.elapsed} pumps=$pumps busy=${state.busy} clock=${state.clock.elapsed} active=${state.ticker.isActive} scheduled=${tester.binding.hasScheduledFrame} muted=${state.ticker.muted} reply=${state.worker.reply?.isCompleted} changed=${identityHashCode(state.view)} layers=${state.view["layers"]?.length} heading=${state.view["heading"]} scale=${state.canvasRasterScale} rss=${ProcessInfo.currentRss}');
  });
  try {
    while (target.evaluate().isEmpty && timer.elapsed < timeout) {
      pumps++;
      await tester.pump(const Duration(milliseconds: 60));
    }
  } finally {
    watch?.cancel();
  }
  final scenes = tester.widgetList<PluginCanvasScene>(find.byType(PluginCanvasScene));
  expect(target, findsOneWidget, reason: [
    ...tester.widgetList<Text>(find.byType(Text)).map((w) => w.data),
    for (final scene in scenes)
      scene.layers.whereType<List>().map((l) => l[0] == 'sprites' ? l[1] : l[0]).toSet().join(', '),
  ].join(' | '));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const path = String.fromEnvironment('RHYTHM_PLUGIN_ZIP');
  const asset = String.fromEnvironment('RHYTHM_PLUGIN_ASSET');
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
      SharedPreferences.setMockInitialValues({});
      final bytes = asset.isEmpty
          ? await File(path).readAsBytes()
          : Uint8List.sublistView(await rootBundle.load(asset));
      final package = decodePluginPackage(bytes);
      String family(String alias) {
        final asset = package.files[package.manifest.fonts[alias]]!;
        return 'LazerPlugin_${package.manifest.id}_${sha256.convert(asset)}';
      }

      void expectFont(String text, String alias, FontWeight weight) {
        final style = tester.widget<Text>(find.text(text)).style!;
        expect(style.fontFamily, family(alias), reason: text);
        expect(style.fontFamilyFallback, [family('noto-sc')], reason: text);
        expect(style.fontWeight, weight, reason: text);
      }

      final plugin = await manager.importZip(bytes);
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
      const coverAsset = String.fromEnvironment('RHYTHM_COVER_ASSET');
      final cover = coverAsset.isEmpty
          ? File(const String.fromEnvironment('RHYTHM_COVER'))
          : await File('${temp.path}/wide.png').writeAsBytes(
              Uint8List.sublistView(await rootBundle.load(coverAsset)));
      final state = playback = _Playback(manager, cover.uri.toString());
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
      expect(find.text('亮度 · 100%'), findsOneWidget);
      expectFont('Autoplay', 'rodin-db', FontWeight.w600);
      expectFont('Prism', 'rodin-eb', FontWeight.w800);
      await _waitFor(tester, find.descendant(of: find.byType(PluginMappedArtwork),
          matching: find.byKey(const ValueKey(true))));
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
      await _waitFor(
        tester,
        find.byWidgetPredicate((w) {
          if (w is! PluginCanvasScene) return false;
          final batches = w.layers.whereType<List>().where(
            (l) => l.first == 'sprites',
          );
          return ['particles', 'hud0', 'hud1'].every(
            (id) =>
                w.textures.containsKey(id) &&
                batches.any((l) => l[1] == id && (l[3] as List).isNotEmpty),
          );
        }),
        // A cold desktop WebView and native shader compiler can take longer
        // than the nine-second opening on the test machine.
        timeout: const Duration(seconds: 90),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is PluginSampledLayers && w.painters.whereType<PluginSpritePainter>().isNotEmpty,
        ),
        findsWidgets,
      );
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
      expectFont('继续', 'rodin-db', FontWeight.w600);
      await tester.tap(find.text('继续'));
      state.releaseFrame();
      await _waitFor(tester, find.text('ALL PERFECT'));
      expectFont('ALL PERFECT', 'rodin-eb', FontWeight.w800);
      expect(find.text('1105000'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('lua-plugin-page-lazer.pjsk-rhythm-stage')),
      );
      await _waitFor(tester, find.textContaining('逐字歌词   ·   14 个音符'));
      inline.value = true;
      final capsuleExit = find.text('退出').hitTestable();
      await _waitFor(tester, capsuleExit);
      expect(find.byType(CloseButton), findsNothing);
      expect(chrome.actionsExpanded, isTrue);
      inline.value = false;
      await _waitFor(tester, find.byType(CloseButton));
      expect(find.text('退出'), findsNothing);
      inline.value = true;
      await _waitFor(tester, capsuleExit);
      await tester.tap(capsuleExit);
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
  }, skip: path.isEmpty && asset.isEmpty);
}
