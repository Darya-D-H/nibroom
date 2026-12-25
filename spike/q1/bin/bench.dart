import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:q1_spike/board.dart';

/// dart compile exe bin/bench.dart, then run it with a library name.
Future<void> main(List<String> args) async {
  await loadLibrary(args.first);
  final make = libraries[args.first]!;
  final r = Random(1);
  List<num> points() => [for (var i = 0; i < 200; i++) (r.nextDouble() * 20000).round() / 10];
  void stroke(Board b, String id) =>
      b.tx(() => b..put(id, {'type': 'stroke', 'color': 255, 'points': points()})..order(0, id));

  String ms(void Function() f, {int runs = 5}) {
    final t = <int>[];
    for (var i = 0; i < runs; i++) {
      final w = Stopwatch()..start();
      f();
      t.add(w.elapsedMicroseconds);
    }
    t.sort();
    return '${(t[runs ~/ 2] / 1000).toStringAsFixed(1)} ms median, ${(t.last / 1000).toStringAsFixed(1)} ms slowest';
  }

  for (final n in [1000, 10000]) {
    final a = make(1);
    final build = Stopwatch()..start();
    for (var i = 0; i < n; i++) {
      if (build.elapsed.inSeconds > 60) {
        print('$n elements: gave up building after 60 s at $i elements');
        exit(1);
      }
      stroke(a, 's$i');
    }
    print('$n elements, built one at a time in ${build.elapsedMilliseconds} ms');
    late Uint8List full;
    print('  encode everything: ${ms(() => full = a.diff())}, ${(full.length / 1024).round()} KB');
    print('  new peer applies it: ${ms(() => make(2).apply(full))}');
    final behind = [for (var i = 0; i < 5; i++) make(3 + i)..apply(full)];
    final seen = a.sv();
    for (var i = 0; i < 100; i++) {
      stroke(a, 'late$i');
    }
    var k = 0;
    print('  peer missing 100 elements: ${ms(() => behind[k++].apply(a.diff(seen)))}');
    final before = a.sv();
    final list = Board.pointsAsNestedArray(make, points());
    print('  one stroke: ${a.edit(() => stroke(a, 'x$n')).length} bytes with a plain list, $list as a nested array');
    if (n == 10000) {
      final b = behind.first..apply(a.diff(before));
      final t = <int>[];
      final all = Stopwatch()..start();
      for (var i = 0; i < 1000 && all.elapsed.inSeconds < 60; i++) {
        final w = Stopwatch()..start();
        b.apply(a.edit(() => stroke(a, 'u$i')));
        t.add(w.elapsedMicroseconds);
      }
      t.sort();
      print('  ${t.length} updates, each made and applied: ${(t[t.length ~/ 2] / 1000).toStringAsFixed(1)} ms median, '
          '${(t.last / 1000).toStringAsFixed(1)} ms slowest, ${(t.length * 1000 / all.elapsedMilliseconds).round()} per second');
    }
  }
}
