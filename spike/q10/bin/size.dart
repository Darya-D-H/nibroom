// Times and sizes: dart build cli -t bin/size.dart -o build/size, then
// size.exe <elements> <points per stroke>
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:q10_spike/files.dart';
import 'package:q10_spike/store.dart';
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

/// Where the time goes, in a new process.
Future<void> parts(String path) async {
  final t = Stopwatch()..start();
  int lap() {
    final ms = t.elapsedMilliseconds;
    t.reset();
    return ms;
  }

  final s = await Store.open(path);
  final open = lap();
  final snapshot = join(
    (await s.db.rawQuery(
      'SELECT data FROM snapshots WHERE number = '
      '(SELECT MAX(number) FROM snapshots) ORDER BY part',
    )).map((r) => r['data']),
  );
  final readBase = lap();
  final b = Board(1)..apply(snapshot);
  final importBase = lap();
  final rows = await s.db.rawQuery(
    'SELECT data FROM updates WHERE seq > (SELECT MAX(upto) FROM snapshots) '
    'ORDER BY seq, part',
  );
  final readTail = lap();
  for (final r in rows) {
    b.apply(r['data']! as Uint8List);
  }
  final importTail = lap();
  b.visible();
  final read = lap();
  final data = b.updates();
  final export = lap();
  await s.db.transaction((t) async {
    for (final (i, d) in split(data).indexed) {
      await t.insert('snapshots', {
        'board_id': (await t.query('boards')).single['board_id'],
        'number': 1000000,
        'part': i,
        'upto': 0,
        'data': d,
      });
    }
  });
  print(
    '  open $open, read snapshot $readBase, import $importBase, '
    'read ${rows.length} rows $readTail, import $importTail, '
    'read elements $read; export $export, write ${lap()} ms',
  );
  await s.db.delete('snapshots', where: 'number = 1000000');
  await s.close();
  exit(0);
}

Future<void> main(List<String> args) async {
  if (args.length == 1) return parts(args[0]);
  final n = int.parse(args[0]), points = int.parse(args[1]);
  final dir = Directory.systemTemp.createTempSync('q10size');
  final path = '${dir.path}/boards.db';
  Future<T> timed<T>(String what, Future<T> Function() f) async {
    final t = Stopwatch()..start();
    final v = await f();
    print('$what: ${t.elapsedMilliseconds} ms');
    return v;
  }

  var s = await Store.open(path);
  var b = await s.create();
  var compactions = 0, slowest = 0;
  final all = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    stroke(b.board, points);
    await b.save();
    if (b.wantsCompaction) {
      final t = Stopwatch()..start();
      await b.compact();
      slowest = max(slowest, t.elapsedMilliseconds);
      compactions++;
    }
  }
  print(
    '$n strokes, each saved: ${all.elapsedMilliseconds} ms, '
    '$compactions compactions, slowest $slowest ms, board ${mb(b.bytes)}',
  );
  final state = b.board.state();
  await s.close();
  final files = dir.listSync().whereType<File>();
  print('database: ${mb(files.fold(0, (a, f) => a + f.lengthSync()))}');

  for (var i = 0; i < 3; i++) {
    stdout.write(
      (await Process.run(Platform.resolvedExecutable, [path])).stdout,
    );
  }
  s = await Store.open(path);
  b = await timed('load', () => s.load(b.id));
  print('same board: ${b.board.state() == state}, message: ${b.message}');
  await b.drawn();
  await timed('gap check', b.gaps);

  final file = '${dir.path}/b.nibroom';
  await timed('export .nibroom', () async => exportNibroom(b, file));
  print('.nibroom: ${mb(File(file).lengthSync())}');
  await timed('read .nibroom', () async => readNibroom(file));

  for (final (i, e) in b.board.visible().indexed) {
    if (i.isEven) b.board.delete(e.id);
  }
  await b.save();
  print('half deleted, all history: ${mb(b.board.updates().length)}');
  final c = (await timed('save a copy', b.saveCopy)).board;
  print('copy: ${mb(c.bytes)}, ${c.board.visible().length} elements');
  await s.close();
  dir.deleteSync(recursive: true);
  exit(0);
}
