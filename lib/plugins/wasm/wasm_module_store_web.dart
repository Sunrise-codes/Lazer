import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<JSAny?> _result(web.IDBRequest request) {
  final result = Completer<JSAny?>();
  request.onsuccess = ((web.Event _) => result.complete(request.result)).toJS;
  request.onerror = ((web.Event _) => result.completeError(
    StateError(request.error?.message ?? 'Cannot access stored Wasm modules'),
  )).toJS;
  return result.future;
}

Future<web.IDBDatabase> _open() async {
  final request = web.window.indexedDB.open('lazer-wasm-modules-v1', 1);
  request.onupgradeneeded = ((web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore('modules');
  }).toJS;
  return (await _result(request)) as web.IDBDatabase;
}

Future<Uint8List> readStoredWasmModule(String key, String field) async {
  final database = await _open();
  try {
    final store = database.transaction('modules'.toJS).objectStore('modules');
    final value = await _result(store.get('$key/$field'.toJS));
    if (value == null || !value.isA<JSUint8Array>()) {
      throw const FormatException('Missing persisted Wasm module');
    }
    return (value as JSUint8Array).toDart;
  } finally {
    database.close();
  }
}

Future<void> writeStoredWasmModules(String key, {Uint8List? entry, Uint8List? view}) async {
  final database = await _open();
  try {
    final tx = database.transaction('modules'.toJS, 'readwrite');
    final done = Completer<void>();
    tx.oncomplete = ((web.Event _) => done.complete()).toJS;
    tx.onabort = ((web.Event _) => done.completeError(
      StateError(tx.error?.message ?? 'Could not update stored Wasm modules'),
    )).toJS;
    final store = tx.objectStore('modules');
    for (final (field, bytes) in [('module', entry), ('viewModule', view)]) {
      final objectKey = '$key/$field'.toJS;
      if (bytes == null) {
        store.delete(objectKey);
      } else {
        store.put(bytes.toJS, objectKey);
      }
    }
    await done.future;
  } finally {
    database.close();
  }
}
