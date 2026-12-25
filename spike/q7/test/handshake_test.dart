// Tests 2 to 7 of the Q7 design. The host is always a separate process; the
// joiner runs here and talks to it over a loopback WebSocket.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:q7_spike/handshake.dart';
import 'package:test/test.dart';

class HostProcess {
  final Process process;
  final List<Map<String, dynamic>> events = [];
  final _changed = StreamController<void>.broadcast();
  late final Map<String, dynamic> info;
  HostProcess(this.process);

  static Future<HostProcess> start({
    required List<int> boardId,
    required List<int> boardKey,
    List<int>? qrSecret,
    String pin = '123456',
    Iterable<String> lines = const [],
  }) async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/host.dart',
    ]);
    final h = HostProcess(process);
    addTearDown(h.stop);
    process.stderr.transform(utf8.decoder).listen(stderr.write);
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
          h.events.add(jsonDecode(l) as Map<String, dynamic>);
          h._changed.add(null);
        });
    h.command({
      'boardId': base64.encode(boardId),
      'boardKey': base64.encode(boardKey),
      'qrSecret': base64.encode(qrSecret ?? randomBytes(16)),
      'pin': pin,
      'lines': [...lines],
    });
    h.info = await h.event('listening');
    return h;
  }

  Uri get uri => Uri.parse('ws://127.0.0.1:${info['port']}');
  List<int> get sessionId => base64.decode(info['sessionId'] as String);
  SimplePublicKey get hostKey => SimplePublicKey(
    base64.decode(info['hostKey'] as String),
    type: KeyPairType.ed25519,
  );

  void command(Map<String, Object?> m) => process.stdin.writeln(jsonEncode(m));

  Iterable<Map<String, dynamic>> all(String name) =>
      events.where((e) => e['event'] == name);

  Future<Map<String, dynamic>> event(String name, {int index = 0}) async {
    while (all(name).length <= index) {
      await _changed.stream.first.timeout(const Duration(seconds: 20));
    }
    return all(name).elementAt(index);
  }

  Future<void> stop() async {
    process.kill();
    // On Windows `dart run` may leave its child behind, so stop the host itself too.
    if (all('listening').isNotEmpty) Process.killPid(info['pid'] as int);
    await process.exitCode;
  }
}

/// Sits between joiner and host. [change] returns what to forward.
Future<(Uri, List<dynamic>)> proxy(
  Uri host,
  List<dynamic> Function(bool fromJoiner, dynamic frame) change,
) async {
  final fromJoiner = <dynamic>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.transform(WebSocketTransformer()).listen((a) async {
    final b = await WebSocket.connect('$host');
    a.listen((f) {
      fromJoiner.add(f);
      change(true, f).forEach(b.add);
    }, onDone: b.close);
    b.listen((f) => change(false, f).forEach(a.add), onDone: a.close);
  });
  return (Uri.parse('ws://127.0.0.1:${server.port}'), fromJoiner);
}

Matcher refused(String reason) =>
    throwsA(isA<Refused>().having((r) => r.reason, 'reason', reason));

