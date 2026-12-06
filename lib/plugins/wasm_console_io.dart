import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'wasm_console.dart';
import 'wasm_console_disk_io.dart';

Future<WasmConsoleSession> prepareWasmConsole(
  String id,
  WasmConsoleSpec spec,
  String language,
  Uint8List image,
  bool Function() active, {
  Uint8List? diskSeed,
  Directory? diskDirectory,
}) async {
  validateConsoleImage(image);
  final html = await rootBundle.loadString('assets/wasm_console/index.html');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final random = Random.secure();
  final token = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
  final uri = Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: server.port,
    path: '/$token',
    fragment: spec.fragment(id, language),
  );
  WasmConsoleDisk? disk;
  try {
    if (spec.diskSha256 case final digest?) {
      disk = await WasmConsoleDisk.open(diskDirectory!, diskSeed!, digest);
    }
  } catch (_) {
    await server.close(force: true);
    rethrow;
  }
  Future<void> serve(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers.set('Cache-Control', 'no-store');
      if (!active() ||
          request.headers.value(HttpHeaders.hostHeader) != uri.authority) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (disk != null && request.uri.path == '${uri.path}/disk') {
        await disk.serve(request);
        return;
      }
      if (disk != null &&
          request.method == 'GET' &&
          request.uri.path == '${uri.path}/disk-worker.js') {
        response.headers
          ..contentType = ContentType(
            'application',
            'javascript',
            charset: 'utf-8',
          )
          ..set('Cross-Origin-Embedder-Policy', 'require-corp');
        response.write(
          await rootBundle.loadString('assets/wasm_console/disk-worker.js'),
        );
        return;
      }
      if (request.method != 'GET' || request.uri.path != uri.path) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers
        ..contentType = ContentType.html
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('Cross-Origin-Opener-Policy', 'same-origin')
        ..set('Cross-Origin-Embedder-Policy', 'require-corp')
        ..set('X-Content-Type-Options', 'nosniff');
      const marker =
          '<script id="machine-image" type="application/octet-stream">';
      final split = html.indexOf(marker) + marker.length;
      response.write(html.substring(0, split));
      response.write(base64Encode(image));
      response.write(html.substring(split));
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      try {
        await response.close();
      } on IOException {
        // The embedded view may already have gone away.
      }
    }
  }

  // Range requests share a file cursor. Drain them before releasing the lock.
  var pending = Future<void>.value();
  server.listen((request) {
    pending = pending.then((_) => serve(request));
  });
  Future<void>? closing;
  Future<void> close() => closing ??= () async {
    try {
      await server.close(force: true);
      await pending;
    } finally {
      await disk?.close();
    }
  }();

  if (!active()) {
    await close();
    throw StateError('Console is inactive');
  }
  return WasmConsoleSession(uri, close: close);
}
