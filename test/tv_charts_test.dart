import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/cache/disk_cache.dart';
import 'package:lazer_nextgen/data/biliboard.dart';
import 'package:lazer_nextgen/data/billboard.dart';
import 'package:lazer_nextgen/data/catalog.dart';
import 'package:lazer_nextgen/data/models.dart';
import 'package:lazer_nextgen/state/app_state.dart';
import 'package:lazer_nextgen/theme/apple_design.dart';
import 'package:lazer_nextgen/tv/large_screen_pages.dart';
import 'package:lazer_nextgen/tv/tv_mode.dart';
import 'package:lazer_nextgen/ui/shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/music_gateway.dart';

const _chart = MusicChart(
  id: 'billboard:today',
  providerKey: 'billboard:hot-100',
  title: 'Billboard Hot 100',
  source: 'Billboard',
  issueLabel: '',
  entries: [
    ChartEntry(rank: 1, title: 'First', artist: ''),
    ChartEntry(rank: 2, title: 'Second', artist: ''),
  ],
);

class _Billboard extends BillboardClient {
  @override
  Future<MusicChart?> latestChart() async => _chart;

  @override
  Future<MusicChart> withHistory(MusicChart chart) =>
      Completer<MusicChart>().future;
}

class _Biliboard extends BiliboardClient {
  @override
  Future<List<MusicChart>> latestCharts() =>
      Completer<List<MusicChart>>().future;
}

class _Gateway extends TestMusicGateway {
  _Gateway([this.connectionId = 'test']);

  @override
  final String connectionId;
  late final boards = Completer<List<MusicPlaylist>>();
  final songs = <String, Completer<MusicPage<MusicSong>>>{};
  final searches = <String>[];
  bool offline = true;

  @override
  Set<MusicCapability> get capabilities => {
    MusicCapability.homeFeed,
    MusicCapability.charts,
    MusicCapability.search,
  };

  @override
  Future<MusicHome> homeFeed() async => const MusicHome();

  MusicPlaylist board(String name) =>
      MusicPlaylist(id: id(MusicEntityKind.playlist, name), name: name);

  MusicPage<MusicSong> page(String title) => MusicPage(
    [
      MusicSong(
        id: id(MusicEntityKind.song, title),
        title: title,
        artists: [],
        duration: const Duration(minutes: 3),
      ),
    ],
    offset: 0,
    hasMore: false,
  );

  @override
  Future<List<MusicPlaylist>> charts() => boards.future;

  @override
  Future<MusicPage<MusicSong>> playlistSongs(
    MusicId id, {
    int limit = 100,
    int offset = 0,
  }) => (songs[id.value] = Completer<MusicPage<MusicSong>>()).future;

  @override
  Future<MusicSearchResult> search(
    String query, {
    int limit = 30,
    int offset = 0,
  }) async {
    searches.add(query);
    if (offline || query == 'Second') {
      return Completer<MusicSearchResult>().future;
    }
    return MusicSearchResult(
      songs: page(query),
      artists: MusicPage([], offset: 0, hasMore: false),
      albums: MusicPage([], offset: 0, hasMore: false),
      playlists: MusicPage([], offset: 0, hasMore: false),
    );
  }
}

void main() {
  late _Gateway gateway;
  late AppState state;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gateway = _Gateway();
    state = AppState(
      deviceIsTelevision: true,
      enableExternalCharts: true,
      catalog: Catalog(
        gateway: gateway,
        cache: DiskCache(
          directory: () async => throw StateError('No disk cache'),
        ),
        billboard: _Billboard(),
        charts: _Biliboard(),
      ),
    );
  });
  tearDown(() => state.dispose());

  testWidgets('a ready chart is visible even when both other sources hang', (
    tester,
  ) async {
    final refresh = state.refreshDiscoveryCharts();
    await tester.pump();
    expect(state.discoveryCharts, [_chart]);
    await tester.pump(const Duration(seconds: 25));
    expect(state.discoveryChartsLoading, isFalse);
    await refresh;
    expect(state.discoveryChartsError, isNull);
    expect(state.discoveryCharts, [_chart]);
  });

  testWidgets(
    'provider chart requests leave room for playback and isolate failures',
    (tester) async {
      gateway.boards.complete(
        ['one', 'bad', 'two'].map(gateway.board).toList(),
      );
      final refresh = state.refreshDiscoveryCharts();
      await tester.pump();
      expect(gateway.songs.keys, ['one']);
      gateway.songs['one']!.complete(gateway.page('First'));
      await tester.pump();
      expect(state.discoveryCharts.last.title, 'one');
      gateway.songs['bad']!.completeError(StateError('Unavailable'));
      await tester.pump();
      gateway.songs['two']!.complete(gateway.page('Second'));
      await tester.pump(const Duration(seconds: 25));
      await refresh;
      expect(state.discoveryCharts.map((chart) => chart.title), [
        _chart.title,
        'one',
        'two',
      ]);
      expect(state.discoveryCharts.last.entries.single.track?.title, 'Second');
    },
  );

  testWidgets(
    'a late board cannot repopulate the shelf after switching providers',
    (tester) async {
      gateway.boards.complete([gateway.board('old')]);
      final oldRefresh = state.refreshDiscoveryCharts();
      await tester.pump();
      final next = _Gateway('new');
      state.catalog.connections.add(next, select: true);
      next.boards.complete([next.board('new')]);
      final newRefresh = state.refreshDiscoveryCharts();
      await tester.pump();
      next.songs['new']!.complete(next.page('New song'));
      await tester.pump();
      expect(state.discoveryCharts.last.title, 'new');
      gateway.songs['old']!.complete(gateway.page('Old song'));
      await tester.pump(const Duration(seconds: 25));
      await Future.wait([newRefresh, oldRefresh]);
      expect(state.discoveryCharts.map((chart) => chart.title), [
        _chart.title,
        'new',
      ]);
      expect(state.discoveryChartsLoading, isFalse);
    },
  );

  testWidgets(
    'TV opens a ready board from home, retries a stall and plays the first match',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          showSemanticsDebugger: false,
          theme: buildAppleTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              navigationMode: NavigationMode.directional,
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: TvScope(active: true, child: AppShell(state: state)),
        ),
      );
      await state.refreshHome();
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('chart:${_chart.id}'));
      final outline = find.descendant(
        of: card,
        matching: find.byType(TvFocusOutline),
      );
      for (var step = 0; step < 5 && outline.evaluate().isEmpty; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(outline, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(LargeScreenChartPage), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);
      gateway.offline = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(gateway.searches, contains('Second'));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(state.current?.title, 'First');
      state.pause();
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('正在载入排行榜…'), findsNothing);
      expect(find.text('重试'), findsOneWidget);
      expect(state.current?.title, 'First');
      await tester.pump(const Duration(seconds: 20));
    },
  );
}
