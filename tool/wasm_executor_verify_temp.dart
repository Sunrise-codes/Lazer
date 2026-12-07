import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../test/support/wasm_module.dart';
import 'package:lazer_nextgen/plugins/wasm/wasm_executor.dart';

const budget = Duration(seconds: 20);

void require(bool ok, String why) {
  if (!ok) throw StateError(why);
}

Future<void> throwsAs<T>(Future<dynamic> f) async {
  try {
    await f;
  } catch (error) {
    if (error is T) return;
    rethrow;
  }
  throw StateError('Expected $T');
}

Uint8List request(String operation, [Map<String, Object?> args = const {}]) =>
    utf8.encode(jsonEncode({'operation': operation, 'args': args}));

Future<void> main(List<String> args) async {
  final host = args.isNotEmpty ? Uri.parse(args.first) : Uri.base;
  final report = <String>[];
  Future<Uint8List> get(String name) async =>
      (await http.get(host.resolve('/nested/lazer/$name.wasm'))).bodyBytes;
  try {
    final catalog = await get('main');
    final padded = Uint8List(catalog.length + 9)..setAll(3, catalog);
    final sample = WasmExecutor();
    final clock = Stopwatch()..start();
    await sample.start(
      Uint8List.sublistView(padded, 3, 3 + catalog.length),
      budget,
    );
    report.add('catalog compiled ${clock.elapsedMilliseconds}ms');
    final describe = jsonDecode(
      utf8.decode(await sample.call(request('describe'), budget)),
    );
    require(describe['providers'].first['id'] == 'wasmdemo', 'describe');
    Uint8List? saved;
    for (final (query, title) in [
      ('harbor', 'Harbor Lights'),
      ('orbit', 'Quiet Orbit'),
    ]) {
      final input = request('search', {'query': query});
      final backing = Uint8List(input.length + 17)..setAll(9, input);
      final result = await sample.call(
        Uint8List.sublistView(backing, 9, 9 + input.length),
        budget,
      );
      final song = jsonDecode(utf8.decode(result))['songs'].single;
      require(song['title'] == title, 'expected $title: $song');
      require(
        backing.length == input.length + 17 && backing.first == 0,
        'caller buffer detached',
      );
      saved ??= result;
    }
    require(utf8.decode(saved!).contains('Harbor Lights'), 'result alias');
    require(
      utf8.decode(await sample.call(request('session'), budget)) == 'null',
      'session',
    );
    final stream = jsonDecode(
      utf8.decode(
        await sample.call(request('stream', {'id': 'orbit'}), budget),
      ),
    );
    require(stream['url'].startsWith('data:audio/wav;base64,'), 'stream');
    sample.close();
    await sample.settled.timeout(budget);
    report.add(
      'real Zig catalog describe/search/search/stream/null, views and owned copies',
    );

    final grow = WasmExecutor();
    await grow.start(await get('grow'), budget);
    require(
      utf8.decode(await grow.call(utf8.encode('1'), budget)) == '2',
      'stale memory view',
    );
    grow.close();
    await grow.settled.timeout(budget);
    report.add('Clang C memory.grow in alloc and result_len');

    for (final bad in [
      wasmModule(outputPointer: -1),
      wasmModule(outputLength: 0),
      wasmModule(output: [255]),
      wasmModule(outputPointer: 65536),
    ]) {
      final engine = WasmExecutor();
      await engine.start(bad, budget);
      await throwsAs<FormatException>(engine.call(utf8.encode('1'), budget));
      await engine.settled.timeout(budget);
    }
    final invalid = WasmExecutor();
    await throwsAs<FormatException>(
      invalid.start(wasmModule(maxPages: null), budget),
    );
    await invalid.settled.timeout(budget);
    report.add(
      'negative pointer, empty length, invalid UTF-8, OOB, no declared max rejected',
    );

    final cancelled = WasmExecutor();
    final starting = cancelled.start(catalog, budget);
    cancelled.close();
    cancelled.close();
    await throwsAs<StateError>(starting);
    await cancelled.settled.timeout(budget);
    final loop = WasmExecutor();
    await loop.start(wasmModule(loop: true), budget);
    var ticks = 0;
    final timer = Timer.periodic(
      const Duration(milliseconds: 8),
      (_) => ticks++,
    );
    try {
      final work = loop.call(
        utf8.encode('1'),
        const Duration(milliseconds: 160),
      );
      await throwsAs<StateError>(loop.call(utf8.encode('2'), budget));
      await throwsAs<TimeoutException>(work);
      await loop.settled.timeout(const Duration(seconds: 5));
      require(ticks > 0, 'event loop became unresponsive');
      await throwsAs<StateError>(loop.call(utf8.encode('3'), budget));
      report.add(
        'closed while starting; overlap rejected; busy guest terminated; heartbeat ticks=$ticks',
      );
    } finally {
      timer.cancel();
      loop.close();
    }
    await http.post(host.resolve('/done'), body: 'PASS ${report.join('; ')}');
  } catch (error, stack) {
    await http.post(
      host.resolve('/done'),
      body: 'FAIL $report: $error\n$stack',
    );
    rethrow;
  }
}
