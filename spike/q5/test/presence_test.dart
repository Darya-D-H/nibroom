// Test G: ephemeral state. The last test runs over the Q7 connection.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:q5_spike/board.dart';
import 'package:q5_spike/presence.dart';
import 'package:q7_spike/handshake.dart';
import 'package:test/test.dart';

const minute = Duration(minutes: 1);

void main() {
  test('a stroke is drawn in chunks and committed without a gap or a copy', () {
    final a = Board(1), b = Board(2), pa = Presence('a'), pb = Presence('b');
    final id = newId(), xy = <num>[];
    var sent = 0;
    int copies() =>
        pb.drafts(b).length + b.visible().where((e) => e.id == id).length;
    void send(Uint8List m) {
      sent += m.length;
      pb.receive('a', m);
    }

    for (var frame = 0; frame < 50; frame++) {
      xy.addAll([for (var i = 0; i < 16; i++) frame * 8 + i / 2]);
      pa.draw(id, {'color': 1}, xy).forEach(send);
      expect(pb.drafts(b)[id], xy);
    }
    print('400 points in 50 messages: $sent bytes');
    expect(b.elements.isEmpty, isTrue, reason: 'a draft is not on the board');
    var expected = 1;
    a.doc.subscribeLocalUpdates((u) {
      b.apply(u);
      expect(copies(), expected);
    });
    a.create('stroke', {'points': pack(xy)}, id: id);
    for (final m in pa.endDraw()) {
      pb.receive('a', m);
      expect(copies(), 1);
    }
    expected = 0; // the draft must not come back
    a.delete(id);
    expected = 1;
    a.undo();
    expect(b.visible().single.points, xy);
  });

  test('cursor and selection arrive, and are not in the saved board', () {
    final a = Board(1)..create('rect', {}, id: 'r');
    final before = a.state(), size = a.updates().length;
    final pa = Presence('a'), pb = Presence('b');
    pb.receive('a', pa.put('cursor', [3, 4]));
    pb.receive('a', pa.put('selection', ['r']));
    expect(pb.of('a', 'cursor'), [3, 4]);
    expect(pb.of('a', 'selection'), ['r']);
    expect(a.state(), before);
    expect(a.updates().length, size);
    expect(
      utf8.decode(a.doc.exportSnapshot(), allowMalformed: true),
      isNot(contains('cursor')),
    );
  });

  for (final by in [-minute, minute, -minute * 60 * 24 * 30]) {
    test(
      'sender\'s clock is off by $by: still visible, and updates arrive',
      () {
        final pa = Presence('a'), pb = Presence('b');
        Uint8List late(Uint8List m) => shiftClock(m, by);
        pb.receive('a', late(pa.put('cursor', [1, 1])));
        expect(pb.of('a', 'cursor'), [1, 1]);
        pb.receive('a', late(pa.put('cursor', [2, 2])));
        expect(pb.of('a', 'cursor'), [2, 2]);
        // The other way: to the member with the wrong clock, we are off by -by.
        pa.receive('b', shiftClock(pb.put('cursor', [9, 9]), -by));
        expect(pa.of('b', 'cursor'), [9, 9]);
        // Someone who joins later gets it too.
        final pc = Presence('c')..receive('a', late(pa.everything()));
        expect(pc.of('a', 'cursor'), [2, 2]);
        pb.left('a');
        expect(pb.of('a', 'cursor'), isNull);
      },
    );
  }

  test('control: with Loro\'s default 30 seconds that member is invisible', () {
    const d = Duration(seconds: 30);
    final pa = Presence('a'), pb = Presence('b', timeout: d);
    pb.receive('a', shiftClock(pa.put('cursor', [1, 1]), -minute));
    expect(pb.of('a', 'cursor'), isNull);
  });

  test('one member can\'t overwrite or freeze another\'s state', () {
    final pa = Presence('a'), evil = Presence('evil'), pb = Presence('b');
    pb.receive('evil', shiftClock(evil.put('cursor', [6, 6]), minute * 60));
    pb.receive('a', pa.put('cursor', [1, 1]));
    expect(pb.of('a', 'cursor'), [1, 1]);
  });

  test('two devices over the Q7 connection: note, stroke, draft', () async {
    final boardId = randomBytes(16), key = randomBytes(32);
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/host.dart',
      base64.encode(boardId),
      base64.encode(key),
    ]);
    process.stderr.transform(utf8.decoder).listen(stderr.write);
    final out = StreamIterator(
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .where((l) => l.startsWith('{')),
    );
    Future<Map<String, dynamic>> next() async {
      await out.moveNext();
      return jsonDecode(out.current) as Map<String, dynamic>;
    }

    final hello = await next();
    addTearDown(() {
      Process.killPid(hello['pid'] as int);
      process.kill();
    });
    final s = await join(
      Uri.parse('ws://127.0.0.1:${hello['port']}'),
      mode: 'member',
      secret: key,
      name: 'guest',
      boardId: boardId,
    );
    final me = Board(2), eph = Presence('guest');
    me.apply(base64.decode((await s.channel.read())['doc'] as String));
    eph.receive(
      'host',
      base64.decode((await s.channel.read())['eph'] as String),
    );
    expect(me.visible().single.text, 'from host');
    expect(eph.of('host', 'cursor'), [7, 8]);

    await next(); // the join itself sends one message
    final id = newId();
    for (final m in eph.draw(id, {}, [1, 2, 3, 4])) {
      await s.channel.send({'eph': base64.encode(m)});
      await next();
    }
    await s.channel.send({
      'eph': base64.encode(eph.put('cursor', [0, 0])),
    });
    expect((await next())['drafts'], {
      id: [1, 2, 3, 4],
    });
    final since = me.version;
    me
      ..type('note', 9, '!')
      ..create('stroke', {
        'points': pack([1, 2, 3, 4]),
      }, id: id);
    await s.channel.send({'doc': base64.encode(me.updates(since))});
    final end = await next();
    expect(end['state'], me.state());
    expect(end['drafts'], isEmpty);
    await s.close();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
