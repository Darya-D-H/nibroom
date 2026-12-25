// Edits, saves, and compacts until it is killed. Prints what it has saved.
import 'dart:io';
import 'dart:math';

import 'package:q10_spike/store.dart';
import 'package:q5_spike/board.dart';

Future<void> main(List<String> args) async {
  final s = await Store.open(args[0], limits: const Limits(minTail: 20000));
  final id = (await s.db.query('boards')).single['board_id'];
  await s.db.rawUpdate('UPDATE boards SET opening = 0');
  final b = await s.load(id as dynamic);
  await b.drawn();
  final r = Random();
  var n = int.parse(args[1]);
  while (true) {
    final last = n + 1 + r.nextInt(5);
    while (n < last) {
      b.board.create('stroke', {
        'points': pack([for (var i = 0; i < 100; i++) r.nextDouble()]),
      }, id: 'e${n++}');
    }
    await b.save();
    stdout.writeln('saved $n');
    if (b.wantsCompaction) {
      stdout.writeln('compacting');
      await b.compact();
      stdout.writeln('compacted');
    }
  }
}
