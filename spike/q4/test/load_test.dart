// C: floods, slow readers and big boards, with the host as its own process.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q4_spike/link.dart';
import 'package:test/test.dart';

import 'util.dart';

const real = Limits();

/// Milliseconds until an edit by [a] shows up at [b].
Future<int> trip(Device a, Device b) async {
  final clock = Stopwatch()..start();
  final id = a.note('ping');
  while (b.node.board.elements.get(id) == null) {
    if (clock.elapsed.inSeconds > 10) fail('never arrived');
    await pause(2);
  }
  return clock.elapsedMilliseconds;
}

void main() {
  late Net net;
  late HostProcess h;
  late Device a, b;
  setUp(() async {
    net = Net();
    h = await HostProcess.start(net);
    a = net.add('A', limits: real);
    b = net.add('B', limits: real);
    for (final d in [a, b]) {
      await d.node.joinAt(h.uri, mode: 'member', secret: net.boardKey);
      await until('synced', () => d.count('synced') == 1);
    }
  });

  Future<int> memory() async => (await h.state())['rss'] as int;
  Future<int> framesIn() async =>
      ((await h.state())['frames'] as Map)['rogue'] as int;
  Future<List<int>> trips(int n) async =>
      [for (var i = 0; i < n; i++) await trip(a, b)]..sort();

  for (final (name, type, size) in [
    ('small frames', T.heartbeat, 0),
    ('large frames', T.assetChunk, maxPayload),
  ]) {
    test('a flood of $name is slowed down, not disconnected', () async {
      final quiet = await trips(20), before = await memory();
      final r = await Rogue.join_(net, h.uri)
        ..listen();
      var sent = 0, stop = false;
      final payload = Uint8List(size);
      final flood = r.ws.addStream(() async* {
        while (!stop) {
          yield await r.session.channel.seal(Link.frame(type, payload));
          sent++;
          if (sent % 50 == 0) await Future<void>.delayed(Duration.zero);
        }
      }());
      await pause(4000);
      final from = await framesIn(), clock = Stopwatch()..start();
      final during = await trips(60);
      await pause(max(0, 4000 - clock.elapsedMilliseconds));
      final rate =
          (await framesIn() - from) / (clock.elapsedMilliseconds / 1000);
      final grown = (await memory() - before) / 1e6;
      print(
        'MEASURED flood of $name: ${rate.round()} frames/s get through (${(rate * (size + 18) / 1e6).toStringAsFixed(1)} MB/s), host memory +${grown.round()} MB, edits A to B: middle ${during[30]} ms, worst ${during.last} ms (quiet: ${quiet[10]} and ${quiet.last})',
      );
      expect(r.closed, isFalse);
      expect(rate * (size + 18), lessThan(2.6 * (1 << 20)));
      expect(rate, lessThan(260));
      expect(during.last, lessThan(200));
      expect(grown, lessThan(60));
      stop = true;
      await flood.timeout(const Duration(seconds: 5), onTimeout: () {});
    });
  }

  /// Host memory after 40 MB of edits, with a third member that [reads].
  Future<void> grow(bool reads) async {
    final r = await Rogue.join_(net, h.uri); // Heartbeats, maybe no reading.
    if (reads) r.listen();
    final beat = Timer.periodic(
      const Duration(seconds: 2),
      (_) => r.frame(T.heartbeat).ignore(),
    );
    addTearDown(beat.cancel);
    await r.frame(T.version, '{}'.codeUnits);
    await r.frame(T.sync, [0]);
    final before = await memory();
    h.command({'cmd': 'strokes', 'n': 1000, 'size': 40000});
    await h.event('drawn', seconds: 60);
    await until(
      'B has all',
      () => b.node.board.elements.length == 1000,
      seconds: 40,
    );
    final first = await memory();
    final ping = await trips(20);
    // More edits: what waits for the stuck member must not grow with them.
    h.command({'cmd': 'strokes', 'n': 1000, 'size': 40000});
    await h.event('drawn', index: 1, seconds: 60);
    await until(
      'B has all',
      () => b.node.board.elements.length == 2020,
      seconds: 40,
    );
    final second = await memory();
    print(
      'MEASURED third member ${reads ? 'reads' : 'never reads'}: host memory +${(first - before) ~/ 1000000} MB after 40 MB of edits, +${(second - before) ~/ 1000000} MB after 80 MB; edits A to B just after the first 40 MB: worst ${ping.last} ms',
    );
    if (reads) {
      expect((await h.state())['links'], hasLength(3));
    } else {
      await until(
        'dropped',
        () => h.events.any((e) => e['reason'] == 'not reading'),
        seconds: 35,
      );
      expect((await h.state())['links'], hasLength(2));
    }
  }

  test(
    'memory with a member that reads',
    () => grow(true),
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'a member that never reads is dropped after 30 s',
    () => grow(false),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a member that stops reading for a while catches up', () async {
    final r = await Rogue.join_(net, h.uri);
    await r.frame(T.version, '{}'.codeUnits);
    await r.frame(T.sync, [0]);
    h.command({'cmd': 'strokes', 'n': 1000, 'size': 40000});
    await h.event('drawn', seconds: 60);
    r.listen();
    final doc = LoroDoc(), parts = BytesBuilder();
    var at = 0, live = 0;
    await until('caught up', () {
      for (; at < r.got.length; at++) {
        final (type, p) = r.got[at];
        if (type == T.update) {
          live++;
          doc.import(p);
        }
        if (type != T.sync) continue;
        parts.add(p.sublist(1));
        if (p[0] == 1) continue;
        final blob = parts.takeBytes();
        if (blob.isNotEmpty) doc.import(blob);
      }
      return doc.getMap('elements').length == 1000;
    }, seconds: 40);
    print(
      'MEASURED catching up on 40 MB: $live live edits, the rest in one sync',
    );
    expect(live, lessThan(300), reason: 'most were dropped and sent together');
  }, timeout: const Timeout(Duration(minutes: 2)));

  for (final who in ['the host', 'a member']) {
    test('drawing goes on while $who adds 40 MB', () async {
      final c = net.add('C', limits: real);
      await c.node.joinAt(h.uri, mode: 'member', secret: net.boardKey);
      await until('synced', () => c.count('synced') == 1);
      final before = await memory(), clock = Stopwatch()..start();
      if (who == 'the host') {
        h.command({'cmd': 'strokes', 'n': 1000, 'size': 40000});
      } else {
        () async {
          for (var i = 0; i < 1000; i++) {
            c.node.edit((b) => b.create('rect', {'fill': 'x' * 40000}));
            await pause(1);
          }
        }().ignore();
      }
      final during = <int>[];
      while (b.node.board.elements.length < 1000 + during.length) {
        if (clock.elapsed.inSeconds > 90) fail('never arrived');
        during.add(await trip(a, b));
      }
      during.sort();
      print(
        'MEASURED 40 MB from $who: all there after ${clock.elapsedMilliseconds} ms, host memory +${(await memory() - before) ~/ 1000000} MB, edits A to B meanwhile: middle ${during[during.length ~/ 2]} ms, worst ${during.last} ms (${during.length})',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('drawing goes on while a new member gets a big board', () async {
    final x = Random(1);
    a.node.edit((b) {
      for (var i = 0; i < 1100; i++) {
        b.create('rect', {
          'fill': String.fromCharCodes([
            for (var k = 0; k < 9500; k++) 33 + x.nextInt(90),
          ]),
        });
      }
    });
    await until(
      'B has it',
      () => b.node.board.elements.length == 1100,
      seconds: 60,
    );
    await pause(3000);
    final up = (await h.state())['frames'] as Map;
    print('MEASURED one edit of 10.6 MB: ${up['A']} frames from A');
    expect(up['A'], lessThan(200), reason: 'not sent twice');
    final c = net.add('C', limits: real);
    final clock = Stopwatch()..start();
    await c.node.joinAt(h.uri, mode: 'member', secret: net.boardKey);
    final during = <int>[];
    while (c.count('synced') == 0) {
      during.add(await trip(a, b));
      await pause(5);
    }
    during.sort();
    print(
      'MEASURED new member gets ${(c.node.upstream!.bytesIn / 1e6).toStringAsFixed(1)} MB in ${clock.elapsedMilliseconds} ms (all three members in one process), edits A to B meanwhile: middle ${during[during.length ~/ 2]} ms, worst ${during.last} ms (${during.length})',
    );
    expect(during.last, lessThan(1000));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a 100 MB frame is not read into memory', () async {
    final before = await memory();
    final r = await Rogue.join_(net, h.uri)
      ..listen();
    r.ws.add(Uint8List(100 * 1000 * 1000));
    await until('closed', () => r.closed, seconds: 5);
    final grown = (await memory() - before) / 1e6;
    print('MEASURED 100 MB frame: host memory +${grown.round()} MB');
    expect(grown, lessThan(20));
  });
}
