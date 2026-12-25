import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';
// Reuse the exact library chosen by MediaKit, including a user-supplied path.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

import 'desktop_pcm_decoder.dart';
import 'playback_pcm.dart';

/// An analysis window follows the presented decoder's clock, including seeks.
/// The listening player alone controls the audio device and playback gain.
class DesktopAnalysisPlayer extends AudioPlayer implements PlaybackPcmReader {
  DesktopAnalysisPlayer()
    : super(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        androidApplyAudioAttributes: false,
      );

  static const _rate = DesktopPcmDecoder.rate;
  static const _window = 2048;
  File? _file;
  _ProgressiveSource? _remote;
  Int16List? _block;
  int _start = 0;
  int _timeline = 0;
  Future<void>? _pending;
  final _retry = Stopwatch();

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) {
    _release();
    if (source is ProgressiveAudioSource) {
      final uri = source.uri;
      if (uri.scheme == 'file') {
        _file = File.fromUri(uri);
      } else if (uri.scheme == 'https' || uri.scheme == 'http') {
        source = _remote = _ProgressiveSource(source);
      }
    }
    return super.setAudioSource(
      source,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
    );
  }

  @override
  Future<void> seek(Duration? position, {int? index}) {
    // An in-flight prefetch must not replace the block at the new position.
    _timeline++;
    _retry.stop();
    return super.seek(position, index: index);
  }

  Future<void> _fill(File file, int start, int timeline) async {
    try {
      final block = await DesktopPcmDecoder.read(
        NativeLibrary.path,
        file.path,
        start,
      );
      if (timeline != _timeline) return;
      if (block != null && block.isNotEmpty) {
        // A partial download may end before the requested position. Do not
        // publish that short read or keep retrying it on every animation tick.
        final frame =
            position.inMicroseconds * _rate ~/ Duration.microsecondsPerSecond;
        if (frame < start || frame > start + block.length) {
          _retry
            ..reset()
            ..start();
          return;
        }
        _retry.stop();
        _block = block;
        _start = start;
        return;
      }
    } on Object {
      // A missing codec or an incomplete file must not interrupt playback.
    } finally {
      _pending = null;
    }
    if (timeline == _timeline) {
      _retry
        ..reset()
        ..start();
    }
  }

  @override
  Future<PlaybackPcmWindow?> readAnalysisWindow() async {
    final file = _file ?? _remote?.file;
    if (file == null) return null;
    final frame =
        position.inMicroseconds * _rate ~/ Duration.microsecondsPerSecond;
    final block = _block;
    final end = frame - _start;
    final valid = block != null && end >= 0 && end <= block.length;
    // A short final block already covers the end of the track. Wait until
    // playback actually outgrows it before retrying a partial download.
    final prefetch =
        valid &&
        block.length >= _rate * DesktopPcmDecoder.seconds &&
        block.length - end < _rate ~/ 2;
    if ((!valid || prefetch) &&
        _pending == null &&
        (!_retry.isRunning || _retry.elapsedMilliseconds >= 500)) {
      // Overlap by half a second so the next read never needs an old block.
      _pending = _fill(file, math.max(0, frame - _rate ~/ 2), _timeline);
    }
    if (!valid || end == 0) return null;
    final count = math.min(end, _window);
    final samples = Float32List(count);
    for (var i = 0; i < count; i++) {
      samples[i] = block[end - count + i] / 32768;
    }
    return PlaybackPcmWindow(samples: samples, sampleRate: _rate.toDouble());
  }

  void _release() {
    _timeline++;
    final remote = _remote;
    _remote = null;
    _file = null;
    _block = null;
    _retry.stop();
    if (remote != null) unawaited(remote.close(_pending));
  }

  @override
  Future<void> stop() {
    _release();
    return super.stop();
  }

  @override
  Future<void> dispose() {
    _release();
    return super.dispose();
  }
}

