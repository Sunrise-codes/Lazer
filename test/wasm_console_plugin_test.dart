import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_manager.dart';
import 'package:lazer_nextgen/plugins/plugin_package.dart';
import 'package:lazer_nextgen/plugins/wasm_console.dart';

class _Http extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'shipped Linux plugin imports, restores, and serves an isolated embedded console until closed',
    () async {
      final temp = await Directory.systemTemp.createTemp('lazer-console-');
      final directory = Directory('${temp.path}/plugins');
      var manager = PluginManager(rootDirectory: directory);
      addTearDown(() async {
        manager.dispose();
        await manager.shutdownSettled;
        await temp.delete(recursive: true);
      });

      final zip = await File(
        'examples/wasm/lazer.linux-1.0.0.zip',
      ).readAsBytes();
      final plugin = await manager.importZip(zip);
      expect(plugin.console?.cpus, 1);
      expect(plugin.console?.memoryMiB, 512);
      expect(manager.gateways, isEmpty);
      final files = decodePluginPackage(zip).files;
      final image = files[plugin.manifest.consoleImage]!;
      final bad = Archive();
      for (final entry in files.entries) {
        final content = entry.key == plugin.manifest.consoleImage
            ? [0, 1, 2]
            : entry.value;
        bad.addFile(ArchiveFile(entry.key, content.length, content));
      }
      await expectLater(
        manager.importZip(Uint8List.fromList(ZipEncoder().encode(bad))),
        throwsFormatException,
      );
      expect(manager.plugins.single.runtime, isNotNull);
      await manager.setEnabled(plugin.manifest.id, false);
      await expectLater(manager.openConsole(plugin, 'en'), throwsStateError);
      manager.dispose();
      await manager.shutdownSettled;
      manager = PluginManager(rootDirectory: directory);
      await manager.restore();
      final restored = manager.plugins.single;
      expect(restored.enabled, false);
      await manager.setEnabled(restored.manifest.id, true);

      final session = await manager.openConsole(restored, 'en');
      addTearDown(session.close!);
      final link = session.uri;
      expect(link.host, '127.0.0.1');
      expect(Uri.splitQueryString(link.fragment)['memoryMiB'], '512');
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        try {
          final bad = await (await client.getUrl(
            link.replace(path: '/wrong'),
          )).close();
          expect(bad.statusCode, 404);
          await bad.drain<void>();
          final response = await (await client.getUrl(link)).close();
          expect(
            response.headers.value('cross-origin-opener-policy'),
            'same-origin',
          );
          expect(
            response.headers.value('cross-origin-embedder-policy'),
            'require-corp',
          );
          final html = await utf8.decodeStream(response);
          const marker =
              '<script id="machine-image" type="application/octet-stream">';
          final start = html.indexOf(marker);
          expect(start, greaterThanOrEqualTo(0));
          final end = html.indexOf('</script>', start + marker.length);
          validateConsoleImage(
            base64Decode(html.substring(start + marker.length, end)),
          );
          expect(image.length, greaterThan(2 * 1024 * 1024));
          await session.close!();
          await expectLater(
            Socket.connect(link.host, link.port),
            throwsA(isA<SocketException>()),
          );
        } finally {
          client.close(force: true);
        }
      }, _Http());
    },
  );

  test(
    'shipped Alpine root disk survives reimport and rejects overlapping sessions',
    () async {
      final temp = await Directory.systemTemp.createTemp('lazer-alpine-');
      final manager = PluginManager(
        rootDirectory: Directory('${temp.path}/plugins'),
      );
      WasmConsoleSession? current;
      addTearDown(() async {
        await current?.close?.call();
        manager.dispose();
        await manager.shutdownSettled;
        await temp.delete(recursive: true);
      });
      final zip = await File(
        'examples/wasm/lazer.linux-1.1.0.zip',
      ).readAsBytes();
      final plugin = await manager.importZip(zip);
      expect(plugin.console?.diskSha256, plugin.manifest.consoleDiskSha256);
      final bad = Archive();
      for (final entry in decodePluginPackage(zip).files.entries) {
        final data = entry.key == plugin.manifest.consoleDisk
            ? [0, 1, 2]
            : entry.value;
        bad.addFile(ArchiveFile(entry.key, data.length, data));
      }
      await expectLater(
        manager.importZip(Uint8List.fromList(ZipEncoder().encode(bad))),
        throwsFormatException,
      );
      current = await manager.openConsole(plugin, 'en');
      await expectLater(manager.openConsole(plugin, 'en'), throwsStateError);
      await HttpOverrides.runWithHttpOverrides(() async {
        final http = HttpClient()..findProxy = (_) => 'DIRECT';
        Future<HttpClientResponse> block(
          String method,
          String query, [
          List<int>? data,
        ]) async {
          final uri = current!.uri;
          final request = await http.openUrl(
            method,
            uri.replace(path: '${uri.path}/disk', query: query, fragment: ''),
          );
          request.headers.set('X-Lazer-Disk', '1');
          if (data != null) {
            request.contentLength = data.length;
            request.add(data);
          }
          return request.close();
        }

        try {
          final header = await block('GET', 'offset=1024&length=512');
          expect(header.statusCode, 200);
          expect(
            (await consolidateHttpClientResponseBytes(header)).sublist(56, 58),
            [0x53, 0xef],
          );
          final invalid = await block(
            'GET',
            'offset=$consoleDiskCapacity&length=512',
          );
          expect(invalid.statusCode, 400);
          await invalid.drain<void>();
          final pattern = List<int>.generate(512, (i) => i % 251);
          final sector = 'offset=${consoleDiskCapacity - 512}&length=512';
          final write = await block('PUT', sector, pattern);
          expect(write.statusCode, 204);
          await write.drain<void>();
          final flush = await block('POST', 'flush');
          expect(flush.statusCode, 204);
          await flush.drain<void>();
          await current!.close!.call();
          final updated = await manager.importZip(zip);
          current = await manager.openConsole(updated, 'en');
          final read = await block('GET', sector);
          expect(await consolidateHttpClientResponseBytes(read), pattern);
        } finally {
          http.close(force: true);
        }
      }, _Http());
    },
  );
}