void main() {
  late List<int> boardId, boardKey;
  setUp(() {
    boardId = randomBytes(16);
    boardKey = randomBytes(32);
  });

  Future<Session> pinJoin(HostProcess h, String pin, {Uri? via}) =>
      join(via ?? h.uri, mode: 'pin', secret: ascii.encode(pin), name: 'Ana');

  test(
    '2 right PIN waits for approval then gets the key, wrong PIN is refused',
    () async {
      final h = await HostProcess.start(
        boardId: boardId,
        boardKey: boardKey,
        lines: ['a'],
      );
      var joined = false;
      final pending = pinJoin(h, '123456')..then((_) => joined = true).ignore();
      final ask = await h.event('ask');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(joined, isFalse, reason: 'must wait for the host');
      h.command({'cmd': 'approve', 'id': ask['id']});
      final session = await pending;
      expect(session.boardKey, boardKey);
      expect(session.lines, {'a'});

      await expectLater(pinJoin(h, '654321'), refused('wrong secret'));
      expect(
        h.all('ask').length,
        1,
        reason: 'a wrong PIN never reaches the host user',
      );

      final denied = pinJoin(h, '123456');
      h.command({'cmd': 'deny', 'id': (await h.event('ask', index: 1))['id']});
      await expectLater(denied, refused('denied'));
    },
  );

  test(
    '3 ten wrong PINs pause PIN joining, even when sent in parallel',
    () async {
      final h = await HostProcess.start(boardId: boardId, boardKey: boardKey);
      final reasons = await Future.wait([
        for (var i = 0; i < 30; i++)
          pinJoin(
            h,
            '${200000 + i}',
          ).then((_) => 'joined', onError: (Object e) => (e as Refused).reason),
      ]);
      expect(reasons.where((r) => r == 'wrong secret').length, maxPinFailures);
      expect(reasons.where((r) => r == 'paused').length, 30 - maxPinFailures);
      await expectLater(pinJoin(h, '123456'), refused('paused'));

      await join(
        h.uri,
        mode: 'member',
        secret: boardKey,
        boardId: boardId,
        name: 'Ben',
      );
      h.command({'cmd': 'newPin', 'pin': '777777'});
      await h.event('newPin');
      await expectLater(pinJoin(h, '123456'), refused('wrong secret'));
      final pending = pinJoin(h, '777777');
      h.command({'cmd': 'approve', 'id': (await h.event('ask'))['id']});
      await pending;
    },
  );

  test('4 a member hosts after the first host dies, no new approval', () async {
    final first = await HostProcess.start(
      boardId: boardId,
      boardKey: boardKey,
      lines: ['a'],
    );
    Future<Session> approved(int n) async {
      final pending = pinJoin(first, '123456');
      first.command({
        'cmd': 'approve',
        'id': (await first.event('ask', index: n))['id'],
      });
      return pending;
    }

    final ana = await approved(0);
    final ben = await approved(1);
    await first.stop();
    await ana.closed;

    // Ben hosts with what he got from the first host; Ana drew while offline.
    final second = await HostProcess.start(
      boardId: ben.boardId,
      boardKey: ben.boardKey,
      pin: '999999',
      lines: {...ben.lines, 'ben'},
    );
    expect(second.sessionId, isNot(first.sessionId));
    final again = await join(
      second.uri,
      mode: 'member',
      secret: ana.boardKey,
      boardId: ana.boardId,
      name: 'Ana',
      lines: {...ana.lines, 'ana offline'},
    );
    final merged = {'a', 'ben', 'ana offline'};
    expect(again.lines, merged);
    expect((await second.event('lines'))['lines'], unorderedEquals(merged));
    expect(second.all('ask'), isEmpty);
  });

  test('5 a fake host with the same boardId gets none of the text', () async {
    final keyId = base64.encode(await keyIdOf(boardKey));
    // One fake admits it doesn't know the key, one pretends that it does.
    for (final pretend in [false, true]) {
      final fakeKey = randomBytes(32);
      final fakeKeyId = base64.encode(await keyIdOf(fakeKey));
      final fake = await HostProcess.start(boardId: boardId, boardKey: fakeKey);
      final (via, sent) = await proxy(
        fake.uri,
        (fromJoiner, f) => [
          if (pretend && fromJoiner && f is String)
            f.replaceAll(keyId, fakeKeyId)
          else
            f,
        ],
      );
      await expectLater(
        join(
          via,
          mode: 'member',
          secret: boardKey,
          boardId: boardId,
          name: 'Ana',
          lines: {'my secret'},
        ),
        refused(pretend ? 'wrong secret' : 'unknown key'),
      );
      expect(sent, isNotEmpty);
      expect(
        sent.whereType<List<int>>(),
        isEmpty,
        reason: 'no encrypted frame was sent',
      );
      expect(sent.join(), isNot(contains('my secret')));
    }
  });

  test(
    '5b a fake host that skips the check on the joiner is still refused',
    () async {
      // Replaces the refusal with a made-up confirmation.
      final fake = await HostProcess.start(
        boardId: boardId,
        boardKey: randomBytes(32),
      );
      final (via, sent) = await proxy(fake.uri, (fromJoiner, f) {
        if (fromJoiner || !(f as String).contains('refused')) return [f];
        return [
          jsonEncode({'t': 'confirm', 'tag': base64.encode(randomBytes(64))}),
        ];
      });
      await expectLater(
        join(
          via,
          mode: 'pin',
          secret: ascii.encode('000000'),
          name: 'Ana',
          lines: {'my secret'},
        ),
        refused('host proof failed'),
      );
      expect(sent.whereType<List<int>>(), isEmpty);
    },
  );

  test('6 QR join needs the signing key from the QR code', () async {
    final qrSecret = randomBytes(16);
    final h = await HostProcess.start(
      boardId: boardId,
      boardKey: boardKey,
      qrSecret: qrSecret,
    );
    final other = await (await Ed25519().newKeyPair()).extractPublicKey();
    Future<Session> qr(SimplePublicKey key) => join(
      h.uri,
      mode: 'qr',
      secret: qrSecret,
      sessionId: h.sessionId,
      hostKey: key,
      name: 'Ana',
    );
    await expectLater(qr(other), refused('host signature failed'));
    expect(h.all('ask'), isEmpty);
    final pending = qr(h.hostKey);
    h.command({'cmd': 'approve', 'id': (await h.event('ask'))['id']});
    expect((await pending).boardKey, boardKey);
  });

  test(
    '7 an altered frame and a replayed frame each close the connection',
    () async {
      final h = await HostProcess.start(boardId: boardId, boardKey: boardKey);
      var closed = 0;
      for (final attack in ['none', 'alter', 'replay']) {
        var armed = false;
        final before = h.all('lines').length;
        final (via, _) = await proxy(h.uri, (fromJoiner, f) {
          if (!armed || !fromJoiner || f is! List<int>) return [f];
          return switch (attack) {
            'alter' => [
              [f.first ^ 1, ...f.skip(1)],
            ],
            'replay' => [f, f],
            _ => [f],
          };
        });
        final s = await join(
          via,
          mode: 'member',
          secret: boardKey,
          boardId: boardId,
          name: 'Ana',
        );
        // Joining sends one frame itself. Let it arrive, or the attack hits that one.
        await h.event('lines', index: before);
        armed = true;
        await s.sendLines([attack]);
        if (attack == 'none') {
          // Control: the same path without an attack stays open.
          await h.event('lines', index: before + 1);
          expect(h.all('closed'), isEmpty);
          await s.close();
          await h.event('closed', index: closed++);
          continue;
        }
        await s.closed;
        expect(
          (await h.event('closed', index: closed++))['reason'],
          contains('bad frame'),
        );
      }
      final last = await join(
        h.uri,
        mode: 'member',
        secret: boardKey,
        boardId: boardId,
        name: 'Ana',
      );
      expect(last.lines, {
        'none',
        'replay',
      }, reason: 'altered text is dropped, replayed text is applied once');
    },
  );

  test('7b the joiner also drops an altered frame from the host', () async {
    final h = await HostProcess.start(boardId: boardId, boardKey: boardKey);
    final (via, _) = await proxy(
      h.uri,
      (fromJoiner, f) => [
        if (!fromJoiner && f is List<int>) [f.first ^ 1, ...f.skip(1)] else f,
      ],
    );
    await expectLater(
      join(
        via,
        mode: 'member',
        secret: boardKey,
        boardId: boardId,
        name: 'Ana',
      ),
      refused('bad frame'),
    );
  });

  test('8 a member kicked during their own handshake is not admitted', () async {
    final newKey = randomBytes(32);
    var admitted = false;
    final host = Host(
      boardId: boardId,
      boardKey: boardKey,
      qrSecret: randomBytes(16),
      signingKey: await Ed25519().newKeyPair(),
      pin: '123456',
      lines: {'a'},
      onEvent: (_) {},
      onMember: (_, _) async => admitted = true,
    );
    final server = await host.listen();
    addTearDown(() => server.close(force: true));
    // Replaces the key just before the joiner's first encrypted frame arrives.
    final (via, _) = await proxy(Uri.parse('ws://127.0.0.1:${server.port}'), (
      fromJoiner,
      f,
    ) {
      if (fromJoiner && f is List<int>) host.boardKey = newKey;
      return [f];
    });
    Session? session;
    try {
      session = await join(
        via,
        mode: 'member',
        secret: boardKey,
        boardId: boardId,
        name: 'Eve',
      );
      await session.closed;
    } on Refused catch (_) {}
    expect(admitted, isFalse);
    expect(session?.boardKey, isNot(newKey));
  });
}
