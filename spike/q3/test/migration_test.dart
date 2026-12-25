// The seven tests of the Q3 design. Every device is a separate process. The
// Network class stands in for mDNS and can hide devices from each other.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Ed25519;
import 'package:q3_spike/node.dart' show hex;
import 'package:q7_spike/handshake.dart';
import 'package:test/test.dart';

final exe = File('build/node.exe').absolute.path;
const heartbeat = 200, silence = 700, settle = 1500, lastLook = 500;

Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> until(
  String what,
  FutureOr<bool> Function() ok, {
  int seconds = 15,
}) async {
  final clock = Stopwatch()..start();
  while (!await ok()) {
    if (clock.elapsed.inSeconds >= seconds)
      fail('timed out waiting until $what');
    await pause(50);
  }
}

class Network {
  final devices = <Device>[];

  /// Dead hosts stay listed, like stale mDNS records.
  final ads = <Map<String, Object?>>[];
  var split = false;

  void publish() {
    for (final d in devices) {
      d.command({
        'cmd': 'ads',
        'ads': [
          for (final a in ads)
            if (!split || a['side'] == null || a['side'] == d.side) a,
        ],
      });
    }
  }
}

class Device {
  final Process process;
  final String name, side;
  final Network net;
  final events = <Map<String, dynamic>>[];
  final _states = <int, Completer<Map<String, dynamic>>>{};
  var _nextState = 0;
  Device(this.process, this.name, this.side, this.net);

  void command(Map<String, Object?> m) => process.stdin.writeln(jsonEncode(m));

  Future<Map<String, dynamic>> state() {
    final id = _nextState++;
    command({'cmd': 'state', 'id': id});
    return (_states[id] = Completer()).future;
  }

  int count(String event) => events.where((e) => e['event'] == event).length;

  void _onEvent(Map<String, dynamic> e) {
    if (e['event'] == 'state') {
      _states.remove(e['id'])!.complete(e);
      return;
    }
    events.add(e);
    if (e['event'] == 'hosting') {
      net.ads.add({'uri': e['uri'], 'sessionId': e['sessionId'], 'side': side});
      net.publish();
    }
    if (e['event'] == 'stopped') {
      net.ads.removeWhere((a) => a['sessionId'] == e['sessionId']);
      net.publish();
    }
  }
}

