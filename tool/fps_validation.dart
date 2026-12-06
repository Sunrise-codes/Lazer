// Run on the local Windows GPU:
// flutter run --profile -d windows -t tool/fps_validation.dart
// Results: build/benchmarks/fps-validation.json
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:window_manager/window_manager.dart';

import 'package:lazer_nextgen/diagnostics/frame_stats.dart';
import 'package:lazer_nextgen/ui/background.dart';

const double _acceptanceFps = 100;
const List<double> _requestedRates = <double>[100, 500];

Future<List<FrameTiming>> _capture(
  ValueNotifier<double> requestedRate,
  double rate,
  int sampleSeconds,
) async {
  requestedRate.value = rate;
  await SchedulerBinding.instance.endOfFrame;
  await Future<void>.delayed(const Duration(seconds: 2));

  final frames = <FrameTiming>[];
  void onTimings(List<FrameTiming> batch) => frames.addAll(batch);
  SchedulerBinding.instance.addTimingsCallback(onTimings);
  await Future<void>.delayed(Duration(seconds: sampleSeconds));
  SchedulerBinding.instance.removeTimingsCallback(onTimings);
  return frames;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.setSize(const Size(1280, 800));

  final requestedRate = ValueNotifier<double>(_requestedRates.first);
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      showSemanticsDebugger: false,
      home: Scaffold(
        body: SizedBox.expand(
          child: ValueListenableBuilder<double>(
            valueListenable: requestedRate,
            builder: (context, rate, _) => AlbumFlowBackground(
              colors: const [
                Color(0xffd49b79),
                Color(0xff355c91),
                Color(0xff7866a8),
                Color(0xffd7a96b),
                Color(0xff365b5b),
              ],
              quality: .8,
              frameRate: rate,
            ),
          ),
        ),
      ),
    ),
  );

  final sampleSeconds =
      int.tryParse(Platform.environment['FPS_VALIDATION_SECONDS'] ?? '') ??
      const int.fromEnvironment('FPS_VALIDATION_SECONDS', defaultValue: 6);
  final refreshRate = WidgetsBinding
      .instance
      .platformDispatcher
      .views
      .first
      .display
      .refreshRate;
  final samples = <Map<String, Object>>[];

  for (final rate in _requestedRates) {
    final frames = await _capture(requestedRate, rate, sampleSeconds);
    final summary = summarizeFrameTimings(frames);
    samples.add({
      'requested_fps': rate,
      'vsync_bound_fps': rate < refreshRate ? rate : refreshRate,
      'frames': summary.frameCount,
      'average_fps': summary.averageFps,
      'frame_interval_p50_ms': summary.intervalP50Ms,
      'frame_interval_p95_ms': summary.intervalP95Ms,
      'one_percent_low_fps': summary.onePercentLowFps,
      'accepted_100fps':
          rate == _acceptanceFps && summary.onePercentLowFps >= _acceptanceFps,
    });
  }

  final output = <String, Object>{
    'display_refresh_hz': refreshRate,
    'acceptance_fps': _acceptanceFps,
    'samples': samples,
  };
  final encoded = jsonEncode(output);
  final outputPath =
      Platform.environment['PROFILE_OUTPUT'] ??
      const String.fromEnvironment(
        'PROFILE_OUTPUT',
        defaultValue: 'build/benchmarks/fps-validation.json',
      );
  final outputFile = File(outputPath);
  await outputFile.parent.create(recursive: true);
  await outputFile.writeAsString(encoded);
  debugPrint('FPS_VALIDATION $encoded');

  requestedRate.dispose();
  runApp(const SizedBox.shrink());
  await Future<void>.delayed(const Duration(milliseconds: 100));
  final accepted = samples.first['accepted_100fps'] == true;
  exit(accepted ? 0 : 1);
}