/// Mirror only ranges actually requested by the playback decoder. Fetching
/// the URL again for analysis would break single-use and signed streams.
// ignore: experimental_member_use
class _ProgressiveSource extends StreamAudioSource {
  _ProgressiveSource(this.source) : super(tag: source.tag);

  static final _range = RegExp(
    r'^bytes (\d+)-(\d+)/(\d+|\*)$',
    caseSensitive: false,
  );
  static const _limit = 256 * 1024 * 1024;
  final ProgressiveAudioSource source;
  final _client = HttpClient();
  File? file;
  Directory? _temp;
  RandomAccessFile? _writer;
  Future<void> _writes = Future.value();
  int _queuedBytes = 0;
  bool _closed = false;
  bool _disabled = false;

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final request = await _client.getUrl(source.uri);
    request.maxRedirects = 20;
    source.headers?.forEach(request.headers.set);
    // The file offsets below refer to the original media, not a compressed
    // HTTP representation.
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (start != null) {
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=$start-${end == null ? '' : end - 1}',
      );
    }
    final response = await request.close();
    final headers = response.headers;
    final partial = response.statusCode == HttpStatus.partialContent;
    final range = _range.firstMatch(
      headers.value(HttpHeaders.contentRangeHeader) ?? '',
    );
    final offset = partial ? int.tryParse(range?[1] ?? '') : 0;
    final last = int.tryParse(range?[2] ?? '');
    final total = partial ? int.tryParse(range?[3] ?? '') : null;
    final compressed =
        response.compressionState ==
        HttpClientResponseCompressionState.decompressed;
    if (offset == null ||
        (partial
            ? compressed ||
                  offset != (start ?? 0) ||
                  last == null ||
                  last < offset ||
                  (total != null && last >= total)
            : response.statusCode != HttpStatus.ok)) {
      await response.listen(null).cancel();
      throw HttpException(
        'Invalid playback response (HTTP ${response.statusCode})',
      );
    }
    final length = partial
        ? last! - offset + 1
        : compressed || response.contentLength < 0
        ? null
        : response.contentLength;
    // ignore: experimental_member_use
    return StreamAudioResponse(
      rangeRequestsSupported:
          partial || headers.value(HttpHeaders.acceptRangesHeader) == 'bytes',
      sourceLength: total,
      contentLength: length,
      offset: partial ? offset : null,
      contentType:
          headers.value(HttpHeaders.contentTypeHeader) ??
          'application/octet-stream',
      stream: _mirror(response, offset),
    );
  }

  Stream<List<int>> _mirror(HttpClientResponse response, int offset) async* {
    await for (final chunk in response) {
      if (_closed) return;
      if (!_disabled && offset + chunk.length <= _limit) {
        // Serialize the shared cursor without making playback wait for disk.
        // If the disk falls behind, abandon the mirror instead of buffering
        // an unbounded number of network chunks.
        if (_queuedBytes + chunk.length > 4 * 1024 * 1024) {
          _disabled = true;
        } else {
          final at = offset;
          _queuedBytes += chunk.length;
          _writes = _writes.then((_) async {
            try {
              await _append(chunk, at);
            } finally {
              _queuedBytes -= chunk.length;
            }
          });
        }
      }
      offset += chunk.length;
      yield chunk;
    }
  }

  Future<void> _append(List<int> bytes, int offset) async {
    if (_closed || _disabled) return;
    try {
      final dir = _temp ??= await Directory.systemTemp.createTemp(
        'lazer-stream-',
      );
      final path = file ?? File('${dir.path}/audio');
      final writer = _writer ??= await path.open(mode: FileMode.write);
      await writer.setPosition(offset);
      await writer.writeFrom(bytes);
      if (offset == 0) file = path;
    } on IOException {
      _disabled = true;
    }
  }

  Future<void> close(Future<void>? decoding) async {
    _closed = true;
    _client.close(force: true);
    await _writes;
    await decoding;
    try {
      try {
        await _writer?.close();
      } finally {
        await _temp?.delete(recursive: true);
      }
    } on IOException {
      // A temporary file can still be locked during shutdown.
    }
  }
}
