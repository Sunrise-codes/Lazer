import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lazer_nextgen/plugins/plugin_host_bridge.dart';
import 'package:lazer_nextgen/plugins/plugin_manifest.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LuaPluginHostBridge bridge;
  setUpAll(() async {
    bridge = LuaPluginHostBridge(
      manifest: PluginManifest.fromJson({
        'id': 'fixture.crypto',
        'name': 'Crypto fixture',
        'version': '1.0.0',
        'apiVersion': 1,
        'runtime': 'wasm',
        'type': 'other',
        'entry': 'main.wasm',
      }),
      resources: const {},
      dataDirectory: '',
    );
    await bridge.start();
  });
  tearDownAll(() => bridge.shutdown());

  // Wasm's JSON bridge forwards to the installed Lua host.crypto function.
  Future<String> call(Map<String, Object> request) async {
    final response = await bridge.call(
      'crypto',
      utf8.encode(jsonEncode(request)),
    );
    final reply = jsonDecode(utf8.decode(response)) as Map;
    expect(reply['ok'], isTrue, reason: reply['error'].toString());
    return reply['value'] as String;
  }

  test('AES-CBC uses the supplied key, IV, and PKCS7 padding', () async {
    // First block of NIST SP 800-38A F.2.1, plus the encrypted PKCS7 block.
    const options = {
      'operation': 'aes',
      'mode': 'cbc',
      'key': '2b7e151628aed2a6abf7158809cf4f3c',
      'keyEncoding': 'hex',
      'iv': 'AAECAwQFBgcICQoLDA0ODw==',
      'ivEncoding': 'base64',
      'plainEncoding': 'hex',
      'encoding': 'hex',
    };
    const plain = '6bc1bee22e409f96e93d7e117393172a';
    const encrypted =
        '7649abac8119b246cee98e9b12e9197d8964e0b149c10b7b682e6e39aaeb731c';
    expect(await call({...options, 'input': plain}), encrypted);
    expect(
      await call({...options, 'input': encrypted, 'decrypt': true}),
      plain,
    );
  });

  test(
    'AES supports empty plaintext and existing text and Base64 calls',
    () async {
      const empty = {
        'operation': 'aes',
        'key': '2b7e151628aed2a6abf7158809cf4f3c',
        'keyEncoding': 'hex',
        'encoding': 'hex',
      };
      const padding = 'a254be88e037ddd9d79fb6411c3f9df8';
      expect(await call({...empty, 'text': ''}), padding);
      expect(await call({...empty, 'decrypt': true, 'text': padding}), '');
      const aes = {'operation': 'aes', 'key': '0123456789abcdef'};
      final cipher = await call({...aes, 'text': '音乐'});
      expect(await call({...aes, 'decrypt': true, 'text': cipher}), '音乐');
      const binary = {...aes, 'plainEncoding': 'base64'};
      final encrypted = await call({...binary, 'text': 'AP+AAMMo'});
      expect(
        await call({...binary, 'decrypt': true, 'text': encrypted}),
        'AP+AAMMo',
      );
    },
  );

  test(
    'zlib preserves binary input and decodes independently produced data',
    () async {
      const raw = '00ff8000c328';
      const compressed = '789c63f8dfc07058030008af026b';
      const hexOptions = {'inputEncoding': 'hex', 'outputEncoding': 'hex'};
      expect(
        await call({
          'operation': 'zlib_inflate',
          'input': compressed,
          ...hexOptions,
        }),
        raw,
      );
      final packed = await call({
        'operation': 'zlib_deflate',
        'input': 'AP+AAMMo',
        'inputEncoding': 'base64',
      });
      expect(
        await call({
          'operation': 'zlib_inflate',
          'input': packed,
          'outputEncoding': 'hex',
        }),
        raw,
      );
      final hexPacked = await call({
        'operation': 'zlib_deflate',
        'input': raw,
        ...hexOptions,
      });
      expect(
        await call({
          'operation': 'zlib_inflate',
          'input': hexPacked,
          'inputEncoding': 'hex',
          'outputEncoding': 'base64',
        }),
        'AP+AAMMo',
      );
    },
  );

  test('zlib retains its text defaults and rejects damaged streams', () async {
    const value = '歌詞 🎵';
    final packed = await call({'operation': 'zlib_deflate', 'text': value});
    expect(await call({'operation': 'zlib_inflate', 'text': packed}), value);
    expect(
      await call({'operation': 'zlib_inflate', 'text': 'not base64!'}),
      '',
    );
    expect(
      await call({
        'operation': 'zlib_inflate',
        'input': '789c63f8dfc07058030008af026c',
        'inputEncoding': 'hex',
      }),
      '',
    );
  });
}
