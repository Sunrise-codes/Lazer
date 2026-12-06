import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/state/playback_queue_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('background FPS clamps persisted and requested values to 500', () async {
    SharedPreferences.setMockInitialValues({
      'lazer_browse_background_fps': 1000.0,
      'lazer_player_background_fps': 501.0,
    });
    final state = AppState(
      queueStore: PlaybackQueueStore(
        read: () async => null,
        write: (_) async {},
      ),
      artworkSeedLoader: (_) async => null,
    );
    addTearDown(state.dispose);

    await state.bootstrap();
    expect(state.browseBackgroundFps, kBackgroundFpsMax);
    expect(state.playerBackgroundFps, kBackgroundFpsMax);

    await state.setBackgroundFps(1000);
    expect(state.browseBackgroundFps, kBackgroundFpsMax);
    await state.setBackgroundFps(kBackgroundFpsMax, player: true);
    expect(state.playerBackgroundFps, kBackgroundFpsMax);
  });
}
