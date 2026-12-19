import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lazer_nextgen/data/catalog.dart';
import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/tv/large_screen_pages.dart';
import 'package:lazer_nextgen/tv/large_screen_widgets.dart';
import 'package:lazer_nextgen/tv/tv_mode.dart';
import 'package:lazer_nextgen/ui/home_pages.dart';
import 'package:lazer_nextgen/ui/shell.dart';
import 'package:lazer_nextgen/widgets/track_batch_bar.dart';

import 'support/music_gateway.dart';

List<Track> _tracks(String collection) => List.generate(
  3,
  (index) => Track(
    id: '$collection-$index',
    title: '$collection song $index',
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    coverSeed: index,
  ),
);

const _playlist = Playlist(
  id: 'featured-playlist',
  name: 'Featured playlist',
  trackIds: [],
  coverSeed: 1,
);
final _dailyTracks = _tracks('Daily');
final _playlistTracks = _tracks('Playlist');

class _Catalog extends Catalog {
  _Catalog() : super(gateway: TestMusicGateway());

  final fm = Completer<List<Track>>();
  final heart = Completer<List<Track>>();

  @override
  Future<List<Track>> personalFmTracks() => fm.future;

  @override
  Future<List<Track>> heartModeTracks(
    Playlist liked, {
    int? seedSongId,
    String? seedTrackId,
    int count = 30,
  }) => heart.future;

  @override
  final HomeFeed home = HomeFeed(
    quick: [],
    daily: _dailyTracks,
    recommended: [_playlist],
    featuredTracks: [],
    playlists: [],
    albums: [],
  );

  @override
  Future<List<Track>> playlistTracks(String playlistId) async =>
      switch (playlistId) {
        dailyRecommendationsPlaylistId => _dailyTracks,
        'featured-playlist' => _playlistTracks,
        _ => devicePlaylists.tracksFor(playlistId),
      };
}

class _PlaybackState extends AppState {
  _PlaybackState() : super(catalog: _Catalog(), deviceIsTelevision: true);

  final played = <Track>[];
  List<Track>? requestedQueue;
  bool showStations = false;

  @override
  bool supportsMusic(MusicCapability capability) =>
      (showStations && capability == MusicCapability.radio) ||
      super.supportsMusic(capability);

  @override
  List<Track> get recentTracks => showStations ? _playlistTracks : const [];

  @override
  void playStationQueue(
    List<Track> tracks, {
    required Future<List<Track>> Function() loadMore,
  }) => playQueue(tracks);

  @override
  bool get signedIn => true;

  void refreshPage() => notifyListeners();

  @override
  void playQueue(List<Track> tracks, {int startIndex = 0}) {
    requestedQueue = tracks;
    played.add(tracks[startIndex]);
  }
}

Future<void> _downTo(WidgetTester tester, Finder target) async {
  final outline = find.descendant(
    of: target,
    matching: find.byType(TvFocusOutline),
  );
  for (var step = 0; step < 8 && outline.evaluate().isEmpty; step++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }
  expect(outline, findsOneWidget, reason: 'D-pad down must reach $target');
}

Finder _row(Track track) =>
    find.widgetWithText(LargeScreenTrackRow, track.title);

Future<void> _sendSelect(
  WidgetTester tester,
  ui.KeyEventType type,
  int timeMs,
) async {
  const physical = PhysicalKeyboardKey.select;
  const logical = LogicalKeyboardKey.select;
  tester.platformDispatcher.onKeyData!(
    ui.KeyData(
      type: type,
      timeStamp: Duration(milliseconds: timeMs),
      physical: physical.usbHidUsage,
      logical: logical.keyId,
      deviceType: ui.KeyEventDeviceType.directionalPad,
      character: null,
      synthesized: false,
    ),
  );
  final channel = SystemChannels.keyEvent;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMessage(
      KeyEventSimulator.getKeyData(
        logical,
        platform: 'android',
        physicalKey: physical,
        isDown: type != ui.KeyEventType.up,
      ),
    ),
    null,
  );
}

