import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZLibDecoder, ZLibEncoder;
import 'package:convert/convert.dart' show hex;
import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

/// The `host.crypto` operations used by both Lua runtimes and the Wasm bridge.
String handlePluginCrypto(Map<String, dynamic> spec) {
  final input = (spec['text'] ?? spec['input']) as String? ?? '';
  switch (spec['operation']) {
    case 'md5':
      return crypto.md5.convert(utf8.encode(input)).toString();
    case 'sha1':
      return crypto.sha1.convert(utf8.encode(input)).toString();
    case 'sha256':
      return crypto.sha256.convert(utf8.encode(input)).toString();
    case 'base64':
      return base64Encode(utf8.encode(input));
    case 'base64_decode':
      return utf8.decode(base64Decode(input));
    case 'hmac':
      final algorithm = switch ((spec['algorithm'] as String?)?.toLowerCase()) {
        'sha1' => crypto.sha1,
        'md5' => crypto.md5,
        _ => crypto.sha256,
      };
      final key = utf8.encode(spec['key'] as String? ?? '');
      return crypto.Hmac(algorithm, key).convert(utf8.encode(input)).toString();
    case 'xor':
      final bytes = spec['encoding'] == 'hex'
          ? hex.decoder.convert(input)
          : base64Decode(input);
      final key = spec['key'] is List
          ? List<int>.from(spec['key'] as List)
          : utf8.encode(spec['key'] as String? ?? '');
      if (key.isEmpty) return input;
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] ^= key[i % key.length];
      }
      return switch (spec['outputEncoding']) {
        'hex' => hex.encode(bytes),
        'utf8' => utf8.decode(bytes, allowMalformed: true),
        _ => base64Encode(bytes),
      };
    case 'aes':
      return _aes(spec, input);
    case 'zlib_deflate':
      try {
        final bytes = _decode(input, spec['inputEncoding'] ?? 'utf8');
        return _encode(
          const ZLibEncoder().encodeBytes(bytes),
          _binaryEncoding(spec['outputEncoding']),
        );
      } on Exception {
        return '';
      }
    case 'zlib_inflate':
      try {
        final bytes = _decode(input, _binaryEncoding(spec['inputEncoding']));
        return _encode(
          const ZLibDecoder().decodeBytes(bytes, verify: true),
          spec['outputEncoding'] ?? 'utf8',
          allowMalformed: true,
        );
      } on Exception {
        return '';
      }
    case 'krc_decode':
      try {
        final raw = base64Decode(input);
        if (raw.length <= 4) return '';
        const mask = [
          64,
          71,
          97,
          119,
          94,
          50,
          116,
          71,
          81,
          54,
          49,
          45,
          206,
          210,
          110,
          105,
        ];
        final payload = Uint8List.sublistView(raw, 4);
        for (var i = 0; i < payload.length; i++) {
          payload[i] ^= mask[i % mask.length];
        }
        return utf8.decode(
          const ZLibDecoder().decodeBytes(payload, verify: true),
          allowMalformed: true,
        );
      } on Exception {
        return '';
      }
    case 'rsa_modpow':
      final modulus = BigInt.parse(spec['modulus'] as String, radix: 16);
      final text = spec['reverse'] == true
          ? input.split('').reversed.join()
          : input;
      final digits = spec['inputEncoding'] == 'utf8'
          ? hex.encode(utf8.encode(text))
          : text;
      return BigInt.parse(digits, radix: 16)
          .modPow(BigInt.from(spec['exponent'] as int? ?? 65537), modulus)
          .toRadixString(16)
          .padLeft(spec['width'] as int? ?? 256, '0');
    default:
      throw const FormatException('Unknown crypto operation');
  }
}

String _binaryEncoding(Object? encoding) => switch (encoding) {
  null || 'base64' => 'base64',
  'hex' => 'hex',
  _ => throw const FormatException('Expected base64 or hex'),
};

Uint8List _decode(String value, Object? encoding) => switch (encoding) {
  'utf8' => utf8.encode(value),
  'base64' => base64Decode(value),
  'hex' => hex.decoder.convert(value),
  _ => throw const FormatException('Unknown byte encoding'),
};

String _encode(
  Uint8List bytes,
  Object? encoding, {
  bool allowMalformed = false,
}) => switch (encoding) {
  'utf8' => utf8.decode(bytes, allowMalformed: allowMalformed),
  'base64' => base64Encode(bytes),
  'hex' => hex.encode(bytes),
  _ => throw const FormatException('Unknown byte encoding'),
};

String _aes(Map<String, dynamic> spec, String input) {
  final key = _decode(spec['key'] as String, spec['keyEncoding'] ?? 'utf8');
  if (key.length != 16 && key.length != 24 && key.length != 32) {
    throw const FormatException('AES keys must be 16, 24 or 32 bytes');
  }
  final keyParameter = pc.KeyParameter(key);
  final pc.BlockCipher mode;
  final pc.CipherParameters parameters;
  switch ((spec['mode'] as String? ?? 'ecb').toLowerCase()) {
    case 'ecb':
      mode = pc.ECBBlockCipher(pc.AESEngine());
      parameters = keyParameter;
    case 'cbc':
      final iv = _decode(spec['iv'] as String, spec['ivEncoding'] ?? 'utf8');
      if (iv.length != 16) {
        throw const FormatException('AES-CBC requires a 16-byte IV');
      }
      mode = pc.CBCBlockCipher(pc.AESEngine());
      parameters = pc.ParametersWithIV(keyParameter, iv);
    default:
      throw const FormatException('Unknown AES mode');
  }
  final encrypt = spec['decrypt'] != true;
  final plainEncoding = spec['plainEncoding'] ?? 'utf8';
  final cipherEncoding = _binaryEncoding(spec['encoding']);
  final bytes = _decode(input, encrypt ? plainEncoding : cipherEncoding);
  final cipher = pc.PaddedBlockCipherImpl(pc.PKCS7Padding(), mode)
    ..init(encrypt, pc.PaddedBlockCipherParameters(parameters, null));
  if (bytes.isEmpty) {
    if (!encrypt) throw const FormatException('Empty AES ciphertext');
    // An empty plaintext still encrypts to one complete block of padding.
    final block = Uint8List(cipher.blockSize);
    cipher.doFinal(bytes, 0, block, 0);
    return _encode(block, cipherEncoding);
  }
  return _encode(
    cipher.process(bytes),
    encrypt ? cipherEncoding : plainEncoding,
  );
}
