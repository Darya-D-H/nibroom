import 'dart:io';
import 'dart:math';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q10_spike/store.dart';
import 'package:q5_spike/board.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

import 'util.dart';

void main() {
  group('A. Saving', () {
    test('100 elements, snapshot, reload', () async {
      final a = await (await openStore()).create();
      addMany(a, 100);
      a.board.delete('e5');
      expect(await a.compact(), isTrue);
      final b = await reopen(a);
      expect(b.board.state(), a.board.state());
      expect(idsOf(b), hasLength(99));
      expect(b.board.elements.toJson(), hasLength(100), reason: 'hidden ones');
    });

    test('1,000 elements in 1,000 updates, compact, reload', () async {
      final a = await (await openStore()).create();
      for (var i = 0; i < 1000; i++) {
        a.board.create('rect', {}, id: 'e$i');
        await a.save();
      }
      expect(await count(a, 'seq'), 1000);
      await a.compact();
      await a.compact();
      a.board.set(['e1'], {'color': 1});
      await a.compact();
      expect(await count(a, 'seq'), 1, reason: 'only since the older snapshot');
      expect(await count(a, 'number'), 2);
      expect((await reopen(a)).board.state(), a.board.state());
    });

    test('edits made during a write are saved by the next one', () async {
      final a = await (await openStore()).create();
      final done = <Future<void>>[];
      for (var i = 0; i < 50; i++) {
        a.board.create('rect', {}, id: 'e$i');
        done.add(a.save());
        if (i % 7 == 0) await Future<void>.delayed(Duration.zero);
      }
      await Future.wait(done);
      expect(idsOf(await reopen(a)), hasLength(50));
      expect(await count(a, 'seq'), lessThan(50));
    });

    test('an update larger than one row is split and joined', () async {
      final a = await (await openStore()).create();
      for (var i = 0; i < 40; i++) {
        a.board.create('stroke', {
          'points': pack([
            for (var j = 0; j < 8000; j++) seeded.nextDouble() * 1000,
          ]),
        });
      }
      await a.save();
      final rows = await a.store.db.rawQuery(
        'SELECT MAX(LENGTH(data)) longest, COUNT(*) n FROM updates',
      );
      expect(rows.single['longest'], partSize);
      expect(rows.single['n'], greaterThan(2));
      await a.compact();
      final b = await reopen(a);
      expect(b.board.state(), a.board.state());
    });

    test('a full disk is an error, and the next save has everything', () async {
      final a = await (await openStore()).create();
      addMany(a, 10);
      await a.save();
      final pages = (await a.store.db.rawQuery(
        'PRAGMA page_count',
      )).single.values.single;
      await a.store.db.rawQuery('PRAGMA max_page_count = $pages');
      a.board.create('stroke', {
        'points': pack([for (var j = 0; j < 9000; j++) seeded.nextDouble()]),
      }, id: 'big');
      await expectLater(a.save(), throwsA(isA<DatabaseException>()));
      expect(idsOf(await reopen(a)), hasLength(10), reason: 'nothing lost');
      await a.store.db.rawQuery('PRAGMA max_page_count = 1000000');
      a.board.create('rect', {}, id: 'later');
      await a.save();
      expect(idsOf(await reopen(a)), hasLength(12));
    });

    test('a second app cannot open the database', () async {
      final path = tempPath();
      await openStore(path: path);
      await expectLater(Store.open(path), throwsA(isA<DatabaseException>()));
    });

    test('a database from a newer app is refused and unchanged', () async {
      final path = tempPath();
      final s = await Store.open(path);
      await s.db.rawQuery('PRAGMA user_version = 2');
      await s.close();
      await expectLater(Store.open(path), throwsA(isA<StoreException>()));
      final db = await databaseFactoryFfi.openDatabase(path);
      expect(await db.getVersion(), 2);
      expect(await db.query('boards'), isEmpty);
      await db.close();
    });

    test('deleting a board deletes its rows and no others', () async {
      final s = await openStore();
      final a = await s.create(), b = await s.create();
      addMany(a, 5);
      addMany(b, 5);
      await a.compact();
      await b.compact();
      await s.delete(a.id);
      expect(await count(b, 'number'), 1);
      expect((await reopen(b)).board.state(), b.board.state());
    });
  });

  group('B. Compaction', () {
    Future<OpenBoard> tenRows() async {
      final a = await (await openStore()).create();
      for (var i = 0; i < 10; i++) {
        a.board.create('rect', {}, id: 'e$i');
        await a.save();
      }
      return a;
    }

    test('a member from before three compactions still syncs', () async {
      final a = await tenRows();
      final m = await (await openStore()).create(id: a.id);
      await sync(a, m);
      m.board.create('rect', {}, id: 'offline');
      m.board.delete('e3');
      for (var i = 0; i < 3; i++) {
        a.board.create('rect', {}, id: 'new$i');
        await a.compact();
      }
      final b = await reopen(a);
      expect(await sync(b, m), isTrue);
      expect(b.board.state(), m.board.state());
      expect(idsOf(b), hasLength(13));
    });

    test('a missing row: holds, then a sync closes the hole', () async {
      final a = await tenRows();
      final m = await (await openStore()).create(id: a.id);
      await sync(a, m);
      await a.store.db.rawDelete('DELETE FROM updates WHERE seq = 5');

      final b = await reopen(a);
      expect(idsOf(b), hasLength(4), reason: 'later rows are held back');
      expect((await b.gaps()).holes, [5]);
      expect(await b.compact(), isTrue, reason: 'up to 4');
      expect(await b.compact(), isFalse, reason: 'held');
      expect(await b.compact(synced: true), isFalse, reason: 'uncovered rows');

      final c = await reopen(b);
      expect((await c.gaps()).holes, [5]);
      expect((await c.gaps()).uncovered, [6, 7, 8, 9, 10]);

      expect(await sync(c, m), isTrue);
      expect((await c.gaps()).uncovered, isEmpty);
      expect(await c.compact(), isFalse, reason: 'the hole is still there');
      expect(await c.compact(synced: true), isTrue);
      final d = await reopen(c);
      expect(d.board.state(), m.board.state());
      expect(idsOf(d), hasLength(10));
      expect((await d.gaps()).holes, isEmpty);
    });

    test('a damaged row: holds, then a sync covers it', () async {
      final a = await tenRows();
      final m = await (await openStore()).create(id: a.id);
      await sync(a, m);
      await damage(a, 'updates', 'WHERE seq = 5');
      final b = await reopen(a);
      expect(b.damagedUpdates, 1);
      await b.compact();
      expect((await b.gaps()).uncovered, [5, 6, 7, 8, 9, 10]);
      expect(await b.compact(), isFalse);
      await sync(b, m);
      expect(await b.compact(), isTrue, reason: 'no flag needed');
      final c = await reopen(b);
      expect(c.damagedUpdates, 0);
      expect(c.board.state(), m.board.state());
      expect(idsOf(c), hasLength(10));
    });

    test('a missing newest row is noticed too', () async {
      final a = await tenRows();
      await a.store.db.rawDelete('DELETE FROM updates WHERE seq = 10');
      final b = await reopen(a);
      expect((await b.gaps()).holes, [10]);
      b.board.create('rect', {}, id: 'x');
      await b.save();
      expect((await b.gaps()).holes, [10], reason: 'its number is not reused');
    });

    test('held-back edits that nobody else has are kept', () async {
      final a = await tenRows();
      final old = Board(9);
      for (final r in await a.store.db.query('updates', where: 'seq <= 5')) {
        old.apply(r['data']! as dynamic);
      }
      await damage(a, 'updates', 'WHERE seq = 5');
      var b = await reopen(a);
      final empty = await (await openStore()).create(id: a.id);
      expect(await sync(b, empty), isTrue);
      for (var i = 0; i < 3; i++) {
        b.board.create('rect', {}, id: 'x$i');
        await b.compact(synced: true);
      }
      // A member who was away has only the damaged edit, not the later ones.
      b = await reopen(b);
      expect(await b.receive(old.updates(b.board.version)), isTrue);
      expect(idsOf(b), {for (var i = 0; i < 10; i++) 'e$i', 'x0', 'x1', 'x2'});
      expect(await b.compact(), isTrue);
      expect(idsOf(await reopen(b)), hasLength(13));
    });

    test(
      'peer ids differ after each open, and compaction keeps them',
      () async {
        final a = await (await openStore()).create();
        var b = a;
        for (var i = 0; i < 5; i++) {
          b.board.create('rect', {}, id: 'e$i');
          await b.compact();
          b = await reopen(b);
        }
        expect(b.board.version, hasLength(5));
        expect(b.board.state(), contains('e4'));
      },
    );

    test('200 random sessions on two devices', () async {
      final r = Random(7);
      final limits = [await openStore(), await openStore()];
      final first = await limits[0].create();
      final devices = [first, await limits[1].create(id: first.id)];
      final saved = <String>{};
      var n = 0, compactions = 0, lost = 0;
      for (var s = 0; s < 200; s++) {
        final d = r.nextInt(2);
        var b = devices[d];
        final fresh = <String>[];
        for (var i = r.nextInt(6); i >= 0; i--) {
          final ids = idsOf(b).toList();
          if (ids.isEmpty || r.nextInt(3) > 0) {
            fresh.add(b.board.create('rect', {}, id: 'n${n++}'));
          } else {
            b.board.set([ids[r.nextInt(ids.length)]], {'color': r.nextInt(99)});
          }
          if (r.nextInt(3) == 0) {
            await b.save();
            saved.addAll(fresh);
            fresh.clear();
          }
        }
        if (r.nextInt(3) == 0 && await b.compact()) {
          compactions++;
          saved.addAll(fresh);
          fresh.clear();
        }
        if (r.nextInt(3) == 0) {
          await sync(b, devices[1 - d]);
          saved.addAll(fresh);
          fresh.clear();
        }
        lost += fresh.length;
        b = devices[d] = await reopen(b); // Without saving, like a crash.
      }
      expect(await sync(devices[0], devices[1]), isTrue);
      expect(devices[0].board.state(), devices[1].board.state());
      expect(idsOf(devices[0]), containsAll(saved));
      expect(compactions, greaterThan(20));
      expect(lost, greaterThan(20), reason: 'unsaved edits did get lost');
    });
  });

  group('C. Peer id', () {
    test('a lost save, then a new edit: both boards end up equal', () async {
      final a = await (await openStore()).create();
      final m = await (await openStore()).create(id: a.id);
      a.board.create('rect', {}, id: 'x');
      await a.save();
      a.board.create('rect', {}, id: 'lost');
      // Reached the other member, but this device crashed before saving.
      await m.receive(a.board.updates(m.board.version));
      final b = await reopen(a);
      expect(idsOf(b), {'x'});
      b.board.create('rect', {}, id: 'new');
      expect(await sync(b, m), isTrue);
      expect(idsOf(b), {'x', 'lost', 'new'});
      expect(b.board.state(), m.board.state());
    });

    test('proof: a reused peer id differs although versions are equal', () {
      final a = Board(1)..create('rect', {}, id: 'x');
      final saved = a.updates();
      a.create('rect', {}, id: 'lost');
      final m = Board(2)..apply(a.updates());
      final b = Board(1)
        ..apply(saved)
        ..create('rect', {}, id: 'new');
      b.apply(m.updates(b.version));
      m.apply(b.updates(m.version));
      expect(b.version, m.version);
      expect(b.state(), isNot(m.state()));
    });

    test('undo after a restart does nothing to the last session', () async {
      final a = await (await openStore()).create();
      a.board.create('rect', {}, id: 'x');
      a.board.set(['x'], {'color': 1});
      await a.save();
      final b = await reopen(a);
      expect(b.board.undoSteps, 0);
      expect(b.board.undo(), isFalse);
      expect(b.board.state(), a.board.state());
      b.board.set(['x'], {'color': 2});
      expect(b.board.undo(), isTrue);
      expect(b.board.undo(), isFalse);
      expect(b.board.state(), a.board.state());
    });
  });

  group('D. Recovery', () {
    Future<OpenBoard> twoSnapshots() async {
      final a = await (await openStore()).create();
      for (var i = 0; i < 30; i++) {
        a.board.create('rect', {}, id: 'e$i');
        await a.save();
        if (i == 9 || i == 19) await a.compact();
      }
      return a;
    }

    for (final (name, sql) in [
      ('one bit', ''),
      (
        'cut short',
        'UPDATE snapshots SET data = substr(data, 1, 100) WHERE number = 2',
      ),
      ('gone', 'DELETE FROM snapshots WHERE number = 2'),
    ]) {
      test('newest snapshot damaged ($name): the older one works', () async {
        final a = await twoSnapshots();
        sql.isEmpty
            ? await damage(a, 'snapshots', 'WHERE number = 2')
            : await a.store.db.execute(sql);
        final b = await reopen(a);
        expect(b.damagedSnapshots, sql.startsWith('DELETE') ? 0 : 1);
        expect(b.board.state(), a.board.state());
        // The next compaction must keep the good one, not the damaged one.
        b.board.create('rect', {}, id: 'x');
        expect(await b.compact(), isTrue);
        await damage(b, 'snapshots', 'ORDER BY number DESC');
        expect((await reopen(b)).board.state(), b.board.state());
      });
    }

    test('a snapshot that was not written right replaces nothing', () async {
      final a = await twoSnapshots();
      final before = await a.store.db.query('snapshots');
      await a.store.db.execute(
        'CREATE TRIGGER bad AFTER INSERT ON snapshots BEGIN UPDATE snapshots '
        'SET data = zeroblob(LENGTH(data)) WHERE number = NEW.number; END',
      );
      await expectLater(a.compact(), throwsA(isA<LoroException>()));
      expect(await a.store.db.query('snapshots'), before);
      await a.store.db.execute('DROP TRIGGER bad');
      expect((await reopen(a)).board.state(), a.board.state());
      expect(await a.compact(), isTrue);
    });

    test('both snapshots damaged: a sync brings everything back', () async {
      final a = await twoSnapshots();
      final m = await (await openStore()).create(id: a.id);
      await sync(a, m);
      await damage(a, 'snapshots', 'WHERE number = 1');
      await damage(a, 'snapshots', 'WHERE number = 2');
      final b = await reopen(a);
      expect(b.damagedSnapshots, 2);
      expect(await b.compact(), isFalse);
      expect(await sync(b, m), isTrue);
      expect(await b.compact(synced: true), isTrue);
      expect((await reopen(b)).board.state(), m.board.state());
    });

    test('a bad update from a member is not saved', () async {
      final a = await (await openStore()).create();
      addMany(a, 5);
      await a.save();
      final good = (Board(9)..create('rect', {}, id: 'x')).updates();
      final bad = bytesOf(good)..[good.length ~/ 2] ^= 1;
      final before = a.board.state();
      await expectLater(a.receive(bad), throwsA(isA<LoroException>()));
      await expectLater(a.receive(bytesOf([])), throwsA(isA<LoroException>()));
      expect(a.board.state(), before);
      expect(await count(a, 'seq'), 1);
    });

    test('an update with a missing part is not saved until it fits', () async {
      final a = await (await openStore()).create();
      final m = Board(9)..create('rect', {}, id: 'x');
      final v = m.version;
      m.create('rect', {}, id: 'y');
      expect(await a.receive(m.updates(v)), isFalse);
      expect(await count(a, 'seq'), 0);
      expect(await a.receive(m.updates(a.board.version)), isTrue);
      expect(idsOf(await reopen(a)), {'x', 'y'});
    });

    test('a crash while opening offers an earlier version as a copy', () async {
      final a = await twoSnapshots();
      await a.store.load(a.id); // Never reaches drawn().
      await expectLater(a.store.load(a.id), throwsA(isA<CrashedLastTime>()));
      final c = await a.store.loadEarlier(a.id);
      expect(c.id, isNot(a.id));
      expect(idsOf(c), hasLength(20), reason: 'without the last 10 updates');
      expect((await a.store.row(a.id))!['opening'], 1);
      expect(idsOf(await reopen(a)), hasLength(30), reason: 'nothing deleted');
    });
  });

  group('G. Limits', () {
    test('warn, stop adding, stop syncing: none is silent', () async {
      final s = await openStore(
        limits: const Limits(warn: 20000, stopAdding: 40000, stopSync: 80000),
      );
      final a = await s.create();
      Future<void> growTo(Size size) async {
        while (a.size.index < size.index) {
          a.board.create('stroke', {
            'points': pack([for (var j = 0; j < 200; j++) seeded.nextDouble()]),
          });
          await a.save();
        }
      }

      final id = a.add('rect', {});
      await a.save();
      expect(a.message, isNull);
      await growTo(Size.large);
      expect(a.message, contains('getting large'));
      a.add('rect', {});
      await growTo(Size.full);
      expect(() => a.add('rect', {}), throwsA(isA<StoreException>()));
      a.board.set([id], {'color': 3});
      a.board.delete(id);
      final other = Board(9)..create('rect', {}, id: 'theirs');
      await a.receive(other.updates());
      expect(idsOf(a), contains('theirs'), reason: 'still accepts edits');

      await growTo(Size.tooLarge);
      expect(a.message, tooLargeToSync);
      final m = await (await openStore()).create(id: a.id);
      final before = a.board.state();
      m.board.create('rect', {}, id: 'late');
      await expectLater(
        sync(a, m),
        throwsA(predicate((e) => '$e' == tooLargeToSync)),
      );
      expect(a.board.state(), before);
      expect((await reopen(a)).board.state(), before, reason: 'nothing lost');
      expect((await reopen(a)).message, tooLargeToSync, reason: 'still shown');
    });
  });

  group('H. The asset field', () {
    test('two elements, one hash; kept by save, compact, and copy', () async {
      final a = await (await openStore()).create();
      final h = 'ab' * 32, h2 = 'cd' * 32;
      a.board.create('image', {'asset': h}, id: '1');
      a.board.create('image', {'asset': h}, id: '2');
      a.board.create('image', {'asset': h2}, id: '3');
      a.board.create('image', {'asset': '../../x'}, id: '4');
      a.board.delete('3');
      expect(assetsOf(a.board), {h, h2}, reason: 'undo needs the hidden one');
      await a.compact();
      final b = await reopen(a);
      expect(assetsOf(b.board), {h, h2});
      expect(assetsOf((await b.saveCopy()).board.board), {h});
      expect(File(a.store.db.path).existsSync(), isTrue);
    });
  });
}
