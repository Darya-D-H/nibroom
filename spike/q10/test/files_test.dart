import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:q10_spike/files.dart';
import 'package:q10_spike/store.dart';
import 'package:q5_spike/board.dart';
import 'package:test/test.dart';

import 'util.dart';

Matcher refused([String why = '']) => throwsA(
  isA<ImportRefused>().having((e) => e.reason, 'reason', contains(why)),
);

void main() {
  Future<(OpenBoard, String)> exported() async {
    final a = await (await openStore()).create(title: 'Plan');
    addMany(a, 20);
    a.board.create('sticky', {}, id: 'note', text: 'secret-text');
    a.board.delete('note');
    a.board.create('hologram', {'glow': 3}, id: 'unknown');
    await a.save();
    final path = '${File(a.store.db.path).parent.path}/b.nibroom';
    exportNibroom(a, path, title: 'Plan');
    return (a, path);
  }

  /// A zip with these entries, written to a file.
  String zip(
    Map<String, List<int>> files, {
    Uint8List Function(Uint8List)? edit,
  }) {
    final a = Archive();
    files.forEach((k, v) => a.add(ArchiveFile.bytes(k, v)));
    final bytes = ZipEncoder().encodeBytes(a);
    final path = '${tempPath()}.nibroom';
    File(path).writeAsBytesSync(edit?.call(bytes) ?? bytes);
    return path;
  }

  final board = (Board(5)..create('rect', {}, id: 'x')).updates();
  List<int> manifest([Map<String, Object?> change = const {}]) => utf8.encode(
    jsonEncode({'format': 1, 'boardId': 'ab' * 16, 'title': 't', ...change}),
  );

  group('E. .nibroom', () {
    test('export, import on another device: same id and board', () async {
      final (a, path) = await exported();
      final f = readNibroom(path);
      expect(f.boardId, a.id);
      expect(f.title, 'Plan');
      final b = await (await openStore()).create(id: f.boardId, from: f.board);
      expect((await reopen(b)).board.state(), a.board.state());
      // They can still merge, without duplicates.
      a.board.create('rect', {}, id: 'a');
      b.board.create('rect', {}, id: 'b');
      expect(await sync(a, b), isTrue);
      expect(idsOf(a), hasLength(23));
      expect(a.board.state(), b.board.state());
    });

    test('merge into a board that is already here', () async {
      final (a, path) = await exported();
      a.board.create('rect', {}, id: 'later');
      expect(await a.receive(readNibroom(path).board.updates()), isTrue);
      expect(idsOf(await reopen(a)), hasLength(22));
    });

    test('import, delete another board, edit, reload', () async {
      final s = await openStore();
      final other = await s.create();
      addMany(other, 3);
      await other.save();
      final (_, path) = await exported();
      final f = readNibroom(path);
      final b = await s.create(id: f.boardId, from: f.board);
      await b.compact();
      await b.compact();
      b.board.create('rect', {}, id: 'p');
      await b.compact();
      await s.delete(other.id);
      final c = await reopen(b);
      c.board.create('rect', {}, id: 'last');
      await c.save();
      expect(idsOf(await reopen(c)), containsAll(['p', 'last']));
    });

    test('the board key is not in the file', () async {
      final (a, path) = await exported();
      final key = (await a.store.row(a.id))!['board_key']! as Uint8List;
      final zip = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
      expect(zip.files.map((f) => f.name), {'manifest.json', 'board.loro'});
      for (final f in zip.files) {
        expect(hex(f.content), isNot(contains(hex(key))));
        expect(latin1.decode(f.content), isNot(contains(base64.encode(key))));
      }
      expect(File('$path.tmp').existsSync(), isFalse);
    });

    test('a good hand-made file is accepted (control)', () {
      final path = zip({
        'manifest.json': manifest(),
        'board.loro': board,
        'assets/${'0' * 64}': [1],
      });
      expect(readNibroom(path).board.visible(), hasLength(1));
    });

    final big = Uint8List(80 << 10);
    final cases = <String, (Map<String, List<int>>, String)>{
      'not a zip': ({}, ''),
      'path outside': ({'../evil': board}, 'unexpected file'),
      'absolute path': ({'C:/evil': board}, 'unexpected file'),
      'path in assets': ({'assets/../../evil': board}, 'unexpected file'),
      'no board': ({'manifest.json': manifest()}, 'missing'),
      'no manifest': ({'board.loro': board}, 'missing'),
      'manifest too large': (
        {'manifest.json': big, 'board.loro': board},
        'too large',
      ),
      'newer format': (
        {
          'manifest.json': manifest({'format': 2}),
          'board.loro': board,
        },
        'update Nibroom',
      ),
      'bad board id': (
        {
          'manifest.json': manifest({'boardId': '../x'}),
          'board.loro': board,
        },
        'manifest',
      ),
      'damaged board': (
        {
          'manifest.json': manifest(),
          'board.loro': bytesOf(board)..[board.length ~/ 2] ^= 1,
        },
        'damaged',
      ),
    };
    for (final MapEntry(key: name, value: (files, why)) in cases.entries) {
      test('refused: $name', () {
        expect(() => readNibroom(zip(files)), refused(why));
      });
    }

    test('refused: part of a board that depends on missing edits', () {
      final b = Board(5)..create('rect', {}, id: 'x');
      final v = b.version;
      b.create('rect', {}, id: 'y');
      final path = zip({
        'manifest.json': manifest(),
        'board.loro': b.updates(v),
      });
      expect(() => readNibroom(path), refused('incomplete'));
    });

    /// Changes the unpacked size the zip states, in both of its headers.
    Uint8List lie(Uint8List z, int real, int stated) {
      final d = ByteData.sublistView(z);
      var n = 0;
      for (var i = 0; i + 4 <= z.length; i++) {
        if (d.getUint32(i, Endian.little) == real) {
          d.setUint32(i, stated, Endian.little);
          n++;
        }
      }
      expect(n, greaterThanOrEqualTo(2));
      return z;
    }

    test('zip bomb: 300 MB of zeros is refused before unpacking', () {
      final path = zip({
        'manifest.json': manifest(),
        'board.loro': Uint8List(300 << 20),
      });
      expect(File(path).lengthSync(), lessThan(2 << 20));
      final t = Stopwatch()..start();
      expect(() => readNibroom(path), refused('too large'));
      expect(t.elapsedMilliseconds, lessThan(200));
    });

    test('zip bomb that states a small size stops at that size', () {
      const real = 150 << 20;
      final path = zip({
        'manifest.json': manifest(),
        'board.loro': Uint8List(real),
      }, edit: (z) => lie(z, real, 1000));
      final t = Stopwatch()..start();
      expect(() => readNibroom(path), refused());
      expect(t.elapsedMilliseconds, lessThan(200));
    });

    test('200 damaged copies: refused, or the same board', () async {
      final (a, path) = await exported();
      final good = File(path).readAsBytesSync(), state = a.board.state();
      var accepted = 0;
      for (var i = 0; i < 200; i++) {
        final bad = bytesOf(good);
        i.isEven
            ? bad[seeded.nextInt(bad.length)] ^= 1 << seeded.nextInt(8)
            : bad.fillRange(bad.length - 1 - i, bad.length, 0);
        File(path).writeAsBytesSync(bad);
        try {
          expect(readNibroom(path).board.state(), state);
          accepted++;
        } on ImportRefused {
          // Fine.
        }
      }
      printOnFailure('$accepted accepted');
      expect(accepted, lessThan(60));
    });
  });

  group('E. JSON', () {
    test('export and import: new id, same visible board', () async {
      final (a, _) = await exported();
      a.board.create('stroke', {
        'points': pack([1, 2, 3, 4]),
      }, id: 's');
      final text = jsonEncode(a.board.exportJson());
      expect(text, isNot(contains('secret-text')));
      final b = await a.store.create(from: readJson(text));
      expect(b.id, isNot(a.id));
      expect(jsonEncode((await reopen(b)).board.exportJson()), text);
    });

    for (final (name, json) in [
      ('not JSON', '{'),
      ('wrong shape', '[1]'),
      ('newer schema', '{"schema":2,"elements":[]}'),
      ('element is no map', '{"schema":1,"elements":[3]}'),
      ('id is a number', '{"schema":1,"elements":[{"id":1,"type":"rect"}]}'),
      (
        'same id twice',
        '{"schema":1,"elements":[{"id":"a","type":"rect"},{"id":"a","type":"rect"}]}',
      ),
      (
        'text is a number',
        '{"schema":1,"elements":[{"id":"a","type":"text","text":5}]}',
      ),
      (
        'nested 100,000 deep',
        '{"schema":1,"elements":[{"id":"a","type":"rect","x":${'[' * 100000}${']' * 100000}}]}',
      ),
      (
        'nested 100 deep',
        '{"schema":1,"elements":[{"id":"a","type":"rect","x":${'[' * 100}${']' * 100}}]}',
      ),
      (
        '100,001 elements',
        '{"schema":1,"elements":[${List.filled(100001, '0').join(',')}]}',
      ),
    ]) {
      test('refused: $name', () => expect(() => readJson(json), refused()));
    }
  });

  group('F. Save a copy', () {
    test('new id, new key, no hidden elements, no history', () async {
      final (a, _) = await exported();
      for (var i = 0; i < 500; i++) {
        a.board.set(
          ['e1'],
          {
            'pos': [i, i],
          },
        );
      }
      await a.save();
      expect(latin1.decode(a.board.updates()), contains('secret-text'));
      final c = await reopen((await a.saveCopy()).board);
      expect(c.id, isNot(a.id));
      expect(
        (await a.store.row(c.id))!['board_key'],
        isNot((await a.store.row(a.id))!['board_key']),
      );
      expect(c.board.exportJson(), a.board.exportJson());
      expect(c.board.elements.toJson(), hasLength(21));
      expect(latin1.decode(c.board.updates()), isNot(contains('secret-text')));
      final rows = await a.store.db.rawQuery(
        'SELECT data FROM updates WHERE board_id = ?',
        [c.id],
      );
      for (final r in rows) {
        expect(
          latin1.decode(r['data']! as Uint8List),
          isNot(contains('secret-text')),
        );
      }
      expect(c.bytes, lessThan(a.bytes));
    });

    // No value we tried makes a copy fail, so the test causes the failure.
    test('an element that cannot be copied is skipped and reported', () async {
      final a = await (await openStore()).create();
      addMany(a, 5);
      final (:board, :skipped) = await a.saveCopy(
        copyOne: (e, to) {
          OpenBoard.copyElement(e, to);
          if (e.id == 'e2') throw StateError('half written');
        },
      );
      expect(skipped, ['e2']);
      expect(idsOf(await reopen(board)), {'e0', 'e1', 'e3', 'e4'});
    });

    test('hostile elements cannot block it', () async {
      final a = await (await openStore()).create();
      var deep = <Object?>[];
      for (var i = 0; i < 120; i++) {
        deep = [deep];
      }
      final evil = Board(9)
        ..create('rect', {
          'a': {'base64': '%%%'},
          'text': 5,
          'b': double.nan,
          'c': deep,
        }, id: 'evil')
        ..create('sticky', {}, id: 'note', text: 'hi')
        ..create('hologram', {'text': 'new'}, id: 'unknown');
      evil.raw('note')['text'] = 5;
      evil.doc.commit();
      addMany(a, 3);
      expect(await a.receive(evil.updates()), isTrue);
      final c = await reopen((await a.saveCopy()).board);
      expect(idsOf(c), idsOf(a));
      expect(c.board.raw('unknown').toJson(), containsPair('text', 'new'));
    });
  });
}