Future<_PlaybackState> _openTv(
  WidgetTester tester, {
  bool animations = false,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _PlaybackState();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      showSemanticsDebugger: false,
      theme: buildAppleTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: !animations,
          navigationMode: NavigationMode.directional,
        ),
        child: child!,
      ),
      home: TvScope(active: true, child: AppShell(state: state)),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<_PlaybackState> _openCollection(
  WidgetTester tester, {
  required bool daily,
}) async {
  final state = await _openTv(tester);
  final entry = daily
      ? find.byKey(const ValueKey('home-action:每日推荐'))
      : find.widgetWithText(LargeScreenFeatureCard, _playlist.name);
  await _downTo(tester, entry);
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await tester.pumpAndSettle();
  final page = tester.widget<LargeScreenCollectionPage>(
    find.byType(LargeScreenCollectionPage),
  );
  expect(
    page.playlist.id,
    daily ? dailyRecommendationsPlaylistId : _playlist.id,
  );
  return state;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('TV shortcuts stay reachable while the radio is loading', (
    tester,
  ) async {
    final state = await _openTv(tester, animations: true);
    state.showStations = true;
    state.collections = const UserCollections(liked: _playlist);
    state.refreshPage();
    await tester.pumpAndSettle();
    final catalog = state.catalog as _Catalog;
    Finder card(String name) => find.byKey(ValueKey('home-action:$name'));
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    expect(find.byType(FilledCoverCard), findsNWidgets(4));
    await _downTo(tester, card('每日推荐'));
    await press(LogicalKeyboardKey.arrowRight);
    await _downTo(tester, card('私人漫游'));
    final focus = FocusManager.instance.primaryFocus;
    await press(LogicalKeyboardKey.select);
    expect(FocusManager.instance.primaryFocus, same(focus));
    await press(LogicalKeyboardKey.arrowRight);
    await _downTo(tester, card('心动模式'));
    await press(LogicalKeyboardKey.gameButtonSelect);
    catalog.heart.complete(_dailyTracks);
    await tester.pumpAndSettle();
    expect(state.played, [_dailyTracks.first]);
    await press(LogicalKeyboardKey.arrowRight);
    await _downTo(tester, card('反复聆听'));
    await press(LogicalKeyboardKey.select);
    catalog.fm.complete(_playlistTracks);
    await tester.pumpAndSettle();
    expect(state.played, [_dailyTracks.first, _playlistTracks.first]);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.select);
    expect(find.byType(LargeScreenCollectionPage), findsOneWidget);
    await _downTo(tester, _row(_dailyTracks.first));
    await press(LogicalKeyboardKey.select);
    expect(state.played.last, _dailyTracks.first);
  });

  testWidgets('TV OK still plays once if the remote drops the key-up', (
    tester,
  ) async {
    final state = await _openCollection(tester, daily: true);
    await _downTo(tester, _row(_dailyTracks[1]));
    await _sendSelect(tester, ui.KeyEventType.down, 1000);
    await tester.pump(const Duration(seconds: 2));
    expect(state.played, [_dailyTracks[1]]);
    await _sendSelect(tester, ui.KeyEventType.up, 3100);
    await tester.pump();
    expect(state.played, [_dailyTracks[1]]);
    expect(find.byType(TrackBatchBar), findsNothing);

    await _downTo(tester, _row(_dailyTracks[2]));
    await tester.sendKeyEvent(
      LogicalKeyboardKey.gameButtonSelect,
      platform: 'android',
    );
    await tester.pump();
    expect(state.played, [_dailyTracks[1], _dailyTracks[2]]);
  });

  testWidgets('TV My playlists excludes recommendations and survives Back', (
    tester,
  ) async {
    final state = await _openTv(tester);
    await tester.tap(find.byKey(const ValueKey('large-screen-tab-library')));
    await tester.pumpAndSettle();
    expect(find.text(_playlist.name), findsOneWidget);

    await _downTo(tester, find.widgetWithText(LargeScreenTapTarget, '我的歌单'));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('还没有歌单。'), findsOneWidget);

    final mine = await state.createCrossPlatformPlaylist('Road trip');
    await tester.pumpAndSettle();
    expect(find.text('1 个歌单'), findsOneWidget);
    expect(find.text(mine.name), findsOneWidget);
    expect(find.text(_playlist.name), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final page = tester.widget<LargeScreenCollectionPage>(
      find.byType(LargeScreenCollectionPage),
    );
    expect(page.playlist.id, mine.id);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(LargeScreenSectionHeader, '我的歌单'),
      findsOneWidget,
    );
    expect(find.text(mine.name), findsOneWidget);
    expect(find.text(_playlist.name), findsNothing);

    state.collections = const UserCollections(subscribed: [_playlist]);
    state.refreshPage();
    await tester.pumpAndSettle();
    expect(find.text('2 个歌单'), findsOneWidget);
    expect(find.text(_playlist.name), findsOneWidget);
  });

  for (final daily in [true, false]) {
    final name = daily ? 'daily recommendations' : 'playlist';
    final tracks = daily ? _dailyTracks : _playlistTracks;
    testWidgets('remote confirmation plays the focused $name track once', (
      tester,
    ) async {
      final state = await _openCollection(tester, daily: daily);
      await _downTo(tester, _row(tracks.first));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(state.played, [tracks.first]);

      final second = _row(tracks[1]);
      await _downTo(tester, second);
      final rowBefore = tester.widget<LargeScreenTrackRow>(second);
      final focusBefore = FocusManager.instance.primaryFocus;
      await _sendSelect(tester, ui.KeyEventType.down, 1000);
      state.refreshPage();
      await tester.pump();
      expect(
        tester.widget<LargeScreenTrackRow>(second),
        isNot(same(rowBefore)),
      );
      expect(FocusManager.instance.primaryFocus, same(focusBefore));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(TrackBatchBar), findsNothing);
      expect(state.played, [tracks.first]);
      await _sendSelect(tester, ui.KeyEventType.up, 2000);
      await tester.pumpAndSettle();
      expect(state.requestedQueue, tracks);
      expect(state.played, [tracks.first, tracks[1]]);

      await _downTo(tester, _row(tracks[2]));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(state.played, tracks);
      expect(find.byType(TrackBatchBar), findsNothing);
    });
  }

  testWidgets('a remote hold selects once, then OK toggles other tracks', (
    tester,
  ) async {
    final state = await _openCollection(tester, daily: true);
    await _downTo(tester, _row(_dailyTracks[0]));
    final bar = find.byType(TrackBatchBar);
    const downMs = 2000;
    await _sendSelect(tester, ui.KeyEventType.down, downMs);
    await tester.pump(const Duration(seconds: 1));
    await _sendSelect(tester, ui.KeyEventType.repeat, downMs + 60);
    await tester.pump();
    expect(bar, findsNothing);
    final heldMs = downMs + kLongPressTimeout.inMilliseconds;
    await _sendSelect(tester, ui.KeyEventType.repeat, heldMs);
    await tester.pump();
    expect(tester.widget<TrackBatchBar>(bar).selectedCount, 1);
    await _sendSelect(tester, ui.KeyEventType.repeat, heldMs + 40);
    await _sendSelect(tester, ui.KeyEventType.up, heldMs + 60);
    await tester.pumpAndSettle();
    expect(
      tester.widget<LargeScreenTrackRow>(_row(_dailyTracks[0])).selected,
      isTrue,
    );

    await _downTo(tester, _row(_dailyTracks[1]));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tester.widget<TrackBatchBar>(bar).selectedCount, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tester.widget<TrackBatchBar>(bar).selectedCount, 1);
    expect(state.played, isEmpty);
  });

  testWidgets('moving focus cancels the press on the previous track', (
    tester,
  ) async {
    final state = await _openCollection(tester, daily: false);
    await _downTo(tester, _row(_playlistTracks[0]));
    await _sendSelect(tester, ui.KeyEventType.down, 3000);
    await _downTo(tester, _row(_playlistTracks[1]));
    await tester.pump(const Duration(seconds: 1));
    await _sendSelect(tester, ui.KeyEventType.repeat, 3750);
    await _sendSelect(tester, ui.KeyEventType.up, 4000);
    await tester.pumpAndSettle();
    expect(state.played, isEmpty);
    expect(find.byType(TrackBatchBar), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(state.played, [_playlistTracks[1]]);
  });

  testWidgets('touch and mouse keep their tap and long-press actions', (
    tester,
  ) async {
    final state = await _openCollection(tester, daily: false);
    final first = _row(_playlistTracks[0]);
    final second = _row(_playlistTracks[1]);
    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      await tester.tap(first, kind: kind);
      await tester.pumpAndSettle();
      expect(state.played.last, _playlistTracks[0]);
      await tester.longPress(second, kind: kind);
      await tester.pumpAndSettle();
      expect(tester.widget<LargeScreenTrackRow>(second).selected, isTrue);
      await tester.tap(first, kind: kind);
      await tester.pumpAndSettle();
      expect(tester.widget<LargeScreenTrackRow>(first).selected, isTrue);
      await tester.tap(find.byKey(const ValueKey('batch-close')), kind: kind);
      await tester.pumpAndSettle();
    }
    expect(state.played, [_playlistTracks[0], _playlistTracks[0]]);
    expect(find.byType(TrackBatchBar), findsNothing);
  });
}
