// D and F: moving between hosts, kicking, stopping, and finding a host by
// code or address.
import 'dart:convert';
import 'dart:io';

import 'package:q4_spike/find.dart';
import 'package:q4_spike/node.dart';
import 'package:q7_spike/handshake.dart' hide Session;
import 'package:test/test.dart';

import 'util.dart';

void main() {
  late Net net;
  setUp(() => net = Net());

  Matcher refused(String reason) =>
      throwsA(isA<Refused>().having((e) => e.reason, 'reason', reason));

  test(
    'two new hosts: HOSTING, YIELD, ACCEPT, MOVED, one host is left',
    () async {
      final x = net.add('X')..note('x'), y = net.add('Y')..note('y');
      final a = net.add('A')..note('a'), b = net.add('B')..note('b');
      await x.node.host();
      await y.node.host();
      await join_(a, x);
      await join_(b, y);
      // Members keep drawing during the move.
      net.publish();
      for (var i = 0; i < 20; i++) {
        a.note('a$i');
        b.note('b$i');
        await pause(15);
      }
      final all = [x, y, a, b];
      await until(
        'one host',
        () => all.where((d) => d.node.hosting).length == 1,
      );
      final host = all.singleWhere((d) => d.node.hosting);
      expect(
        host.node.session,
        [x, y]
            .map(
              (d) => d == host
                  ? d.node.session!
                  : d.last('stopped')['sessionId']! as String,
            )
            .reduce((p, q) => p.compareTo(q) < 0 ? p : q),
        reason: 'the lower sessionId stays',
      );
      await until(
        'all there',
        () =>
            host.node.links.length == 3 &&
            all
                .where((d) => d != host)
                .every((d) => d.node.session == host.node.session),
      );
      await until('equal', () => all.every((d) => d.hash == host.hash));
      expect(host.node.board.visible(), hasLength(44), reason: 'nothing lost');
      expect(
        all.fold(0, (n, d) => n + d.count('mismatch') + d.count('forged')),
        0,
      );
      await until(
        'the old link is gone',
        () => all.every((d) => d == host || d.node.links.length == 1),
        seconds: 4,
      );
    },
  );

  test(
    'a settled host stays, a new one gives way, two settled ones link',
    () async {
      final x = net.add('X'),
          y = net.add('Y'),
          a = net.add('A'),
          b = net.add('B');
      await x.node.host(sessionId: List.filled(16, 255)); // Would lose a tie.
      await join_(a, x);
      await until('settled', () => x.node.settled);
      await y.node.host(sessionId: List.filled(16, 0));
      net.publish();
      await until('Y gave way', () => y.count('gaveWay') == 1);
      expect(x.node.hosting, isTrue);

      final z = net.add('Z');
      await z.node.host(sessionId: List.filled(16, 1));
      await join_(b, z);
      await until('Z settled', () => z.node.settled);
      net.publish();
      await until(
        'linked',
        () => x.count('linked') > 0 && z.count('linked') > 0,
      );
      a.note('through both');
      await until('B sees it', () => b.hash == a.hash);
      await pause(400);
      expect(x.node.hosting && z.node.hosting, isTrue);
    },
  );

  test(
    'a member who gives two linked hosts different edits is noticed',
    () async {
      final x = net.add('X'),
          z = net.add('Z'),
          a = net.add('A'),
          b = net.add('B');
      await x.node.host(sessionId: List.filled(16, 255));
      await z.node.host(sessionId: List.filled(16, 1));
      await join_(a, x);
      await join_(b, z);
      await until('settled', () => x.node.settled && z.node.settled);
      // Before the hosts meet, C visits both, with one peer id.
      for (final (h, text) in [(x, 'one'), (z, 'two')]) {
        final token = List.filled(16, 7);
        final r = await Rogue.join_(net, Uri.parse(h.node.uri), token: token)
          ..listen();
        final doc = LoroDocs.edit('${peerOf(token)}', text);
        await r.greet(doc);
        await until('taken', () => h.node.board.elements.toJson()['c'] == text);
        r.ws.close().ignore();
      }
      net.publish();
      await until(
        'both hosts report it',
        () => x.count('mismatch') == 1 && z.count('mismatch') == 1,
      );
      // Their own members agree with them, so only the hosts' users are asked.
      expect(a.count('mismatch') + b.count('mismatch'), 0);
    },
  );

  test('kick: BYE for one, a new key for the others', () async {
    final h = net.add('host'), a = net.add('A'), b = net.add('B');
    await h.node.host();
    await join_(a, h);
    await join_(b, h);
    final oldKey = net.boardKey;
    await h.node.kick('B');
    await until(
      'B out, A has the key',
      () =>
          b.count('hostLost') == 1 &&
          '${a.node.boardKey}' == '${h.node.boardKey}',
    );
    expect(b.last('bye')['reason'], 'kicked');
    expect(b.node.boardKey, oldKey);
    expect(h.node.boardKey, isNot(oldKey));
    await expectLater(
      b.node.joinAt(Uri.parse(h.node.uri), mode: 'member', secret: oldKey),
      refused('unknown key'),
    );
    a.node.upstream!.end('cut');
    net.publish([h, a]);
    await until('A is back without approval', () => a.count('synced') == 2);
  });

  test(
    'Stop: everyone is told at once, keeps the board, and can host',
    () async {
      final h = net.add('host')..note('kept'),
          a = net.add('A'),
          b = net.add('B');
      await h.node.host();
      await join_(a, h);
      await join_(b, h);
      h.note('last edit');
      final clock = Stopwatch()..start();
      final stopping = h.node.stop();
      await until('told', () => a.count('bye') == 1 && b.count('bye') == 1);
      print('MEASURED members know after ${clock.elapsedMilliseconds} ms');
      expect(clock.elapsedMilliseconds, lessThan(1000));
      await stopping;
      expect(a.last('bye')['reason'], 'stopped');
      expect(
        a.node.board.visible().length,
        2,
        reason: 'the last edit arrived first',
      );
      expect(h.node.hosting, isFalse);
      await a.node.host();
      net.publish();
      await until('B follows A', () => b.node.session == a.node.session);
    },
  );

  test('QR code: encode, parse, and refuse everything else', () async {
    final i = Invite(
      addresses: ['192.168.1.20', '10.0.0.7', '172.20.10.1'],
      port: 47800,
      boardId: randomBytes(16),
      sessionId: randomBytes(16),
      secret: randomBytes(16),
      hostKey: randomBytes(32),
    );
    final text = i.encode(), back = Invite.parse(text)!;
    expect(text.length, 161);
    expect(
      [
        back.addresses,
        back.port,
        back.boardId,
        back.sessionId,
        back.secret,
        back.hostKey,
      ],
      [i.addresses, i.port, i.boardId, i.sessionId, i.secret, i.hostKey],
    );
    expect(
      text,
      matches(RegExp(r'^[A-Z0-9:]+$')),
      reason: 'the compact QR alphabet',
    );
    for (final bad in [
      '',
      'NIBROOM1:',
      'https://example.com',
      text.substring(1),
      text.substring(0, 150),
      '$text${'A' * 8}',
      text.replaceFirst('NIBROOM1', 'NIBROOM2'),
      text.toLowerCase(),
      '${text.substring(0, 160)}1',
      'NIBROOM1:${'A' * 5000}',
    ]) {
      expect(Invite.parse(bad), isNull, reason: bad);
    }
  });

  test('scan as a guest: signature checked, approval needed', () async {
    final h = net.add('host')..note('hello');
    await h.node.host();
    final code = Invite.parse((await h.node.invite()).encode())!;
    final g = net.add('guest', key: const [], id: code.boardId);
    final joining = g.node.scan(code);
    await until('asked', () => h.count('ask') == 1);
    expect(g.node.board.visible(), isEmpty, reason: 'nothing before approval');
    h.node.decide('guest', true);
    await joining;
    await until('has the board', () => g.hash == h.hash);
    expect(g.node.boardKey, net.boardKey);

    // Someone else's host with a copied secret, but not the signing key.
    final fake = Invite(
      addresses: code.addresses,
      port: code.port,
      boardId: code.boardId,
      sessionId: code.sessionId,
      secret: code.secret,
      hostKey: (await net2key()),
    );
    await expectLater(
      net.add('g2', key: const []).node.scan(fake),
      refused('host signature failed'),
    );
    final wrong = Invite(
      addresses: code.addresses,
      port: code.port,
      boardId: code.boardId,
      sessionId: randomBytes(16),
      secret: code.secret,
      hostKey: code.hostKey,
    );
    await expectLater(
      net.add('g3', key: const []).node.scan(wrong),
      refused('other session'),
    );
  });

  test('scan as a member of the board: a new host, no approval', () async {
    final a = net.add('A')..note('mine'), h = net.add('new host');
    await h.node.host();
    await a.node.scan(Invite.parse((await h.node.invite()).encode())!);
    await until('equal', () => a.hash == h.hash);
    expect(h.count('ask'), 0);
    // A copy of the boardId without the key gets nothing.
    final fake = net.add('fake', key: randomBytes(32));
    await fake.node.host();
    final b = net.add('B')..note('secret');
    await expectLater(
      b.node.scan(await fake.node.invite()),
      refused('unknown key'),
    );
    expect(fake.node.board.visible(), isEmpty);
  });

  test('address: PIN for guests, member mode for members', () async {
    expect(
      parseAddress(' 192.168.1.20 '),
      Uri.parse('ws://192.168.1.20:47800'),
    );
    expect(parseAddress('10.0.0.5:5000'), Uri.parse('ws://10.0.0.5:5000'));
    for (final bad in [
      '',
      'hello',
      '1.2.3',
      '1.2.3.999',
      '10.0.0.5:99999',
      '10.0.0.5:',
      'http://10.0.0.5',
    ]) {
      expect(parseAddress(bad), isNull, reason: bad);
    }
    final h = net.add('host');
    await h.node.host();
    final typed = parseAddress(h.node.uri.substring(5))!;
    final g = net.add('guest', key: const [], id: randomBytes(16));
    final joining = g.node.joinAt(typed, secret: ascii.encode(h.node.pin));
    await until('asked', () => h.count('ask') == 1);
    h.node.decide('guest', true);
    await joining;
    await expectLater(
      net
          .add('g2', key: const [])
          .node
          .joinAt(typed, secret: ascii.encode('000000')),
      refused('wrong secret'),
    );
    final m = net.add('member');
    await m.node.joinTyped(typed, h.node.pin);
    await until('in', () => h.node.links.any((l) => l.name == 'member'));
    expect(h.count('ask'), 1, reason: 'the member needed no approval');
  });

  test('host screen: always code, address, PIN, then help', () async {
    Invite on(int port) => Invite(
      addresses: ['192.168.1.20'],
      port: port,
      boardId: randomBytes(16),
      sessionId: randomBytes(16),
      secret: randomBytes(16),
      hostKey: randomBytes(32),
    );
    final s = hostScreen(on(defaultPort), '123456');
    expect(s.map((x) => x.$1), ['qr', 'address', 'pin', 'help']);
    expect(s[1].$2, '192.168.1.20');
    expect(hostScreen(on(5000), '1')[1].$2, '192.168.1.20:5000');
    expect(s[3].$2, contains('hotspot'));
  });

  test(
    'unreachable, gone and silent hosts get three different messages',
    () async {
      Future<String> why(Uri uri) async {
        try {
          await net
              .add('x', key: const [])
              .node
              .joinAt(uri, secret: ascii.encode('123456'));
        } on Object catch (e) {
          return explain(e);
        }
        return 'joined';
      }

      final closed = await ServerSocket.bind('127.0.0.1', 0);
      final port = closed.port;
      await closed.close();
      final silent = await ServerSocket.bind('127.0.0.1', 0)
        ..listen((_) {});
      addTearDown(silent.close);
      final said = await Future.wait([
        why(Uri.parse('ws://127.0.0.1:$port')),
        why(Uri.parse('ws://127.0.0.1:${silent.port}')),
        // Reserved for documentation (RFC 5737): nobody answers.
        why(Uri.parse('ws://192.0.2.1:47800')),
      ]);
      expect(said[0], contains('no longer hosted'));
      expect(said[1], contains("isn't responding"));
      expect(said[2], contains('hotspot'));
    },
  );
}
