import 'dart:convert';
import 'dart:typed_data';

enum WasmGrowth { alloc, resultLength }

/// A real MVP module, with no compiler dependency. Normally `call` echoes its
/// input and `result_len` returns the byte count saved in its mutable global.
Uint8List wasmModule({
  WasmGrowth? growth,
  int inputPointer = 256,
  List<int>? output,
  int? outputPointer,
  int? outputLength,
  int minPages = 1,
  int? maxPages = 2,
  int? codeBytes,
  bool wrongAllocType = false,
  bool hostImport = false,
  ({String operation, Map<String, Object?> args})? hostCall,
  bool loop = false,
}) {
  List<int> section(int id, List<int> bytes) => [
    id,
    ..._u(bytes.length),
    ...bytes,
  ];
  List<int> name(String text) => [..._u(text.length), ...ascii.encode(text)];
  List<int> entry(String text, int kind, int index) => [
    ...name(text),
    kind,
    index,
  ];
  var bodyBytes = 0;
  List<int> body(List<int> opcodes, {bool last = false}) {
    final size = opcodes.length + 2;
    bodyBytes += size;
    final padding = last && codeBytes != null ? codeBytes - bodyBytes : 0;
    if (padding < 0) throw ArgumentError.value(codeBytes, 'codeBytes');
    return [
      ..._u(size + padding),
      0,
      ...opcodes,
      if (padding > 0) ..._returnPadding(padding),
      0x0b,
    ];
  }
  List<int> constant(int n) => [0x41, ..._i(n)];
  final grow = [
    ...constant(1),
    0x40,
    0,
  ]; // memory.grow(1) returns previous pages.
  final operation = utf8.encode(hostCall?.operation ?? '');
  final arguments = utf8.encode(jsonEncode(hostCall?.args));
  final data = hostCall == null ? output : [...operation, ...arguments];
  const dataPointer = 16;
  const replyPointer = 4096;
  final first = hostImport || hostCall != null ? 1 : 0;
  return Uint8List.fromList([
    0,
    97,
    115,
    109,
    1,
    0,
    0,
    0,
    ...section(1, [
      hostCall == null ? 3 : 4,
      0x60, 1, 0x7f, 1, 0x7f, // (i32) -> i32
      0x60, 2, 0x7f, 0x7f, 1, 0x7f, // (i32, i32) -> i32
      0x60, 0, 1, 0x7f, // () -> i32
      if (hostCall != null) ...[0x60, 6, ...List.filled(6, 0x7f), 1, 0x7f],
    ]),
    if (hostImport)
      ...section(2, [1, ...name('fixture'), ...name('clock'), 0, 2])
    else if (hostCall != null)
      ...section(2, [1, ...name('lazer'), ...name('host_call'), 0, 3]),
    ...section(3, [3, wrongAllocType ? 1 : 0, 1, 2]),
    ...section(5, [
      1,
      if (maxPages == null) ...[
        0,
        ..._u(minPages),
      ] else ...[
        1,
        ..._u(minPages),
        ..._u(maxPages),
      ],
    ]),
    ...section(6, [1, 0x7f, 1, ...constant(0), 0x0b]),
    ...section(7, [
      4,
      ...entry('memory', 2, 0),
      ...entry('lazer_alloc', 0, first),
      ...entry('lazer_call', 0, first + 1),
      ...entry('lazer_result_len', 0, first + 2),
    ]),
    ...section(10, [
      3,
      ...body(
        growth == WasmGrowth.alloc
            ? [...grow, ...constant(16), 0x74]
            : constant(inputPointer),
      ),
      ...body([
        if (loop) ...[0x03, 0x40, 0x0c, 0, 0x0b], // loop { br 0 }
        0x20, 1, 0x24, 0, // global[0] = input byte length
        if (hostCall != null) ...[
          ...constant(dataPointer), ...constant(operation.length),
          ...constant(dataPointer + operation.length), ...constant(arguments.length),
          ...constant(replyPointer), ...constant(4096),
          0x10, 0, 0x24, 0,
          ...constant(replyPointer),
        ] else if (growth == WasmGrowth.resultLength)
          ...constant(65536)
        else if (outputPointer != null || output != null)
          ...constant(outputPointer ?? 16)
        else ...[
          0x20,
          0,
        ],
      ]),
      ...body(
        growth == WasmGrowth.resultLength
            ? [
                ...grow,
                0x1a,
                ...constant(65536),
                ...constant(55),
                0x3a,
                0,
                0, // Store ASCII '7' on the new page.
                ...constant(1),
              ]
            : outputLength != null || output != null
            ? constant(outputLength ?? output!.length)
            : [0x23, 0],
        last: true,
      ),
    ]),
    if (data != null)
      ...section(11, [
        1,
        0,
        ...constant(dataPointer),
        0x0b,
        ..._u(data.length),
        ...data,
      ]),
  ]);
}

Uint8List _returnPadding(int length) {
  final bytes = Uint8List(length)..[0] = 0x0f;
  const targets = 4096;
  final table = [0x41, 0, 0x41, 0, 0x0e, ..._u(targets)];
  final tableSize = table.length + targets + 1;
  var offset = 1;
  while (offset + tableSize <= length) {
    bytes.setAll(offset, table);
    offset += tableSize;
  }
  bytes.fillRange(offset, length, 0x01);
  return bytes;
}

List<int> _u(int value) {
  final bytes = <int>[];
  do {
    final part = value & 127;
    value >>= 7;
    bytes.add(part | (value != 0 ? 128 : 0));
  } while (value != 0);
  return bytes;
}

List<int> _i(int value) {
  final bytes = <int>[];
  while (true) {
    final part = value & 127;
    // Preserve the sign on dart2js as well as on the Dart VM.
    value = value >= 0 ? value ~/ 128 : -((-value + 127) ~/ 128);
    final done =
        (value == 0 && part & 64 == 0) || (value == -1 && part & 64 != 0);
    bytes.add(part | (done ? 0 : 128));
    if (done) return bytes;
  }
}
