import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart';

/// libmpv's process output has already lost the music at volume zero.
/// Read a short block from the same local bytes, with no sound device,
/// playlist expansion, scripts or network access. Only visible meters ask
/// for blocks, and all native calls and file I/O run off the UI isolate.
class DesktopPcmDecoder {
  static const rate = 48000;
  static const seconds = 4;

  static Future<Int16List?> read(String library, String file, int startFrame) =>
      Isolate.run(() => _decode(library, file, startFrame));

  static Int16List? _decode(String library, String file, int startFrame) {
    final temp = Directory.systemTemp.createTempSync('lazer-pcm-');
    final output = File('${temp.path}/window.raw');
    DynamicLibrary? dylib;
    try {
      dylib = DynamicLibrary.open(library);
      final mpv = MPV(dylib);
      final ctx = mpv.mpv_create();
      if (ctx == nullptr) return null;
      try {
        final complete = using((arena) {
          Pointer<Int8> string(String s) =>
              s.toNativeUtf8(allocator: arena).cast();
          final options = {
            'config': 'no',
            'load-scripts': 'no',
            'access-references': 'no',
            'audio-file-auto': 'no',
            'sub-auto': 'no',
            'demuxer': 'lavf',
            'demuxer-lavf-o': 'protocol_whitelist=file',
            'video': 'no',
            'ao': 'pcm',
            'ao-pcm-file': output.path,
            'ao-pcm-waveheader': 'no',
            'audio-format': 's16',
            'audio-samplerate': '$rate',
            'audio-channels': 'mono',
            'start': (startFrame / rate).toStringAsFixed(6),
            'length': '$seconds',
          };
          for (final option in options.entries) {
            if (mpv.mpv_set_option_string(
                  ctx,
                  string(option.key),
                  string(option.value),
                ) <
                0) {
              return false;
            }
          }
          if (mpv.mpv_initialize(ctx) < 0) return false;
          final args = arena<Pointer<Int8>>(3);
          args[0] = string('loadfile');
          args[1] = string(file);
          args[2] = nullptr;
          if (mpv.mpv_command(ctx, args) < 0) return false;
          final watch = Stopwatch()..start();
          while (watch.elapsed < const Duration(seconds: 2)) {
            final event = mpv.mpv_wait_event(ctx, .1).ref;
            if (event.event_id == mpv_event_id.MPV_EVENT_END_FILE) {
              return event.data.cast<mpv_event_end_file>().ref.error >= 0;
            }
            if (event.event_id == mpv_event_id.MPV_EVENT_SHUTDOWN) break;
          }
          return false;
        });
        if (!complete) return null;
      } finally {
        mpv.mpv_terminate_destroy(ctx);
      }
      if (!output.existsSync() || output.lengthSync() > seconds * rate * 2) {
        return null;
      }
      return Int16List.view(output.readAsBytesSync().buffer);
    } finally {
      dylib?.close();
      temp.deleteSync(recursive: true);
    }
  }
}
