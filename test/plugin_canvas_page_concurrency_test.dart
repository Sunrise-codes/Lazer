import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/ui/plugin_canvas_page.dart';

void main() {
  test(
    'WASM calls are serial, recover after failure, and close promptly',
    () async {
      final queue = PluginCanvasWasmCallQueue();
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      final order = <String>[];
      var active = 0;
      var maximumActive = 0;

      Future<int> call(String name, int value, {Future<void>? waitFor}) async {
        active++;
        maximumActive = active > maximumActive ? active : maximumActive;
        order.add('$name:start');
        if (!firstStarted.isCompleted) firstStarted.complete();
        if (waitFor != null) await waitFor;
        order.add('$name:end');
        active--;
        return value;
      }

      final first = queue.run(
        () => call('first', 1, waitFor: releaseFirst.future),
      );
      final second = queue.run(() => call('second', 2));
      await firstStarted.future;
      await Future<void>.delayed(Duration.zero);

      expect(order, ['first:start']);
      expect(maximumActive, 1);

      releaseFirst.complete();
      expect(await first, 1);
      expect(await second, 2);
      expect(order, ['first:start', 'first:end', 'second:start', 'second:end']);

      await expectLater(
        queue.run<int>(() => Future<int>.error(StateError('failed'))),
        throwsStateError,
      );
      expect(await queue.run(() async => 3), 3);

      final blocked = Completer<void>();
      final blockedCall = queue.run(() => blocked.future);
      final blockedStarted = Completer<void>();
      final nextCall = queue.run(() async {
        blockedStarted.complete();
        return 4;
      });
      queue.close();

      await expectLater(blockedCall, throwsStateError);
      await expectLater(nextCall, throwsStateError);
      expect(blockedStarted.isCompleted, isFalse);
      await expectLater(queue.run(() async => 5), throwsStateError);

      blocked.complete();
      await Future<void>.delayed(Duration.zero);
      expect(order, ['first:start', 'first:end', 'second:start', 'second:end']);
    },
  );

  test('track change cancels slow lyric and audio waits immediately', () async {
    final epoch = PluginCanvasEventEpoch();
    final lyrics = Completer<void>();
    final lateError = Completer<void>();
    final firstEpoch = epoch.value;
    final lyricWait = epoch.wait(firstEpoch, lyrics.future);

    Future<void> sampleAudio() async {
      for (var i = 0; i < 500; i++) {
        await epoch.wait(
          firstEpoch,
          Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
    }

    final audioWait = sampleAudio();
    await Future<void>.delayed(Duration.zero);

    epoch.invalidate();

    await expectLater(lyricWait, throwsA(isA<PluginCanvasEventCancelled>()));
    await expectLater(audioWait, throwsA(isA<PluginCanvasEventCancelled>()));
    expect(epoch.isCurrent(firstEpoch), isFalse);

    final nextEpoch = epoch.value;
    final next = epoch.wait(nextEpoch, Future<int>.value(7));
    expect(await next, 7);

    final slow = epoch.wait(epoch.value, lateError.future);
    epoch.close();
    await expectLater(slow, throwsA(isA<PluginCanvasEventCancelled>()));

    lateError.completeError(StateError('late failure'));
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'actions are appended without overwriting and clear on invalidation',
    () {
      final actions = PluginCanvasActionQueue()
        ..add('first')
        ..add('second')
        ..add('third');

      expect(actions.length, 3);
      expect(actions.take(), 'first');
      expect(actions.take(), 'second');

      actions.clear();
      expect(actions.take(), isNull);
    },
  );
}
