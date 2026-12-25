@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:q10_spike/store.dart';
import 'package:test/test.dart';

import 'util.dart';

const worker = 'build/bundle/bin/worker.exe';

/// Kills the app 200 times while it saves and compacts, on 4 boards.
/// First: dart build cli -t bin/worker.dart -o build
void main() {
  for (var lane = 0; lane < 4; lane++) {
    test('50 kills, board $lane', () async {
      final path = tempPath(), r = Random(lane);
      var s = await Store.open(path, limits: small);
      await s.create();
      await s.close();
      final all = <String>{};
      var saved = 0, compacting = 0, compacted = 0;
      for (var k = 0; k < 50; k++) {
        final p = await Process.start(File(worker).absolute.path, [
          path,
          '${saved + 100}',
        ]);
        final first = saved + 100;
        var last = '', killing = false;
        p.stderr.transform(utf8.decoder).listen(printOnFailure);
        final done = p.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              // Every second kill aims at a compaction, the others anywhere.
              final aim = k.isOdd ? line == 'compacting' : last.isEmpty;
              if (aim && !killing) {
                killing = true;
                Future<void>.delayed(
                  Duration(microseconds: r.nextInt(k.isOdd ? 15000 : 120000)),
                  p.kill,
                );
              }
              last = line;
              if (line.startsWith('saved'))
                saved = int.parse(line.substring(6));
              if (line == 'compacted') compacted++;
            })
            .asFuture<void>();
        await p.exitCode;
        await done;
        if (last == 'compacting') compacting++;
        expect(last, isNotEmpty);

        s = await Store.open(path, limits: small);
        final check = await s.db.rawQuery('PRAGMA integrity_check');
        expect(check.single.values.single, 'ok');
        final id = (await s.db.query('boards')).single['board_id'];
        await s.db.rawUpdate('UPDATE boards SET opening = 0');
        final b = await s.load(id as dynamic);
        expect(b.damagedSnapshots + b.damagedUpdates, 0);
        final g = await b.gaps();
        expect([...g.holes, ...g.uncovered], isEmpty);
        final ids = idsOf(b);
        all.addAll([for (var i = first; i < saved; i++) 'e$i']);
        expect(all.difference(ids), isEmpty, reason: 'kill $k: $last');
        await s.close();
      }
      print(
        '${all.length} saved, $compacted compactions, $compacting killed inside',
      );
    }, skip: File(worker).existsSync() ? false : 'build the worker first');
  }
}
