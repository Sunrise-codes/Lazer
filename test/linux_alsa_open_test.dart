import 'dart:ffi';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/audio/audio_engine.dart';
import 'package:lazer_nextgen/audio/native/audio_stream_cache.dart';
import 'package:lazer_nextgen/audio/native/lazer_audio_abi.dart';
import 'package:lazer_nextgen/audio/native/lazer_audio_engine.dart';
import 'package:lazer_nextgen/audio/native/lazer_audio_library.dart';
import 'package:lazer_nextgen/audio/native/lazer_audio_worker.dart';

class _Api extends Fake implements LazerAudioApi {
  @override
  String Function(Pointer<Void>) get lastError =>
      (_) => 'ALSA default busy';

  @override
  int Function(Pointer<Void>, Pointer<Int32>, Pointer<Uint8>, int)?
  get readLog => null;
}

class _Bridge extends Fake implements LazerAudioBridgeApi {}

class _Worker extends Fake implements LazerAudioWorker {
  int attempts = 0;
  int result = lazerAudioErrorDevice;

  @override
  Future<Object?> call(int op, List<Object?> params) async {
    if (op == LazerWorkerOp.openFile) {
      attempts++;
      return result;
    }
    return lazerAudioOk;
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Worker worker;
  late NativeAudioEngine engine;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    worker = _Worker();
    engine = NativeAudioEngine.forTesting(
      api: _Api(),
      bridge: _Bridge(),
      worker: worker,
      cache: AudioStreamCache(() async => throw StateError('unexpected cache')),
    );
    engine.deferDeviceSettings(
      const LazerDeviceSettings(
        dsdOutputMode: lazerAudioDsdOutputRequireNative,
        dsdFallbackChain: [
          lazerAudioDsdOutputRequireNative,
          lazerAudioDsdOutputRequireDoP,
          lazerAudioDsdOutputConvertToPcm,
        ],
      ),
    );
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    engine.dispose();
    await engine.shutdownSettled;
  });

  test('ALSA device errors bypass DSD retries and source recovery', () async {
    await expectLater(
      engine.setQueue(['track.mp3']),
      throwsA(
        isA<AudioOutputRefused>().having(
          (error) => error.kind,
          'kind',
          AudioFailureKind.device,
        ),
      ),
    );
    expect(worker.attempts, 1);
  });

  test('a refused DSD format can still try the next transport', () async {
    worker.result = lazerAudioErrorUnsupported;
    await expectLater(engine.setUrl('track.dsf'), throwsStateError);
    expect(worker.attempts, 3);
  });

  test('other platforms keep their device retry policy', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await expectLater(engine.setUrl('track.dsf'), throwsStateError);
    expect(worker.attempts, 3);
  });
}
