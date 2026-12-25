import 'dart:convert';
import 'dart:io';
import 'package:q1_spike/board.dart';

/// dart run bin/values.dart LIBRARY: exchanges single values with official Yjs.
Future<void> main(List<String> args) async {
  await loadLibrary(args.first);
  final make = libraries[args.first]!;
  Directory('build').createSync();
  const values = <String, Object?>{
    'int': 7, 'neg': -2, 'half': 1.5, 'tenth': 0.1, 'big': 4294967296, 'text': 'é🙂', 'bool': true,
    'nil': null, 'ints': [1, 2], 'mixed': [1, 1.5, -2], 'object': {'a': 1.5},
  };
  final out = <String, Object?>{};
  values.forEach((k, v) {
    try {
      final b = make(1)..rawSet('v', v);
      out[k] = {'json': jsonEncode(v), 'update': base64Encode(b.diff())};
    } catch (e) {
      print('dart can\'t store $k: ${'$e'.split('\n').first}');
    }
  });
  File('build/values-dart.json').writeAsStringSync(jsonEncode(out));
  stdout.write(Process.runSync('node', ['js/values.mjs', 'build'], stdoutEncoding: utf8).stdout);
  final js = jsonDecode(File('build/values-js.json').readAsStringSync()) as Map;
  js.forEach((k, v) {
    String got;
    try {
      got = jsonEncode((make(2)..apply(base64Decode(v['update'] as String))).rawGet('v'));
    } catch (e) {
      got = 'THROWS ${'$e'.split('\n').first}';
    }
    print('Yjs to dart  ${'$k'.padRight(8)} ${got == v['json'] ? 'ok' : 'WRONG $got, sent ${v['json']}'}');
  });
}
