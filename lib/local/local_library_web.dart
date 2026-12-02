// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../data/audio_quality.dart';
import '../data/models.dart';
import '../state/build_safe_notifier.dart';

/// Where a file in the local library came from.
enum LocalTrackSource { download, scan, cache }

String localTrackIdForPath(String path) =>
    'local:${sha1.convert(utf8.encode(path))}';

/// One file in the local library: a download, an imported file or a scanned
/// file.
class LocalTrack {
  LocalTrack({
    required this.track,
    required this.path,
    required this.source,
    required this.modifiedAt,
    required this.addedAt,
    this.quality,
    this.bytes,
    this.missing = false,
  });

  final Track track;
  final String path;
  final LocalTrackSource source;
  final AudioQuality? quality;
  final int? bytes;
  final DateTime modifiedAt;
  final DateTime addedAt;
  bool missing;

  bool get isDownload => source == LocalTrackSource.download;
  bool get isCache => source == LocalTrackSource.cache;
  String get id => track.id;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'track': track.toJson(),
    'path': path,
    'source': source.name,
    'quality': quality?.name,
    'bytes': bytes,
    'modifiedAt': modifiedAt.millisecondsSinceEpoch,
    'addedAt': addedAt.millisecondsSinceEpoch,
  };

  factory LocalTrack.fromJson(Map<String, dynamic> json) => LocalTrack(
    track: Track.fromJson(
      (json['track'] as Map<String, dynamic>?) ?? const <String, dynamic>{},
    ),
    path: json['path'] as String? ?? '',
    source: switch (json['source']) {
      'download' => LocalTrackSource.download,
      'cache' => LocalTrackSource.cache,
      _ => LocalTrackSource.scan,
    },
    quality: AudioQuality.values
        .where((value) => value.name == json['quality'])
        .firstOrNull,
    bytes: (json['bytes'] as num?)?.toInt(),
    modifiedAt: DateTime.fromMillisecondsSinceEpoch(
      (json['modifiedAt'] as num?)?.toInt() ?? 0,
    ),
    addedAt: DateTime.fromMillisecondsSinceEpoch(
      (json['addedAt'] as num?)?.toInt() ?? 0,
    ),
  );
}

/// Imported audio files, kept in the browser's IndexedDB. A track's `path` is
/// its store key, and playback resolves it to an object URL.
class LocalBlobStore {
  LocalBlobStore._();
  static final LocalBlobStore instance = LocalBlobStore._();

  final _sessionFiles = <String, html.Blob>{};
  final Map<String, String> _urls = <String, String>{};
  Object? _db;
  Future<void> _pending = Future.value();

  // Keep URL ownership, session fallback and IndexedDB in the same order
  // when an import overlaps a playback lookup, replacement or removal.
  Future<T> _ordered<T>(Future<T> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<dynamic> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final factory = html.window.indexedDB;
    if (factory == null) throw StateError('浏览器不能保存本地音乐');
    final db = await factory.open(
      'lazer.local',
      version: 1,
      onUpgradeNeeded: (event) {
        final created = (event.target as dynamic).result;
        created.createObjectStore('tracks', keyPath: 'id');
      },
    );
    return _db = db;
  }

  Future<void> put(String id, html.Blob file) => _ordered(() async {
    try {
      final db = await _open();
      final write = db.transaction('tracks', 'readwrite');
      await Future.wait<dynamic>([
        write.completed,
        write.objectStore('tracks').put({'id': id, 'file': file}),
      ]);
      _sessionFiles.remove(id);
    } catch (_) {
      // Private mode or a full disk can refuse persistence.
      _sessionFiles[id] = file;
    }
    _revokeUrl(id);
  });

