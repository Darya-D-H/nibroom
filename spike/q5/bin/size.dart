// size <strokes> <points> [deleted]: sizes, times and memory of one board.
// dart build cli -t bin/size.dart -o build/size, then run it.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q5_spike/board.dart';

final r = Random(1);

/// A smooth curve, like handwriting.
void stroke(Board b, int points) {
  var x = 0.0, y = 0.0, a = r.nextDouble() * 6;
  final xy = <num>[], pressure = Uint8List(points);
  for (var i = 0; i < points; i++) {
    a += (r.nextDouble() - .5) * .6;
    xy
      ..add(x += cos(a) * 3)
      ..add(y += sin(a) * 3);
    pressure[i] = 128 + (sin(i / 9) * 60).round() + r.nextInt(6);
  }
  b.create('stroke', {
    'points': pack(xy),
    'pressure': pressure,
    'pos': [r.nextDouble() * 9999, r.nextDouble() * 9999],
    'color': 0xff112233,
    'width': 2.5,
  });
}

String mb(int n) => '${(n / 1e6).toStringAsFixed(1)} MB';
String ms(void Function() f, [int runs = 3]) {
  final t = <int>[];
  for (var i = 0; i < runs; i++) {
    final w = Stopwatch()..start();
    f();
    t.add(w.elapsedMicroseconds);
  }
  t.sort();
  return '${(t[runs ~/ 2] / 1000).round()} ms (slowest ${(t.last / 1000).round()})';
}

void main(List<String> args) {
  final [n, points, ...rest] = args.map(int.parse).toList();
  if (n == 0) {
    // Only opens a saved board, to see the memory it needs.
    final before = ProcessInfo.currentRss;
    final b = Board(2)..apply(File('build/board.bin').readAsBytesSync());
    final open = ProcessInfo.currentRss - before;
    b.visible();
    print(
      '  memory: ${mb(open)} after opening, ${mb(ProcessInfo.currentRss - before)} after reading all',
    );
    exit(0);
  }
  final a = Board(1);
  for (var i = 0; i < n; i++) {
    stroke(a, points);
  }
  if (rest.isNotEmpty) {
    a.elements.keys.take(rest.single).forEach(a.delete);
  }
  late Uint8List all, snapshot;
  print('$n strokes of $points points, ${rest.firstOrNull ?? 0} deleted');
  print('  export updates ${ms(() => all = a.updates())}, ${mb(all.length)}');
  print(
    '  export snapshot ${ms(() => snapshot = a.doc.exportSnapshot())}, ${mb(snapshot.length)}',
  );
  print('  without history ${mb(a.doc.export(ExportMode.stateOnly()).length)}');
  print(
    '  apply updates ${ms(() => Board(2).apply(all))}, snapshot ${ms(() => Board(2).apply(snapshot))}',
  );
  print('  read and check every element ${ms(a.visible)}');
  late String json;
  print(
    '  export JSON ${ms(() => json = jsonEncode(a.exportJson()), 1)}, ${mb(json.length)}',
  );
  final late_ = [for (var i = 0; i < 3; i++) Board(3 + i)..apply(all)];
  final since = a.version;
  for (var i = 0; i < 100; i++) {
    stroke(a, points);
  }
  late Uint8List diff;
  print(
    '  difference for a member missing 100: ${ms(() => diff = a.updates(since))}, ${(diff.length / 1000).round()} KB',
  );
  var k = 0;
  print('  applying it ${ms(() => late_[k++].apply(diff))}');
  File('build/board.bin').writeAsBytesSync(all);
}
