// A and B: joining, syncing, reconnecting, and comparing boards.
import 'dart:io';
import 'dart:math';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q4_spike/link.dart';
import 'package:q4_spike/node.dart';
import 'package:q5_spike/board.dart';
import 'package:q7_spike/handshake.dart' show randomBytes;
import 'package:test/test.dart';

import 'util.dart';

/// One edit with the same Loro number but other content: [doc] itself is not
/// changed.
List<LoroDoc> twoVersionsOf(LoroDoc doc) => [
  for (final text in ['X', 'Y'])
    LoroDoc()
      ..peerId = '777'
      ..import(doc.exportUpdates())
      ..getMap('elements').set('lie', text)
      ..commit(),
];

void main() {
  late Net net;
  setUp(() => net = Net());

  test('after a disconnect only the difference is sent', () async {
    final h = net.add('host'), a = net.add('A');
    for (var i = 0; i < 300; i++) {
      h.note('note $i ${'x' * 200}');
    }
    await h.node.host();
    await join_(a, h);
    expect(a.hash, h.hash);
    final first = a.node.upstream!.bytesIn;

    a.node.upstream!.end('cut');
    await until('A noticed', () => a.count('hostLost') == 1);
    a.note('offline A');
    h.note('offline host');
    net.publish();
    await until('A is back', () => a.count('synced') == 2);
    await until('equal', () => a.hash == h.hash);
    expect(h.count('ask'), 0, reason: 'no second approval');
    final again = a.node.upstream!.bytesIn;
    print('MEASURED first sync $first bytes, after the disconnect $again');
    expect(again, lessThan(first ~/ 10));
  });

  test(
    'live edits and cursors reach the others, labelled by the host',
    () async {
      final h = net.add('host'), a = net.add('A'), b = net.add('B');
      await h.node.host();
      await join_(a, h);
      await join_(b, h);
      a.note('hi');
      a.node.show('cursor', [1, 2]);
      await until(
        'B has both',
        () => b.hash == a.hash && b.node.presence.others.isNotEmpty,
      );
      final number = b.node.presence.others.keys.single;
      await until('names', () => b.node.members[int.parse(number)] == 'A');
      expect(b.node.presence.of(number, 'cursor'), [1, 2]);
      await until('host sees it', () => h.node.presence.others.isNotEmpty);
    },
  );

  test(
    'TRANSIENT: a host from an old copy is fixed by syncing, no alert',
    () async {
      final h1 = net.add('old host')..note('one');
      final old = h1.node.board.updates();
      h1
        ..note('two')
        ..note('three');
      final a = net.add('A', content: h1.node.board.updates());
      final h2 = net.add('host', content: old);
      await h2.node.host();
      // A checks at once, while the host is still behind.
      await a.node.joinAt(
        Uri.parse(h2.node.uri),
        mode: 'member',
        secret: net.boardKey,
      );
      a.node.checkNow();
      await until(
        'checked',
        () => a.count('match') > 0 && h2.count('match') > 0,
      );
      await pause(600);
      expect(h2.hash, a.hash);
      expect(a.count('mismatch') + h2.count('mismatch'), 0);
    },
  );

  test(
    'PERSISTENT: different content under equal versions raises the alert',
    () async {
      final base = net.add('base')..note('one');
      final [x, y] = twoVersionsOf(base.node.board.doc);
      final h = net.add('host', content: x.exportUpdates());
      final a = net.add('A', content: y.exportUpdates());
      final b = net.add('B', content: x.exportUpdates());
      await h.node.host();
      await join_(a, h);
      await join_(b, h);
      await until(
        'alert',
        () => a.count('mismatch') == 1 && h.count('mismatch') == 1,
      );
      expect(
        a.node.board.version,
        h.node.board.version,
        reason: 'a sync can not fix it',
      );
      expect(h.last('mismatch')['name'], 'A');
      // It stays quiet for others, syncing goes on, and it is said only once.
      a.note('still works');
      await until(
        'arrives',
        () =>
            h.node.board.elements.length == b.node.board.elements.length &&
            b.node.board.visible().length == 2,
      );
      await pause(900);
      expect(b.count('mismatch'), 0);
      expect(a.count('mismatch'), 1);

      // Get the host's copy.
      net.publish();
      final old = a.node.takeHostCopy();
      await until('equal', () => a.hash == h.hash);
      await until(
        'checked',
        () => a.count('match') > 0 && a.count('synced') == 2,
      );
      expect((Board(5)..apply(old)).elements.toJson()['lie'], 'Y');
      expect(a.count('mismatch'), 1);
    },
  );

  test(
    'KNOWN LIMIT: a lying host is not noticed until an honest one hosts',
    () async {
      // Two hosts with one identity are what a lying host looks like: each
      // member sees one consistent board, with matching hashes.
      final base = net.add('base')..note('one');
      final [x, y] = twoVersionsOf(base.node.board.doc);
      final session = randomBytes(16);
      final forA = net.add('host', content: x.exportUpdates());
      final forB = net.add('host', content: y.exportUpdates());
      await forA.node.host(sessionId: session);
      await forB.node.host(sessionId: session);
      final a = net.add('A'), b = net.add('B');
      await join_(a, forA);
      await join_(b, forB);
      await until(
        'checked',
        () => a.count('match') > 0 && b.count('match') > 0,
      );
      await pause(900);
      expect(a.node.session, b.node.session);
      expect(a.node.board.version, b.node.board.version);
      expect(a.hash, isNot(b.hash));
      expect(
        a.count('mismatch') + b.count('mismatch'),
        0,
        reason: 'the documented limit of v0.1',
      );

      // The rogue host leaves and A hosts.
      await forA.node.stop();
      await forB.node.stop();
      await until('left', () => a.count('hostLost') + b.count('hostLost') == 2);
      await a.node.host();
      net.publish([a, b]);
      await until(
        'alert',
        () => b.count('mismatch') == 1 && a.count('mismatch') == 1,
      );
    },
  );

  test('when it checks: after a sync, after quiet, not too often', () async {
    const timing = Timing(
      quiet: Duration(milliseconds: 300),
      check: Duration(milliseconds: 1500),
      tick: Duration(milliseconds: 20),
      syncGap: Duration(milliseconds: 50),
    );
    final h = net.add('host', timing: timing), a = net.add('A', timing: timing);
    await h.node.host();
    await join_(a, h);
    await until('after the sync', () => a.count('match') == 1, seconds: 1);
    await pause(1700);
    expect(a.count('match'), 1, reason: 'nothing changed');
    for (var i = 0; i < 10; i++) {
      a.note('$i');
      await pause(100);
    }
    expect(a.count('match'), 1, reason: 'not while someone draws');
    await until('after quiet', () => a.count('match') == 2, seconds: 1);
    a.note('again');
    await pause(800);
    expect(a.count('match'), 2, reason: 'too soon');
    await until('later', () => a.count('match') == 3, seconds: 2);
  });

  test('a big edit is not sent twice when a check falls into it', () async {
    const slow = Limits(bytes: 200000, burstBytes: 100000);
    final h = net.add('host', limits: slow), a = net.add('A', limits: slow);
    await h.node.host();
    await join_(a, h);
    final link = h.node.links.single, before = link.bytesIn;
    a.node.edit((b) {
      for (var i = 0; i < 40; i++) {
        final r = Random(i);
        b.create('rect', {
          'fill': [for (var k = 0; k < 1500; k++) r.nextInt(1 << 32)].join(),
        });
      }
    });
    for (var i = 0; i < 3; i++) {
      await pause(300);
      a.node.checkNow();
    }
    await until('arrived', () => h.hash == a.hash);
    await pause(2500);
    final sent = link.bytesIn - before, size = a.node.board.updates().length;
    print('MEASURED edit of $size bytes, checks meanwhile: $sent bytes sent');
    expect(sent, lessThan(size * 1.5));
  });

  test('many edits from one member arrive once, not again and again', () async {
    const slow = Limits(
      bytes: 400000,
      burstBytes: 100000,
      waitingUpdates: 100000,
    );
    final h = net.add('host', limits: slow), a = net.add('A', limits: slow);
    await h.node.host();
    await join_(a, h);
    final link = h.node.links.single, before = link.bytesIn;
    for (var i = 0; i < 200; i++) {
      final r = Random(i);
      a.node.edit(
        (b) => b.create('rect', {
          'fill': [for (var k = 0; k < 1000; k++) r.nextInt(1 << 32)].join(),
        }),
      );
      await pause(5);
    }
    await until('arrived', () => h.hash == a.hash, seconds: 25);
    final sent = link.bytesIn - before, size = a.node.board.updates().length;
    print('MEASURED 200 edits of $size bytes: $sent bytes sent');
    expect(sent, lessThan(size * 1.5));
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('a first sync may take longer than the time to prove', () async {
    const slow = Limits(bytes: 200000, burstBytes: 100000);
    final h = net.add('host', limits: slow), a = net.add('A', limits: slow);
    for (var i = 0; i < 100; i++) {
      final r = Random(i);
      a.node.edit(
        (b) => b.create('rect', {
          'fill': [for (var k = 0; k < 1000; k++) r.nextInt(1 << 32)].join(),
        }),
      );
    }
    await h.node.host();
    final clock = Stopwatch()..start();
    await join_(a, h);
    await until('arrived', () => h.hash == a.hash, seconds: 20);
    expect(clock.elapsed, greaterThan(h.node.timing.prove), reason: 'control');
    expect(h.count('closed'), 0);
  });

  test('random sessions never raise a false alarm', () async {
    var checks = 0;
    // SEED=40 runs the next 40, and so on.
    final from = int.parse(Platform.environment['SEED'] ?? '0');
    for (var seed = from; seed < from + 40; seed++) {
      final r = Random(seed), net = Net();
      final h = net.add('host');
      final all = [h, net.add('A'), net.add('B'), net.add('C')];
      await h.node.host();
      net.publish();
      for (final d in all.skip(1)) {
        await join_(d, h);
      }
      for (var i = 0; i < 80; i++) {
        final d = all[r.nextInt(4)], b = d.node.board;
        final seen = b.visible();
        final e = seen.isEmpty ? null : seen[r.nextInt(seen.length)];
        switch (r.nextInt(8)) {
          case 0 || 1 || 2:
            d.note('n$i');
          case 3 when e != null:
            d.node.edit(
              (b) => b.set(
                [e.id],
                {
                  'pos': [r.nextInt(99), r.nextDouble()],
                },
              ),
            );
          case 4 when e != null:
            d.node.edit((b) => b.delete(e.id));
          case 5:
            d.node.edit((b) => b.undo());
          case 6 when e?.text != null:
            d.node.edit((b) => b.type(e!.id, 0, 'é$i'));
          case 7 when d != h && r.nextInt(3) == 0:
            d.node.upstream?.end('cut');
        }
        if (r.nextInt(3) == 0) await pause(r.nextInt(12));
      }
      await until('seed $seed equal', () => all.every((d) => d.hash == h.hash));
      await pause(100);
      for (final d in all) {
        checks += d.count('match');
        expect(
          d.events.where(
            (e) =>
                e['event'] == 'mismatch' ||
                e['event'] == 'forged' ||
                e['reason'] == 'bad updates',
          ),
          isEmpty,
          reason: 'seed $seed',
        );
        d.node.dispose();
      }
    }
    print(
      'MEASURED 40 random sessions, $checks matching checks, no false alarm',
    );
    expect(checks, greaterThan(100));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the image field travels like any other, no bytes are sent', () async {
    final h = net.add('host'), a = net.add('A');
    await h.node.host();
    await join_(a, h);
    final hash = 'ab' * 32;
    final id = a.node.edit((b) => b.create('image', {'asset': hash}));
    await until('arrived', () => h.node.board.elements.get(id) != null);
    expect(h.node.board.raw(id)['asset'], hash);
    expect(h.count('ignored') + a.count('ignored'), 0);
  });
}
