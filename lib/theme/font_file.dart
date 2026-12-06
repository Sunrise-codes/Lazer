import 'dart:typed_data';

/// Checks the sfnt signature and bounds of the OpenType table directory.
void validateFontFile(Uint8List bytes) {
  const invalid = FormatException('请选择有效的 OTF 或 TTF 字体文件');
  if (bytes.length < 12) throw invalid;
  final data = ByteData.sublistView(bytes);
  final signature = data.getUint32(0);
  if (signature != 0x00010000 &&
      signature != 0x4F54544F &&
      signature != 0x74727565) {
    throw invalid;
  }
  final tables = data.getUint16(4);
  if (tables == 0 || bytes.length < 12 + tables * 16) throw invalid;
  for (var index = 0; index < tables; index++) {
    final offset = data.getUint32(12 + index * 16 + 8);
    final length = data.getUint32(12 + index * 16 + 12);
    if (offset + length > bytes.length) throw invalid;
  }
}