  Future<html.Blob?> _file(String id) async {
    final cached = _sessionFiles[id];
    if (cached != null) return cached;
    try {
      final db = await _open();
      final Object? row = await db
          .transaction('tracks', 'readonly')
          .objectStore('tracks')
          .getObject(id);
      if (row is Map) {
        final file = row['file'];
        if (file is html.Blob) return file;
        // Earlier imports stored a typed array under 'bytes'.
        final legacy = row['bytes'];
        if (legacy is Uint8List || legacy is ByteBuffer) {
          return html.Blob([legacy]);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> url(String id) => _ordered(() async {
    final cached = _urls[id];
    if (cached != null) return cached;
    final file = await _file(id);
    if (file == null) return null;
    return _urls[id] = html.Url.createObjectUrl(file);
  });

  void _revokeUrl(String id) {
    final url = _urls.remove(id);
    if (url != null) html.Url.revokeObjectUrl(url);
  }

  Future<void> remove(String id) => _ordered(() async {
    _sessionFiles.remove(id);
    _revokeUrl(id);
    try {
      final db = await _open();
      await db
          .transaction('tracks', 'readwrite')
          .objectStore('tracks')
          .delete(id);
    } catch (_) {}
  });

  Future<void> clear() => _ordered(() async {
    for (final url in _urls.values) {
      html.Url.revokeObjectUrl(url);
    }
    _urls.clear();
    _sessionFiles.clear();
    try {
      final db = await _open();
      await db.transaction('tracks', 'readwrite').objectStore('tracks').clear();
    } catch (_) {}
  });
}

/// Browser library: imported files live in [LocalBlobStore], metadata in
/// memory for the session.
class LocalLibrary extends ChangeNotifier with BuildSafeNotifier {
  LocalLibrary({
    Object? fileExists,
    Object? supportDirectory,
    Object? documentsDirectory,
  });

  final List<LocalTrack> _tracks = <LocalTrack>[];
  int _tracksRevision = 0;
  bool _loaded = false;

  List<LocalTrack> get tracks => List<LocalTrack>.unmodifiable(_tracks);
  List<Track> get playableTracks => <Track>[
    for (final entry in _tracks)
      if (!entry.missing) entry.track,
  ];
  int get tracksRevision => _tracksRevision;
  List<String> get scanRoots => const <String>[];
  bool get loaded => _loaded;
  bool get verifying => false;
  int get count => _tracks.length;
  int get availableCount => _tracks.where((entry) => !entry.missing).length;
  int get totalBytes =>
      _tracks.fold<int>(0, (sum, entry) => sum + (entry.bytes ?? 0));

  Future<void> load() async {
    _loaded = true;
  }

  Future<void> refreshMissing() async {}

  Future<void> addTracks(Iterable<LocalTrack> entries) async {
    for (final entry in entries) {
      final index = _tracks.indexWhere((value) => value.id == entry.id);
      if (index >= 0) {
        _tracks[index] = entry;
      } else {
        _tracks.add(entry);
      }
    }
    _tracksRevision++;
    _loaded = true;
    notifyListeners();
  }

  Future<String?> playbackUrl(Track track, {AudioQuality? quality}) async {
    final entry = _tracks
        .where((value) => !value.missing && value.id == track.id)
        .firstOrNull;
    if (entry == null) return null;
    return LocalBlobStore.instance.url(entry.path);
  }

  Future<File?> localFileFor(Track track, {AudioQuality? quality}) async =>
      null;
  LocalTrack? entryForPath(String path) =>
      _tracks.where((value) => value.path == path).firstOrNull;
  Future<void> remove(LocalTrack entry, {bool deleteFile = false}) async {
    _tracks.remove(entry);
    _tracksRevision++;
    await LocalBlobStore.instance.remove(entry.path);
    notifyListeners();
  }

  Future<void> clearMissing() async {
    _tracks.removeWhere((entry) => entry.missing);
    _tracksRevision++;
    notifyListeners();
  }

  Future<void> addScanRoot(String path) async {}
  Future<void> removeScanRoot(String path) async {}
  Future<void> removeScannedUnder(String root) async {}
}