void main() {
  late Network net;
  late List<int> boardId, boardKey;

  setUpAll(() async {
    Directory('build').createSync();
    final r = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'exe',
      'bin/node.dart',
      '-o',
      exe,
    ]);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
  });

  setUp(() {
    net = Network();
    boardId = randomBytes(16);
    boardKey = randomBytes(32);
  });

  Future<Device> start(
    String name, {
    String side = 'a',
    bool lie = false,
    bool shuffle = true,
  }) async {
    final process = await Process.start(exe, const []);
    final d = Device(process, name, side, net);
    addTearDown(() async {
      process.kill();
      await process.exitCode;
    });
    process.stdin.done.ignore();
    process.stderr.transform(utf8.decoder).listen(stderr.write);
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) => d._onEvent(jsonDecode(l) as Map<String, dynamic>));
    d.command({
      'name': name,
      'boardId': base64.encode(boardId),
      'boardKey': base64.encode(boardKey),
      'lines': <String>[],
      'shuffle': shuffle,
      'lie': lie,
      'heartbeat': heartbeat,
      'silence': silence,
      'settle': settle,
      'lastLook': lastLook,
    });
    net.devices.add(d);
    net.publish();
    return d;
  }

  Future<List<Map<String, dynamic>>> states(List<Device> ds) =>
      Future.wait(ds.map((d) => d.state()));

  /// One host, and everyone else is connected to it.
  Future<bool> oneBoard(List<Device> ds) async {
    final all = await states(ds);
    return all.where((s) => s['hosting'] as bool).length == 1 &&
        all.map((s) => s['hostSession']).toSet().length == 1;
  }

  Future<bool> haveAll(List<Device> ds, Set<String> lines) async =>
      (await states(
        ds,
      )).every((s) => (s['lines'] as List).toSet().containsAll(lines));

  Future<void> hostAndJoin(Device host, List<Device> members) async {
    host.command({'cmd': 'host'});
    await until(
      '${host.name} hosts and is joined',
      () async =>
          (await host.state())['hosting'] as bool &&
          await oneBoard([host, ...members]),
    );
  }

  Future<void> settled(Device d) => until(
    '${d.name} is settled',
    () async => (await d.state())['settled'] as bool,
  );

  test(
    '1 host dies: nobody takes over until a person taps, no line is lost',
    () async {
      final host = await start('host');
      final members = [
        for (final n in ['ana', 'ben', 'cy']) await start(n),
      ];
      await hostAndJoin(host, members);

      final drawn = <String>{};
      Future<void> draw(int from, int to) async {
        for (var i = from; i < to; i++) {
          for (final m in members) {
            final line = '${m.name} $i';
            drawn.add(line);
            m.command({'cmd': 'add', 'line': line});
          }
          await pause(20);
        }
      }

      final drawing = draw(0, 60);
      await pause(500);
      host.process.kill();
      await drawing;
      await until(
        'all noticed',
        () => members.every((m) => m.count('searching') == 1),
      );
      await pause(silence + settle);
      expect(members.map((m) => m.count('hosting')), everyElement(0));

      members[1].command({'cmd': 'host'});
      await until('all are on one board', () => oneBoard(members));
      await until('all have every line', () => haveAll(members, drawn));
      expect(drawn.length, 180);
    },
  );

  test('2 a frozen host is replaced, and gives way when it wakes', () async {
    final host = await start('host');
    final ana = await start('ana'), ben = await start('ben');
    await hostAndJoin(host, [ana, ben]);
    await settled(host);

    host.command({'cmd': 'freeze', 'ms': 6000, 'line': 'unsent'});
    final clock = Stopwatch()..start();
    await until(
      'members noticed',
      () => ana.count('searching') == 1 && ben.count('searching') == 1,
    );
    expect(
      clock.elapsedMilliseconds,
      greaterThan(silence - heartbeat),
      reason: 'silence, not a closed socket',
    );
    ana.command({'cmd': 'host'});
    await until('ben moved', () => oneBoard([ana, ben]));
    await settled(ana);
    expect(
      clock.elapsedMilliseconds,
      lessThan(6000),
      reason: 'the old host is still frozen',
    );
    expect((await ben.state())['lines'], isNot(contains('unsent')));

    await until('the old host gave way', () => host.count('gaveWay') == 1);
    await until('one board', () => oneBoard([host, ana, ben]));
    await until(
      'the unsent line arrives',
      () => haveAll([ana, ben], {'unsent'}),
    );
    expect(ana.count('stopped'), 0);
  });

  test('3 two members host at the same moment, 20 times', () async {
    final ds = [
      for (final n in ['ana', 'ben', 'cy', 'dee']) await start(n),
    ];
    final drawn = <String>{};
    var bothHosted = 0;
    for (var round = 0; round < 20; round++) {
      final before = ds.map((d) => d.count('hosting')).reduce((a, b) => a + b);
      ds[round % 4].command({'cmd': 'host'});
      ds[(round + 1) % 4].command({'cmd': 'host'});
      for (final d in ds) {
        drawn.add('${d.name} $round');
        d.command({'cmd': 'add', 'line': '${d.name} $round'});
      }
      await until(
        'round $round: someone hosts',
        () =>
            ds.any((d) => d.count('hosting') > 0) &&
            ds.map((d) => d.count('hosting')).reduce((a, b) => a + b) > before,
      );
      await until('round $round: one host is left', () => oneBoard(ds));
      await until('round $round: all lines', () => haveAll(ds, drawn));
      if (ds.map((d) => d.count('hosting')).reduce((a, b) => a + b) ==
          before + 2)
        bothHosted++;
      for (final d in ds) {
        d.command({'cmd': 'stop'});
      }
      await until(
        'round $round: nobody hosts',
        () async => (await states(
          ds,
        )).every((s) => !(s['hosting'] as bool) && s['hostSession'] == null),
      );
    }
    printOnFailure('both hosted in $bothHosted rounds');
    expect(
      bothHosted,
      greaterThanOrEqualTo(15),
      reason: 'the rounds must really collide',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('4 a lying member cannot push a settled host aside', () async {
    final host = await start('host');
    final ana = await start('ana'), ben = await start('ben');
    await hostAndJoin(host, [ana, ben]);
    await settled(host);
    final session = (await host.state())['hostSession'];

    net.split = true; // keeps the liar from simply joining the real host
    final liar = await start('liar', side: 'b', lie: true);
    liar.command({'cmd': 'host'});
    await until('the liar hosts', () => liar.count('hosting') == 1);
    net.split = false;
    net.publish();
    await until(
      'they met',
      () async => ((await host.state())['links'] as List).isNotEmpty,
    );
    expect((await liar.state())['hostSession'], '00' * 16);
    await pause(settle * 2);
    expect(host.count('stopped'), 0);
    for (final s in await states([host, ana, ben])) {
      expect(s['hostSession'], session);
    }
    // Control: the same lie does move a host that nobody uses.
    // Only the liar is left for it to meet.
    for (final d in [host, ana, ben]) {
      d.process.kill();
    }
    net.devices.removeWhere((d) => d != liar);
    net.ads.removeWhere((a) => a['sessionId'] == session);
    net.split = true;
    final lonely = await start('lonely', side: 'c');
    lonely.command({'cmd': 'host'});
    await until('lonely hosts', () => lonely.count('hosting') == 1);
    net.split = false;
    net.publish();
    await until('lonely gave way', () => lonely.count('gaveWay') == 1);
  });

  /// Hosts that settled apart and then met. Returns host, member, host, member...
  Future<List<Device>> settledHosts(int n) async {
    net.split = true;
    final ds = <Device>[];
    for (final side in ['A', 'B', 'C'].take(n)) {
      final host = await start('host$side', side: side);
      final member = await start('member$side', side: side);
      await hostAndJoin(host, [member]);
      await settled(host);
      ds.addAll([host, member]);
    }
    net.split = false;
    net.publish();
    await until(
      'every host is linked to the others',
      () async => (await states(ds)).every(
        (s) => !(s['hosting'] as bool) || (s['links'] as List).length == n - 1,
      ),
    );
    return ds;
  }

  test('5 settled hosts stay linked, share lines, and do not loop', () async {
    // Three hosts link in a triangle, the smallest shape that could loop.
    final ds = await settledHosts(3);
    ds[1].command({'cmd': 'add', 'line': 'from ana'});
    ds[3].command({'cmd': 'add', 'line': 'from ben'});
    await until('lines cross', () => haveAll(ds, {'from ana', 'from ben'}));
    await pause(500);
    final before = [for (final s in await states(ds)) s['lineFrames']];
    await pause(2000);
    expect([for (final s in await states(ds)) s['lineFrames']], before);
    expect(ds.map((d) => d.count('stopped')), everyElement(0));
  });

  test(
    '6 kicking while linked drops the link and keeps the new key inside',
    () async {
      final [a, ana, b, ben] = await settledHosts(2);
      final eve = await start('eve', side: 'A');
      await until('eve joined', () => eve.count('joined') == 1);
      // Eve may have joined either host. Kick her where she is.
      final eveAtA =
          (await eve.state())['hostSession'] ==
          (await a.state())['hostSession'];
      final (host, friend, other, stranger) = eveAtA
          ? (a, ana, b, ben)
          : (b, ben, a, ana);
      host.command({'cmd': 'kick', 'name': 'eve'});
      final old = base64.encode(boardKey);
      await until(
        'the friend has the new key',
        () async => (await friend.state())['key'] != old,
      );
      final newKey = (await host.state())['key'];
      expect((await friend.state())['key'], newKey);
      host.command({'cmd': 'add', 'line': 'after the kick'});
      await until(
        'the friend sees it',
        () => haveAll([friend], {'after the kick'}),
      );
      await pause(settle);
      expect((await host.state())['links'], isEmpty);
      expect((await host.state())['members'], [friend.name]);
      expect(
        other.count('refused'),
        0,
        reason: 'the key was never even sent there',
      );
      for (final s in await states([other, stranger, eve])) {
        expect(s['key'], old);
        expect(s['lines'], isNot(contains('after the kick')));
      }
    },
  );

  test('7 the real host is found behind 500 fakes', () async {
    // Two in three accept and never answer (the slowest case for the member).
    // The rest play along until the proof.
    final received = <dynamic>[];
    var attempts = 0;
    final fakeKey = Host(
      boardId: boardId,
      boardKey: randomBytes(32),
      qrSecret: randomBytes(16),
      signingKey: await Ed25519().newKeyPair(),
      pin: '000000',
      lines: {},
      onEvent: (_) {},
    );
    final wrongKey = await fakeKey.listen();
    addTearDown(() => wrongKey.close(force: true));
    final silent = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => silent.close(force: true));
    silent.listen((r) async {
      attempts++;
      if (attempts.isEven) return; // never even answers the upgrade
      final ws = await WebSocketTransformer.upgrade(r);
      ws.listen(received.add, onError: (_) {});
    });

    final host = await start('host');
    host.command({'cmd': 'host'});
    await until('the host is up', () => host.count('hosting') == 1);
    final real = net.ads.single;
    net.ads.clear();
    for (var i = 0; i < 500; i++) {
      final port = i % 3 == 0 ? wrongKey.port : silent.port;
      net.ads.add({
        'uri': 'ws://127.0.0.1:$port/$i',
        'sessionId': hex(randomBytes(16)),
      });
    }
    net.ads.add(real); // tried last, because this member does not shuffle

    final ana = await start('ana', shuffle: false);
    ana.command({'cmd': 'add', 'line': 'my secret'});
    final clock = Stopwatch()..start();
    await until(
      'ana found the host',
      () => ana.count('joined') == 1,
      seconds: 60,
    );
    print(
      'found behind 500 fakes in ${clock.elapsedMilliseconds} ms ($attempts silent)',
    );
    expect(clock.elapsed.inSeconds, lessThan(30));
    expect(attempts, greaterThan(300), reason: 'the fakes were really tried');
    await until(
      'the real host has the line',
      () => haveAll([host], {'my secret'}),
    );
    expect(received, isNotEmpty);
    expect(
      received.whereType<List<int>>(),
      isEmpty,
      reason: 'no encrypted frame was sent',
    );
    expect(received.join(), isNot(contains('my secret')));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
