import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../theme/font_file.dart';
import 'plugin_package.dart';

// Keep font binaries out of localStorage. Each record belongs to one immutable
// plugin ZIP so a failed upgrade can switch back to the previous record.
Future<web.IDBDatabase> _open() {
  final ready = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open('lazer-plugin-fonts', 1);
  request.onupgradeneeded = ((web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore('fonts');
  }).toJS;
  request.onsuccess = ((web.Event _) {
    ready.complete(request.result as web.IDBDatabase);
  }).toJS;
  request.onerror = ((web.Event _) {
    ready.completeError(
      StateError(request.error?.message ?? 'Cannot open plugin fonts'),
    );
  }).toJS;
  return ready.future;
}

Future<void> writePluginFonts(
  String id,
  String revision,
  Map<String, Uint8List>? files,
) async {
  final db = await _open();
  try {
    final tx = db.transaction('fonts'.toJS, 'readwrite');
    final done = Completer<void>();
    tx.oncomplete = ((web.Event _) => done.complete()).toJS;
    tx.onabort = ((web.Event _) {
      done.completeError(
        StateError(tx.error?.message ?? 'Cannot save plugin fonts'),
      );
    }).toJS;
    final key = '$id/$revision'.toJS;
    final store = tx.objectStore('fonts');
    if (files == null) {
      store.delete(key);
    } else {
      final record = JSObject();
      for (final entry in files.entries) {
        record.setProperty(entry.key.toJS, entry.value.toJS);
      }
      store.put(record, key);
    }
    await done.future;
  } finally {
    db.close();
  }
}

Future<Map<String, Uint8List>> readPluginFontFiles(
  String id,
  String revision,
  Set<String> paths, {
  bool textures = false,
}) async {
  final db = await _open();
  try {
    final request = db
        .transaction('fonts'.toJS)
        .objectStore('fonts')
        .get('$id/$revision'.toJS);
    final ready = Completer<JSObject?>();
    request.onsuccess = ((web.Event _) => ready.complete(
      request.result as JSObject?,
    )).toJS;
    request.onerror = ((web.Event _) {
      ready.completeError(
        StateError(request.error?.message ?? 'Cannot read plugin fonts'),
      );
    }).toJS;
    final record = await ready.future;
    final files = <String, Uint8List>{};
    var pixels = 0;
    for (final path in paths) {
      final bytes = record?.getProperty<JSUint8Array?>(path.toJS)?.toDart;
      if (bytes == null) {
        throw FormatException(
          'Missing plugin ${textures ? 'texture' : 'font'}: $path',
        );
      }
      if (textures && bytes.length > maxCanvasTextureBytes) {
        throw const FormatException('插件解压后体积过大。');
      }
      if (textures) {
        pixels += canvasTexturePixels(bytes);
        if (pixels > maxCanvasTexturePixels) {
          throw const FormatException('Too many canvas texture pixels');
        }
      } else {
        validateFontFile(bytes);
      }
      files[path] = bytes;
    }
    return files;
  } finally {
    db.close();
  }
}
