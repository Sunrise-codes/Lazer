@TestOn('browser')
library;

// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lazer_nextgen/local/local_library_web.dart';

void main() {
  final store = LocalBlobStore.instance;
  setUp(store.clear);
  tearDown(store.clear);

  test(
    'imports persist the file and resolve playback from IndexedDB',
    () async {
      final file = html.File(['first'], 'example.mp3', {'type': 'audio/mpeg'});
      await store.put('track', file);
      final db = await html.window.indexedDB!.open('lazer.local');
      addTearDown(db.close);
      final row =
          await db
                  .transaction('tracks', 'readonly')
                  .objectStore('tracks')
                  .getObject('track')
              as Map;
      expect(row['file'], isA<html.Blob>());
      expect(row.containsKey('bytes'), isFalse);

      // Change the persisted file before the first lookup. A retained import
      // buffer would play the previous version here.
      final write = db.transaction('tracks', 'readwrite');
      await write.objectStore('tracks').put({
        'id': 'track',
        'file': html.Blob(['second']),
      });
      await write.completed;
      final urls = await Future.wait([store.url('track'), store.url('track')]);
      expect(urls.first, urls.last);
      expect(await http.readBytes(Uri.parse(urls.first!)), 'second'.codeUnits);
    },
  );

  test(
    'old byte records, replacement and removal use the same track ID',
    () async {
      final db = await html.window.indexedDB!.open('lazer.local');
      addTearDown(db.close);
      final write = db.transaction('tracks', 'readwrite');
      await write.objectStore('tracks').put({
        'id': 'track',
        'bytes': Uint8List.fromList([1, 2, 3]),
      });
      await write.completed;
      final first = (await store.url('track'))!;
      expect(await http.readBytes(Uri.parse(first)), [1, 2, 3]);

      final put = store.put('track', html.Blob(['new']));
      final lookup = store.url('track');
      await put;
      final replacement = (await lookup)!;
      expect(replacement, isNot(first));
      expect(await http.readBytes(Uri.parse(replacement)), 'new'.codeUnits);
      await expectLater(
        http.readBytes(Uri.parse(first)),
        throwsA(isA<http.ClientException>()),
      );
      final removing = store.remove('track');
      final missing = store.url('track');
      await removing;
      expect(await missing, isNull);
      await expectLater(
        http.readBytes(Uri.parse(replacement)),
        throwsA(isA<http.ClientException>()),
      );
    },
  );
}
