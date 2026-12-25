// C, E and half of D: hostile frames, limits, stolen peer ids, heartbeats.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:loro_crdt/loro_crdt.dart';
import 'package:q4_spike/link.dart';
import 'package:q4_spike/node.dart';
import 'package:q7_spike/handshake.dart' hide Session;
import 'package:test/test.dart';

import 'util.dart';

/// Forwards frames between a joiner and [host]; [change] decides what.
Future<Uri> proxy(
  Uri host,
  Iterable<Object?> Function(bool fromJoiner, int n, Object? f) change,
) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => s.close(force: true));
  s.transform(WebSocketTransformer()).listen((a) async {
    final b = await WebSocket.connect('$host');
    var n = 0, k = 0;
    a.listen((f) => change(true, n++, f).forEach(b.add), onDone: b.close);
    b.listen((f) => change(false, k++, f).forEach(a.add), onDone: a.close);
  });
  return Uri.parse('ws://127.0.0.1:${s.port}');
}

void main() {
  late Net net;
  late Device h;
  setUp(() async {
    net = Net();
    h = net.add('host')..note('start');
    await h.node.host();
  });
  Uri uri() => Uri.parse(h.node.uri);

  Future<void> hostStillWorks() async {
    final d = net.add('honest');
    await join_(d, h);
    expect(d.hash, h.hash);
  }

  group('malformed frames close the connection:', () {
    final cases = <String, Future<void> Function(Rogue)>{
      'random bytes': (r) async => r.ws.add(randomBytes(200)),
      'text': (r) async => r.ws.add('hello'),
      'too short': (r) async => r.ws.add([1, 2, 3]),
      'empty': (r) async => r.ws.add(await r.session.channel.seal([])),
      'wrong version': (r) async =>
          r.ws.add(await r.session.channel.seal([9, T.heartbeat])),
      'VERSION without content': (r) => r.frame(T.version),
      'VERSION with wrong types': (r) =>
          r.frame(T.version, utf8.encode('{"1":"x"}')),
      'VERSION with a bad peer': (r) =>
          r.frame(T.version, utf8.encode('{"x":1}')),
      'SYNC without content': (r) => r.frame(T.sync),
      'EPHEMERAL cut short': (r) => r.frame(T.ephemeral, [0, 50, 1]),
      'EPHEMERAL with random bytes': (r) =>
          r.frame(T.ephemeral, [0, 1, 65, ...randomBytes(40)]),
      'STATE_HASH as a list': (r) => r.frame(T.stateHash, utf8.encode('[]')),
      'three bad updates': (r) async {
        for (var i = 0; i < 3; i++) {
          await r.frame(T.update, randomBytes(80));
        }
      },
      'three snapshots': (r) async {
        for (var i = 0; i < 3; i++) {
          await r.frame(
            T.update,
            (LoroDoc()
                  ..getMap('m').set('a', 1)
                  ..commit())
                .exportSnapshot(),
          );
        }
      },
    };
    for (final MapEntry(key: name, value: send) in cases.entries) {
      test(name, () async {
        final r = await Rogue.join_(net, uri())
          ..listen();
        await send(r);
        await until(
          'closed',
          () => r.closed && h.node.links.isEmpty,
          seconds: 1,
        );
        await hostStillWorks();
      });
    }
  });

  test('2,000 random payloads never crash the host', () async {
    final rnd = Random(1);
    var r = await Rogue.join_(net, uri())
      ..listen();
    for (var i = 0; i < 2000; i++) {
      if (r.closed || r.ws.readyState != WebSocket.open)
        r = await Rogue.join_(net, uri())
          ..listen();
      await r.frame(rnd.nextInt(60), randomBytes(rnd.nextInt(60)));
      if (i % 5 == 0) await pause(1);
    }
    r.ws.close().ignore();
    await until('gone', () => h.node.links.isEmpty);
    await hostStillWorks();
  });

  test('oversized frames close the connection', () async {
    for (final size in [maxFrame + 1, 100 * 1000 * 1000]) {
      final r = await Rogue.join_(net, uri())
        ..listen();
      final before = ProcessInfo.currentRss;
      if (size < 1 << 20) {
        await r.frame(T.update, Uint8List(size - 18));
      } else {
        r.ws.add(Uint8List(size));
      }
      await until('closed', () => r.closed && h.node.links.isEmpty, seconds: 3);
      expect(h.last('closed')['reason'], 'closed', reason: 'at once');
      print(
        'MEASURED frame of $size bytes: closed, code ${r.ws.closeCode}, memory ${(ProcessInfo.currentRss - before) ~/ 1000000} MB (sender included)',
      );
    }
    // The largest allowed frame is fine.
    final r = await Rogue.join_(net, uri())
      ..listen();
    await r.frame(T.assetChunk, Uint8List(maxPayload));
    await until('ignored', () => h.count('ignored') == 1);
    expect(r.closed, isFalse);
    await hostStillWorks();
  });

  for (final (name, tamper) in [
    ('replayed', (List<Object?> f) => [f[0], f[1], f[1]]),
    ('swapped', (List<Object?> f) => [f[1], f[0]]),
    ('dropped', (List<Object?> f) => [f[0], f[2]]),
  ]) {
    test('a $name frame closes the connection', () async {
      final held = <Object?>[];
      var armed = false;
      final p = await proxy(uri(), (fromJoiner, n, f) {
        if (!fromJoiner || !armed) return [f];
        held.add(f);
        if (held.length < 3) return const [];
        armed = false;
        return tamper(held);
      });
      final r = await Rogue.join_(net, p)
        ..listen();
      await until('host is ready', () => h.node.links.isNotEmpty);
      armed = true;
      for (var i = 0; i < 3; i++) {
        await r.frame(T.heartbeat);
      }
      await until('closed', () => r.closed, seconds: 2);
      await until('reason', () => h.count('closed') == 1);
      expect(h.last('closed')['reason'], 'bad frame');
    });
  }

  test('unknown types and v0.2 image messages are ignored', () async {
    final r = await Rogue.join_(net, uri())
      ..listen();
    for (final t in [
      0,
      99,
      255,
      T.assetRequest,
      T.assetChunk,
      T.assetMissing,
      T.keyRotate,
      T.moved,
      T.accept,
    ]) {
      await r.frame(t, [1, 2, 3]);
    }
    await until('ignored', () => h.count('ignored') == 9);
    expect(r.closed, isFalse);
    expect(h.node.boardKey, net.boardKey);
  });

  test('another protocol version is refused in the handshake', () async {
    final ws = await WebSocket.connect('${uri()}');
    ws.add(
      jsonEncode({
        't': 'hello',
        'version': 'nibroom/0',
        'mode': 'member',
        'nonce': base64.encode(randomBytes(16)),
      }),
    );
    expect(jsonDecode(await ws.first as String), {
      't': 'refused',
      'reason': 'version',
    });
    await until('closed', () => h.count('refused') == 1);
    // Changed on the way: the host sees a version the joiner didn't send.
    final p = await proxy(
      uri(),
      (j, n, f) => [
        j && n == 0 ? (f! as String).replaceAll('nibroom/1', 'nibroom/0') : f,
      ],
    );
    await expectLater(Rogue.join_(net, p), throwsA(isA<Refused>()));
  });

  test('a web page is refused', () async {
    await expectLater(
      WebSocket.connect('${uri()}', headers: {'origin': 'https://example.com'}),
      throwsA(isA<WebSocketException>()),
    );
  });

  test('silent strangers are dropped and cannot fill the host', () async {
    final sockets = [
      for (var i = 0; i < 40; i++) await WebSocket.connect('${uri()}'),
    ];
    for (final s in sockets) {
      s.listen((_) {});
    }
    expect(h.node.unproven.length, lessThanOrEqualTo(maxUnproven));
    await hostStillWorks();
    await until(
      'dropped',
      () => sockets.every((s) => s.closeCode != null),
      seconds: 4,
    );
  });

  test('15 members and 5 waiting fit, more do not', () async {
    for (var i = 0; i < maxMembers; i++) {
      await Rogue.join_(net, uri(), name: 'm$i')
        ..listen();
    }
    await expectLater(
      Rogue.join_(net, uri()),
      throwsA(isA<Refused>().having((e) => e.reason, 'reason', 'full')),
    );
    // Room for one: five may wait for it.
    h.node.links.first.end('left');
    await until('left', () => h.node.links.length == maxMembers - 1);
    Future<void> ask(int i) => net
        .add('guest $i', key: const [], id: randomBytes(16))
        .node
        .joinAt(uri(), secret: ascii.encode(h.node.pin));
    for (var i = 0; i < maxPending; i++) {
      ask(i).ignore();
    }
    await until('asked', () => h.count('ask') == maxPending);
    await expectLater(
      ask(9),
      throwsA(
        isA<Refused>().having((e) => e.reason, 'reason', 'too many waiting'),
      ),
    );
    // The host approves two at once, but only one place is left.
    expect(h.node.decide('guest 0', true), isTrue);
    expect(h.node.decide('guest 1', true), isFalse);
    await pause(300);
    expect(h.node.links.length, maxMembers);
  });

  group('peer ids:', () {
    test('C claims the id of A: refused in the handshake, A stays', () async {
      final a = net.add('A'), b = net.add('B');
      await join_(a, h);
      await join_(b, h);
      await expectLater(
        Rogue.join_(net, uri(), name: 'C', peer: a.node.peerId),
        throwsA(
          isA<Refused>().having((e) => e.reason, 'reason', 'not your peer id'),
        ),
      );
      await expectLater(
        Rogue.join_(net, uri(), name: 'C', peer: h.node.peerId),
        throwsA(isA<Refused>()),
      );
      expect(h.node.links.map((l) => l.name), ['A', 'B']);
      // Also while A is away.
      a.node.dispose();
      await until('A left', () => h.node.links.length == 1);
      await expectLater(
        Rogue.join_(net, uri(), name: 'C', peer: a.node.peerId),
        throwsA(isA<Refused>()),
      );
    });

    test(
      'the same device comes back before the host noticed: replaced',
      () async {
        final a = net.add('A');
        await join_(a, h);
        final token = randomBytes(16);
        final r1 = await Rogue.join_(net, uri(), name: 'tablet', token: token)
          ..listen();
        await Rogue.join_(net, uri(), name: 'tablet', token: token)
          ..listen();
        await until('old one closed', () => r1.closed);
        expect(h.node.links.map((l) => l.name), ['A', 'tablet']);
      },
    );

    test(
      'C has its own id but sends edits as A: refused, A keeps its work',
      () async {
        final a = net.add('A');
        await join_(a, h);
        final r = await Rogue.join_(net, uri(), name: 'C')
          ..listen();
        final forged = LoroDoc()
          ..peerId = a.node.peerId
          ..getMap('elements').set('forged', 1)
          ..commit();
        await r.frame(T.version, utf8.encode('{}'));
        await r.frame(T.sync, [0, ...forged.exportUpdates()]);
        await until('C is out', () => r.closed);
        expect(h.count('forged'), 1);
        a.note('real');
        await until('real edit arrives', () => h.hash == a.hash);
        expect(h.node.board.elements.toJson().containsKey('forged'), isFalse);
        expect(a.count('hostLost'), 0);
      },
    );

    test('C sends edits as the host: refused', () async {
      final r = await Rogue.join_(net, uri(), name: 'C')
        ..listen();
      final forged = LoroDoc()
        ..peerId = h.node.peerId
        ..import(h.node.board.updates())
        ..getMap('elements').set('forged', 1)
        ..commit();
      await r.frame(T.update, forged.exportUpdates(from: h.node.board.version));
      await until('C is out', () => r.closed);
      expect(h.node.board.elements.toJson().containsKey('forged'), isFalse);
    });

    test(
      'an honest member may bring real edits of someone who is also here',
      () async {
        // Both were with another host. This host is behind both of them.
        final a = net.add('A'), b = net.add('B');
        final other = net.add('other');
        await other.node.host();
        await join_(a, other);
        await join_(b, other);
        a.note('by A');
        await until('B has it', () => b.hash == a.hash);
        await other.node.stop();
        await until(
          'free',
          () => a.count('hostLost') + b.count('hostLost') == 2,
        );
        // A is connected but slow: B brings A's edits first.
        final r = await Rogue.join_(net, uri(), name: 'A', token: _tokenOf(a))
          ..listen();
        await b.node.joinAt(uri(), mode: 'member', secret: net.boardKey);
        await until(
          'held back',
          () => h.node.states.values.any((s) => s.held.isNotEmpty),
        );
        expect(h.count('forged'), 0);
        await r.greet(a.node.board.doc);
        await until(
          'host has it all',
          () => h.node.board.visible().length == 2,
        );
        expect(h.count('forged') + h.count('mismatch'), 0);
        expect(b.count('hostLost'), 1, reason: 'B was not punished');
      },
    );

    test(
      'OFFLINE owner: the forged edit gets in, and the check reports it',
      () async {
        final a = net.add('A');
        await join_(a, h);
        a.note('before');
        await until('host has it', () => h.hash == a.hash);
        a.node.upstream!.end('cut');
        await until(
          'offline',
          () => a.count('hostLost') == 1 && h.node.links.isEmpty,
        );
        final before = a.node.board.version;
        a.node.edit((b) => b.elements.set('mine', 'real') as Object?);
        a.node.board.doc.commit();
        final r = await Rogue.join_(net, uri(), name: 'C')
          ..listen();
        final forged = LoroDoc()
          ..peerId = a.node.peerId
          ..import(h.node.board.updates())
          ..getMap('elements').set('mine', 'forged')
          ..commit();
        await r.frame(T.update, forged.exportUpdates(from: before));
        await until(
          'accepted',
          () => h.node.board.elements.toJson()['mine'] == 'forged',
        );
        net.publish();
        await until(
          'reported',
          () => a.count('mismatch') + h.count('mismatch') > 0,
        );
      },
    );
  });

  test('a host with edits in our name is reported', () async {
    final a = net.add('A');
    await join_(a, h);
    final forged = LoroDoc()
      ..peerId = a.node.peerId
      ..getMap('elements').set('forged', 1)
      ..commit();
    h.node.links.single.sendUpdate(
      forged.exportUpdates(),
      VersionVector.empty(),
    );
    await until('reported', () => a.count('mismatch') == 1);
    expect(a.last('mismatch')['why'], 'our peer id');
  });

  test('silence means the host is lost, answered pings do not help', () async {
    // The proxy keeps answering pings while the host hangs.
    final p = await HostProcess.start(net, fast: true);
    final via = await proxy(p.uri, (_, _, f) => [f]);
    final a = net.add(
      'A',
      limits: const Limits(
        heartbeat: Duration(milliseconds: 200),
        silence: Duration(milliseconds: 800),
      ),
    );
    await a.node.joinAt(via, mode: 'member', secret: net.boardKey);
    await until('synced', () => a.count('synced') == 1);
    a.node.upstream!.channel.ws.pingInterval = const Duration(
      milliseconds: 100,
    );
    await pause(1500);
    expect(a.count('hostLost'), 0, reason: 'heartbeats keep it alive');
    p.command({'cmd': 'freeze', 'ms': 4000});
    final clock = Stopwatch()..start();
    await until('lost', () => a.count('hostLost') == 1, seconds: 3);
    print(
      'MEASURED host lost after ${clock.elapsedMilliseconds} ms with a limit of 800',
    );
    expect(a.last('hostLost')['reason'], 'silent');
  });

  test('silence with the real 5 and 15 seconds', () async {
    final p = await HostProcess.start(net);
    final a = net.add('A', limits: const Limits());
    await a.node.joinAt(p.uri, mode: 'member', secret: net.boardKey);
    await until('synced', () => a.count('synced') == 1);
    p.command({'cmd': 'freeze', 'ms': 30000});
    final clock = Stopwatch()..start();
    await until('lost', () => a.count('hostLost') == 1, seconds: 25);
    print(
      'MEASURED host lost after ${clock.elapsed.inMilliseconds / 1000} s with 5 s and 15 s',
    );
    expect(clock.elapsed.inSeconds, inInclusiveRange(14, 21));
  }, timeout: const Timeout(Duration(minutes: 1)));
}

List<int> _tokenOf(Device d) => d.node.tokenForTest;
