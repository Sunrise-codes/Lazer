import 'dart:io';
import 'dart:typed_data';

import 'wasm_console.dart';

/// One writable ext4 device per installed plugin. Clients only see byte ranges.
class WasmConsoleDisk {
  WasmConsoleDisk._(this._image, this._lock, this._path);
  static final _open = <String>{};
  final RandomAccessFile _image;
  final RandomAccessFile _lock;
  final String _path;

  static Future<WasmConsoleDisk> open(
    Directory directory,
    Uint8List seed,
    String digest,
  ) async {
    validateConsoleDisk(seed, digest);
    await directory.create(recursive: true);
    final path = await directory.resolveSymbolicLinks();
    if (!_open.add(path)) throw StateError('Linux disk is already open');
    RandomAccessFile? lock;
    try {
      lock = await File('$path/owner.lock').open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      final image = File('$path/alpine.ext4');
      if (!await image.exists()) {
        final tmp = File('$path/alpine.ext4.new');
        final out = await tmp.open(mode: FileMode.write);
        try {
          var length = 0;
          Stream<List<int>> compressed() async* {
            for (var at = 0; at < seed.length; at += 4096) {
              final end = at + 4096 < seed.length ? at + 4096 : seed.length;
              yield Uint8List.sublistView(seed, at, end);
            }
          }

          await for (final bytes in compressed().transform(gzip.decoder)) {
            length += bytes.length;
            if (length > consoleDiskCapacity) {
              throw const FormatException('Oversized system disk');
            }
            await out.writeFrom(bytes);
          }
          if (length != consoleDiskCapacity) {
            throw const FormatException('Incomplete system disk');
          }
          await out.setPosition(1080);
          final magic = await out.read(2);
          if (magic[0] != 0x53 || magic[1] != 0xef) {
            throw const FormatException('Expected an ext4 filesystem');
          }
          await out.flush();
        } finally {
          await out.close();
        }
        await tmp.rename(image.path);
      }
      if (await image.length() != consoleDiskCapacity) {
        throw StateError('Saved disk has an unexpected size');
      }
      return WasmConsoleDisk._(
        await image.open(mode: FileMode.append),
        lock,
        path,
      );
    } catch (_) {
      await lock?.close();
      _open.remove(path);
      rethrow;
    }
  }

  Future<void> serve(HttpRequest request) async {
    final reply = request.response;
    if (request.headers.value('X-Lazer-Disk') != '1') {
      reply.statusCode = HttpStatus.forbidden;
      return;
    }
    if (request.method == 'POST' && request.uri.query == 'flush') {
      await _image.flush();
      reply.statusCode = HttpStatus.noContent;
      return;
    }
    final offset = int.tryParse(request.uri.queryParameters['offset'] ?? '');
    final size = int.tryParse(request.uri.queryParameters['length'] ?? '');
    if (offset == null ||
        size == null ||
        offset < 0 ||
        size < 1 ||
        size > 1024 * 1024 ||
        offset > consoleDiskCapacity - size ||
        offset % 512 != 0 ||
        size % 512 != 0) {
      reply.statusCode = HttpStatus.badRequest;
      return;
    }
    if (request.method == 'GET') {
      await _image.setPosition(offset);
      final bytes = await _image.read(size);
      if (bytes.length != size) throw StateError('Short disk read');
      reply.headers.contentType = ContentType.binary;
      reply.add(bytes);
    } else if (request.method == 'PUT' && request.contentLength == size) {
      final buffer = Uint8List(size);
      var received = 0;
      await for (final part in request) {
        if (received + part.length > size) {
          throw const FormatException('Oversized disk write');
        }
        buffer.setRange(received, received + part.length, part);
        received += part.length;
      }
      if (received != size) {
        throw const FormatException('Incomplete disk write');
      }
      await _image.setPosition(offset);
      await _image.writeFrom(buffer);
      reply.statusCode = HttpStatus.noContent;
    } else {
      reply.statusCode = HttpStatus.badRequest;
    }
  }

  Future<void> close() async {
    try {
      await _image.close();
    } finally {
      try {
        await _lock.close();
      } finally {
        _open.remove(_path);
      }
    }
  }
}
