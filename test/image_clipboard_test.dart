import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:imclipboard/src/platform_interface.dart';
import 'package:lazer_nextgen/utils/image_clipboard.dart';

void main() {
  late ImClipboardPlatform previous;

  setUp(() {
    previous = ImClipboardPlatform.instance;
  });

  tearDown(() {
    ImClipboardPlatform.instance = previous;
  });

  test('reports unsupported platforms without writing bytes', () async {
    final fake = _FakeClipboard(supported: false);
    ImClipboardPlatform.instance = fake;

    final result = await copyGeneratedPngToClipboard(
      Uint8List.fromList(const [1, 2, 3]),
    );

    expect(result, ImageClipboardWriteResult.unsupported);
    expect(fake.writtenBytes, isNull);
  });

  test('writes generated PNG bytes with the Lazer token', () async {
    final fake = _FakeClipboard(supported: true);
    ImClipboardPlatform.instance = fake;
    final bytes = Uint8List.fromList(const [1, 2, 3]);

    final result = await copyGeneratedPngToClipboard(bytes);

    expect(result, ImageClipboardWriteResult.copied);
    expect(fake.writtenBytes, same(bytes));
    expect(fake.writtenToken, 'lazer-generated-image');
  });
}

final class _FakeClipboard extends ImClipboardPlatform {
  _FakeClipboard({required this.supported});

  final bool supported;
  Uint8List? writtenBytes;
  String? writtenToken;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<ClipboardReadResult<ClipboardImageInfo>> readImageInfo() async =>
      const ClipboardReadResult.unsupported();

  @override
  Future<ClipboardReadResult<ClipboardImage>> readImage() async =>
      const ClipboardReadResult.unsupported();

  @override
  Future<ClipboardReadResult<List<String>>> readFiles() async =>
      const ClipboardReadResult.unsupported();

  @override
  Future<bool> writeImage(Uint8List pngBytes, {String? token}) async {
    writtenBytes = pngBytes;
    writtenToken = token;
    return supported;
  }

  @override
  Future<bool> writeGeneratedPng(Uint8List pngBytes, {String? token}) async {
    writtenBytes = pngBytes;
    writtenToken = token;
    return supported;
  }
}
