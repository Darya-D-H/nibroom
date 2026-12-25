import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:q10_spike/store.dart';
import 'package:test/test.dart';

/// Compacts whenever a test asks, whatever the size.
const small = Limits(minTail: 0);

String tempPath() {
  final d = Directory.systemTemp.createTempSync('q10');
  addTearDown(() {
    try {
      d.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file of a killed process.
    }
  });
  return '${d.path}/boards.db';
}

Future<Store> openStore({String? path, Limits limits = small}) async {
  final s = await Store.open(path ?? tempPath(), limits: limits);
  addTearDown(s.close);
  return s;
}

/// Closes nothing and saves nothing: what a crash leaves behind.
Future<OpenBoard> reopen(OpenBoard b) async {
  final c = await b.store.load(b.id).onError<CrashedLastTime>((_, _) async {
    await b.drawn();
    return b.store.load(b.id);
  });
  await c.drawn();
  return c;
}

void addMany(OpenBoard b, int n, {String prefix = 'e'}) {
  for (var i = 0; i < n; i++) {
    b.board.create('rect', {
      'pos': [i, i],
    }, id: '$prefix$i');
  }
}

Set<String> idsOf(OpenBoard b) => {for (final e in b.board.visible()) e.id};

Future<void> damage(OpenBoard b, String table, String where) =>
    b.store.db.transaction((t) async {
      final r = (await t.rawQuery(
        'SELECT rowid, data FROM $table $where LIMIT 1',
      )).single;
      final data = [...r['data']! as List<int>];
      data[data.length ~/ 2] ^= 1;
      await t.rawUpdate('UPDATE $table SET data = ? WHERE rowid = ?', [
        bytesOf(data),
        r['rowid'],
      ]);
    });

Future<int> count(OpenBoard b, String what) async =>
    (await b.store.db.rawQuery(
          'SELECT COUNT(DISTINCT $what) n FROM ${what == 'seq' ? 'updates' : 'snapshots'}',
        )).single['n']!
        as int;

final seeded = Random(1);

Uint8List bytesOf(List<int> b) => Uint8List.fromList(b);
